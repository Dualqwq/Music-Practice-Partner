import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'music.dart';
import 'piano.dart';
import 'pitch.dart';

class ImportedFile {
  const ImportedFile(this.path, this.name, {this.temporary = false});
  final String path, name;
  final bool temporary;
  Future<void> release() async {
    if (temporary && await File(path).exists()) await File(path).delete();
  }
}

abstract interface class MicrophoneInput {
  Future<void> openMic();
  Float32List? pollMic();

  /// Releases capture and cancels a start that is awaiting system permission.
  void closeMic();
}

abstract interface class ScoreAudioOutput {
  Future<Directory> get scratch;
  void play(String path, {double start = 0, double seconds = 0});
  bool get playing;
  void stop();
  Future<String?> saveWave(String source);
}

class AudioDevice implements MicrophoneInput, ScoreAudioOutput {
  AudioDevice._();
  static final instance = AudioDevice._();
  static const channel = MethodChannel('cn.xianyin/files');
  static final lib = DynamicLibrary.open(
    Platform.isWindows ? 'xianyin_audio.dll' : 'libxianyin_audio.so',
  );
  late final _micStart = lib.lookupFunction<Int32 Function(), int Function()>(
    'xy_mic_start',
  );
  late final _micRead = lib
      .lookupFunction<
        Int32 Function(Pointer<Float>, Int32),
        int Function(Pointer<Float>, int)
      >('xy_mic_read');
  late final _micStop = lib.lookupFunction<Void Function(), void Function()>(
    'xy_mic_stop',
  );
  late final _play = lib
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Double, Double),
        int Function(Pointer<Utf8>, double, double)
      >('xy_play');
  late final _stop = lib.lookupFunction<Void Function(), void Function()>(
    'xy_stop',
  );
  late final _playing = lib.lookupFunction<Int32 Function(), int Function()>(
    'xy_is_playing',
  );
  late final _dialog = lib
      .lookupFunction<
        Pointer<Utf8> Function(Int32),
        Pointer<Utf8> Function(int)
      >('xy_dialog');
  late final _prepare = lib.lookupFunction<Void Function(), void Function()>(
    'xy_prepare_analysis',
  );
  late final cancel = lib.lookupFunction<Void Function(), void Function()>(
    'xy_cancel_analysis',
  );
  late final progress = lib.lookupFunction<Int32 Function(), int Function()>(
    'xy_progress',
  );
  Pointer<Float>? _input;
  int _micRequest = 0;
  bool _hasPlayback = false;
  Timer? _playbackWatcher;
  Future<Directory>? _session;
  int _audioVersion = 0;
  File? _tone;
  @override
  Future<Directory> get scratch =>
      _session ??= Directory.systemTemp.createTemp('xianyin-session-');

  static String lastError() => lib
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'xy_last_error',
      )()
      .toDartString();

  @override
  Future<void> openMic() async {
    final request = ++_micRequest;
    if (Platform.isAndroid) {
      final allowed = await channel.invokeMethod<bool>('microphone');
      if (request != _micRequest) return;
      if (allowed != true) {
        throw const FormatException('请在系统设置中允许「琴搭子」使用麦克风，再开启监听');
      }
    }
    if (_micStart() == 0) {
      throw FormatException('无法打开麦克风，请检查系统输入设备和麦克风权限（${lastError()}）');
    }
    _input ??= calloc<Float>(PitchMeter.frameSize);
  }

  @override
  Float32List? pollMic() {
    final pointer = _input;
    if (pointer == null || _micRead(pointer, PitchMeter.frameSize) == 0) {
      return null;
    }
    return pointer.asTypedList(PitchMeter.frameSize);
  }

  @override
  void closeMic() {
    _micRequest++;
    if (_input != null) {
      _micStop();
      calloc.free(_input!);
      _input = null;
    }
  }

  @override
  void play(String path, {double start = 0, double seconds = 0}) {
    _audioVersion++;
    _launch(path, start, seconds);
  }

  void _launch(String path, double start, double seconds) {
    _playbackWatcher?.cancel();
    final ptr = path.toNativeUtf8();
    try {
      if (_play(ptr, start, seconds) == 0) {
        _hasPlayback = false;
        throw FormatException('无法播放音频，请检查输出设备和文件格式（${lastError()}）');
      }
      _hasPlayback = true;
      _playbackWatcher = Timer.periodic(const Duration(milliseconds: 150), (
        timer,
      ) {
        if (_playing() == 0) {
          timer.cancel();
          _stop();
          _hasPlayback = false;
        }
      });
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  bool get playing => _hasPlayback && _playing() != 0;
  @override
  void stop() {
    _audioVersion++;
    _playbackWatcher?.cancel();
    if (_hasPlayback) _stop();
    _hasPlayback = false;
  }

  Future<void> playKey(
    int midi,
    double seconds, {
    double a4 = 440,
    bool piano = false,
  }) async {
    final version = ++_audioVersion;
    final dir = await scratch;
    if (version != _audioVersion) return;
    final bytes = piano
        ? await renderPianoKey(midi, seconds, a4: a4)
        : renderWave(
            Score([ScoreNote(midi, seconds)]),
            60,
            Timbre.sine,
            a4: a4,
          );
    if (version != _audioVersion) return;
    final file = File('${dir.path}/tone-$version.wav');
    var adopted = false;
    try {
      await file.writeAsBytes(bytes);
      if (version != _audioVersion) return;
      _launch(file.path, 0, seconds);
      final old = _tone;
      _tone = file;
      adopted = true;
      if (old != null && await old.exists()) await old.delete();
    } finally {
      if (!adopted && await file.exists()) await file.delete();
    }
  }

  Future<ImportedFile?> pick(int kind) async {
    if (Platform.isAndroid) {
      final pick = await channel.invokeMapMethod<String, dynamic>('pick', {
        'kind': kind,
      });
      return pick == null
          ? null
          : ImportedFile(
              pick['path'] as String,
              pick['name'] as String,
              temporary: true,
            );
    }
    final selected = _dialog(kind);
    if (selected == nullptr) return null;
    final path = selected.toDartString();
    return ImportedFile(path, path.split(Platform.pathSeparator).last);
  }

  Future<List<ImportedFile>> pickImages() async {
    if (Platform.isAndroid) {
      final selected = await channel.invokeListMethod<dynamic>('pickImages');
      return [
        for (final row in selected ?? [])
          ImportedFile(
            row['path'] as String,
            row['name'] as String,
            temporary: true,
          ),
      ];
    }
    if (_dialog(4) == nullptr) return [];
    final at = lib
        .lookupFunction<
          Pointer<Utf8> Function(Int32),
          Pointer<Utf8> Function(int)
        >('xy_image_at');
    final files = <ImportedFile>[];
    for (var i = 0; ; i++) {
      final pointer = at(i);
      if (pointer == nullptr) break;
      final path = pointer.toDartString();
      files.add(ImportedFile(path, path.split(Platform.pathSeparator).last));
    }
    return files;
  }

  void startClick(int bpm, int count, int subdivisions, int secondary) {
    final start = lib
        .lookupFunction<
          Int32 Function(Int32, Int32, Int32, Int32),
          int Function(int, int, int, int)
        >('xy_click_start');
    if (start(bpm, count, subdivisions, secondary) == 0) {
      throw FormatException('无法启动节拍器（${lastError()}）');
    }
  }

  late final stopClick = lib.lookupFunction<Void Function(), void Function()>(
    'xy_click_stop',
  );
  late final clickBeat = lib.lookupFunction<Int32 Function(), int Function()>(
    'xy_click_beat',
  );

  @override
  Future<String?> saveWave(String source) async {
    if (Platform.isAndroid) {
      return channel.invokeMethod<String>('save', {'path': source});
    }
    final selected = _dialog(3);
    if (selected == nullptr) return null;
    final path = selected.toDartString();
    await File(source).copy(path);
    return path;
  }

  Future<String?> savePrint(File source, String name, String extension) async {
    if (Platform.isAndroid) {
      return channel.invokeMethod<String>('save', {
        'path': source.path,
        'format': extension,
        'name': name,
      });
    }
    final kind = switch (extension) {
      'png' => 6,
      'pdf' => 7,
      'zip' => 8,
      _ => throw ArgumentError.value(extension),
    };
    final dialog = lib
        .lookupFunction<
          Pointer<Utf8> Function(Int32, Pointer<Utf8>),
          Pointer<Utf8> Function(int, Pointer<Utf8>)
        >('xy_print_dialog');
    final suggested = name.toNativeUtf8();
    late final String path;
    try {
      final selected = dialog(kind, suggested);
      if (selected == nullptr) return null;
      path = selected.toDartString();
    } finally {
      malloc.free(suggested);
    }
    final dir = await File(path).parent.createTemp('.xianzhun-');
    try {
      final staged = await source.copy('${dir.path}/score.$extension');
      await staged.rename(path);
    } finally {
      await dir.delete(recursive: true);
    }
    return path;
  }

  Future<String?> saveBook(String contents) async {
    if (Platform.isAndroid) {
      final dir = await Directory((await scratch).path).createTemp('book-');
      try {
        final source = await File(
          '${dir.path}/score.txt',
        ).writeAsString(contents, flush: true);
        return await channel.invokeMethod<String>('save', {
          'path': source.path,
          'scoreBook': true,
        });
      } finally {
        await dir.delete(recursive: true);
      }
    }
    final selected = _dialog(5);
    if (selected == nullptr) return null;
    final path = selected.toDartString();
    // Write completely before replacing an existing score.
    final dir = await File(path).parent.createTemp('.xianzhun-');
    try {
      final staged = await File(
        '${dir.path}/score.txt',
      ).writeAsString(contents, flush: true);
      await staged.rename(path);
    } finally {
      await dir.delete(recursive: true);
    }
    return path;
  }

  Future<ImportedFile> demo() async {
    final file = File('${(await scratch).path}/practice.wav');
    if (!await file.exists()) {
      final blob = await rootBundle.load('assets/practice.wav');
      await file.writeAsBytes(
        blob.buffer.asUint8List(blob.offsetInBytes, blob.lengthInBytes),
      );
    }
    return ImportedFile(file.path, 'D 调问答 · 八小节练习');
  }

  Future<Uint8List> excerpt(String path, double start, double seconds) async {
    final target =
        '${(await scratch).path}/clip-${DateTime.now().microsecondsSinceEpoch}.wav';
    return Isolate.run(() {
      final export = lib
          .lookupFunction<
            Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Double, Double),
            int Function(Pointer<Utf8>, Pointer<Utf8>, double, double)
          >('xy_export_clip');
      final a = path.toNativeUtf8(), b = target.toNativeUtf8();
      try {
        if (export(a, b, start, seconds) == 0) {
          throw FormatException('音频片段解码失败（${lastError()}）');
        }
        return File(target).readAsBytesSync();
      } finally {
        calloc.free(a);
        calloc.free(b);
        if (File(target).existsSync()) File(target).deleteSync();
      }
    });
  }

  Future<String> _models(bool precise) async {
    final names = [
      ...(precise
          ? ['demucs-6s']
          : ['vocals', 'bass', 'piano', 'other', 'drums']),
      'logmel',
      'beat-small',
      'basic-pitch',
    ];
    final sizes = [
      ...(precise
          ? [124201320]
          : [19662097, 19662446, 19662381, 19662448, 19662464]),
      4468830,
      10555642,
      230444,
    ];
    return modelDirectory(names, sizes);
  }

  static Future<String> modelDirectory(
    List<String> names,
    List<int> sizes,
  ) async {
    if (Platform.isAndroid) {
      return (await channel.invokeMethod<String>('models', {
        'names': names,
        'sizes': sizes,
      }))!;
    }
    if (Platform.isWindows) {
      final dir = Directory(
        '${File(Platform.resolvedExecutable).parent.path}/data/flutter_assets/assets/models',
      );
      if (await dir.exists()) return dir.path;
      final development = Directory('assets/models');
      if (Platform.environment.containsKey('FLUTTER_TEST') &&
          await development.exists()) {
        return development.absolute.path;
      }
    }
    // ONNX Runtime opens seekable files. The installed APK always includes the originals.
    final dir = Directory('${Directory.systemTemp.path}/xianyin-models-1');
    await dir.create(recursive: true);
    for (var i = 0; i < names.length; i++) {
      final file = File('${dir.path}/${names[i]}.onnx');
      if (await file.exists() && await file.length() == sizes[i]) continue;
      final data = await rootBundle.load('assets/models/${names[i]}.onnx');
      final staging = File('${file.path}.partial');
      await staging.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await staging.rename(file.path);
    }
    return dir.path;
  }

  Future<String> analyze(String path, {required bool precise}) async {
    _prepare();
    if (Platform.isAndroid) {
      await channel.invokeMethod<void>('analysisAwake', true);
    }
    try {
      final models = await _models(precise);
      final result = '${(await scratch).path}/transcription.tsv';
      return await Isolate.run(
        () => _runAnalysis(path, models, result, precise),
      );
    } finally {
      if (Platform.isAndroid) {
        await channel.invokeMethod<void>('analysisAwake', false);
      }
    }
  }

  Future<int?> availableAnalysisMiB() async {
    if (!Platform.isAndroid) return null;
    return channel.invokeMethod<int>('analysisHeadroom');
  }

  static String _runAnalysis(
    String path,
    String models,
    String output,
    bool precise,
  ) {
    final analyze = lib
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Int32),
          int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int)
        >('xy_analyze');
    final args = [path, models, output].map((s) => s.toNativeUtf8()).toList();
    try {
      if (analyze(args[0], args[1], args[2], precise ? 1 : 0) == 0) {
        final error = lastError();
        if (error == 'cancelled') throw const FormatException('已取消分析');
        throw FormatException('分析失败（$error）。支持 MP3、WAV、FLAC，请确认文件可读取');
      }
      return File(output).readAsStringSync();
    } finally {
      for (final p in args) {
        calloc.free(p);
      }
    }
  }
}
