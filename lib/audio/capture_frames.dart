import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'pitch.dart';

class CaptureFrames {
  CaptureFrames(this.session);
  final int session;
  static final _lib = DynamicLibrary.open(
    Platform.isWindows ? 'xianyin_audio.dll' : 'libxianyin_audio.so',
  );
  static final currentSession = _lib
      .lookupFunction<Uint64 Function(), int Function()>('xy_mic_session');
  static final _next = _lib
      .lookupFunction<
        Int32 Function(Pointer<Float>, Int32, Uint64, Pointer<Uint64>),
        int Function(Pointer<Float>, int, int, Pointer<Uint64>)
      >('xy_mic_next');
  final _samples = calloc<Float>(PitchMeter.frameSize);
  final _cursor = calloc<Uint64>();
  late final Float32List samples = _samples.asTypedList(PitchMeter.frameSize);
  int wait() => _next(_samples, PitchMeter.frameSize, session, _cursor);
  void close() {
    calloc.free(_cursor);
    calloc.free(_samples);
  }
}
