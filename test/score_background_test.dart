import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/library.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/score_editor.dart';
import 'package:xianyin/ui/score_page.dart';
import 'package:xianyin/ui/score_range.dart';

class _Output implements ScoreAudioOutput {
  _Output(this.directory);
  final Directory directory;
  int starts = 0, stops = 0;
  String? lastPath;
  @override
  bool playing = false;
  @override
  Future<Directory> get scratch async => directory;
  @override
  void play(String path, {double start = 0, double seconds = 0}) {
    expect(File(path).lengthSync(), greaterThan(44));
    lastPath = path;
    playing = true;
    starts++;
  }

  @override
  void stop() {
    playing = false;
    stops++;
  }

  @override
  Future<String?> saveWave(String source) async => null;
}

class _Store extends ScoreLibrary {
  _Store(Directory root) : super(root: root);
  final written = Zone.root.run(Completer<void>.new),
      resume = Zone.root.run(Completer<void>.new);
  bool pause = false;
  @override
  Future<({LibraryBook saved, bool detached})> appendImages({
    required String? id,
    required ScoreBook incoming,
    required ScoreBook? current,
    required String title,
  }) async {
    final value = await super.appendImages(
      id: id,
      incoming: incoming,
      current: current,
      title: title,
    );
    if (pause) {
      written.complete();
      await resume.future;
    }
    return value;
  }
}

class _Reader {
  _Reader(int count)
    : started = List.generate(count, (_) => Zone.root.run(Completer<void>.new)),
      answers = List.generate(
        count,
        (_) => Zone.root.run(Completer<ScoreDraft>.new),
      );
  final List<Completer<void>> started;
  final List<Completer<ScoreDraft>> answers;
  int calls = 0;
  Future<ScoreDraft> read(String path) async {
    final index = calls++;
    expect(File(path).existsSync(), isTrue);
    started[index].complete();
    return answers[index].future;
  }
}

// Disk and isolate completions use real time. Pump Flutter's fake clock as
// well, so queued input and autosaves can run while a real read is pending.
Future<void> drive(WidgetTester t, Future<void> Function() action) async {
  var finished = false;
  Object? error;
  StackTrace? stack;
  await t.runAsync(() async {
    unawaited(
      Future<void>.sync(action).then(
        (_) => finished = true,
        onError: (Object e, StackTrace s) {
          error = e;
          stack = s;
          finished = true;
        },
      ),
    );
  });
  final watch = Stopwatch()..start();
  while (!finished && watch.elapsed < const Duration(seconds: 25)) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await t.pump(const Duration(milliseconds: 5));
  }
  if (!finished) throw StateError('Timed out while driving a score operation');
  if (error != null) Error.throwWithStackTrace(error!, stack!);
}

void main() {
  late Directory root;
  late _Store library;
  late _Output output;
  late List<ImportedFile> images;
  late int textNumber;
  setUp(() {
    root = Directory.systemTemp.createTempSync('qindazi-background-test-');
    library = _Store(Directory('${root.path}/library'));
    output = _Output(root);
    images = [];
    textNumber = 0;
  });
  tearDown(() async => root.delete(recursive: true));

  Future<void> mount(WidgetTester t, _Reader reader, {int count = 1}) async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAwAAAAMCAIAAADZF8uwAAAAF0lEQVR4nGP8//8/AyHARFDFqKIBUAQAP6kDFQZDzEYAAAAASUVORK5CYII=',
    );
    for (var i = 0; i < count; i++) {
      final f = File('${root.path}/page$i.png')..writeAsBytesSync(png);
      images.add(ImportedFile(f.path, '新页$i.png', temporary: true));
    }
    t.view.physicalSize = const Size(760, 1100);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScorePage(
            library: library,
            audio: output,
            readImage: reader.read,
            pickImages: () async => images,
            pickText: () async {
              final name = textNumber++ == 0 ? '原谱' : '另一谱';
              final file = File('${root.path}/$name.txt')
                ..writeAsStringSync(name == '原谱' ? '1 2 | 3 4' : '5 6');
              return ImportedFile(file.path, '$name.txt');
            },
          ),
        ),
      ),
    );
  }

  ButtonStyleButton button(WidgetTester t, String label) =>
      t.widget<ButtonStyleButton>(
        find
            .ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            )
            .first,
      );
  Future<void> invoke(WidgetTester t, String label) async {
    final dynamic callback = button(t, label).onPressed;
    expect(callback, isNotNull);
    await callback();
  }

  Future<void> click(WidgetTester t, String label) async {
    await drive(t, () => invoke(t, label));
    await t.pump();
  }

  TextEditingController controller(WidgetTester t) => t
      .widget<TextField>(find.byKey(const ValueKey('score-editor')))
      .controller!;
  Future<Future<void> Function()> start(
    WidgetTester t,
    String label,
    _Reader reader,
  ) async {
    late Future<void> done;
    await drive(t, () async {
      done = invoke(t, label);
      await reader.started.first.future.timeout(const Duration(seconds: 12));
    });
    await t.pump();
    return () => done;
  }

  test('一批谱图写入失败可重试，保留原谱速度、选段和各页八度写法', () async {
    final original = ScoreBook(
      [ScoreSheet.fromText('旧谱', '1 | 2')],
      tonic: 62,
      bpm: 104,
      legacyDots: true,
      measureRange: (start: 0, end: 1),
    );
    final entry = await library.save(original, title: '旧谱');
    final source = File('${root.path}/原图.png')..writeAsBytesSync([1, 2, 3]);
    final good = ScoreSheet(
      ImportedFile(source.path, '新页.png'),
      const ScoreDraft('1.', '高八度'),
    );
    final missing = ScoreSheet(
      ImportedFile('${root.path}/缺失.png', '缺失.png'),
      const ScoreDraft('2', '原图丢失'),
    );
    Future<({LibraryBook saved, bool detached})> append(
      List<ScoreSheet> pages,
    ) => library.appendImages(
      id: entry.id,
      title: entry.name,
      current: null,
      incoming: ScoreBook(pages, tonic: 62, bpm: 80, legacyDots: false),
    );
    await expectLater(
      append([good, missing]),
      throwsA(isA<FileSystemException>()),
    );
    expect((await library.open(entry.id!)).book.pages.length, 1);
    final assets = Directory('${root.path}/library/${entry.path}').listSync();
    expect(assets.where((f) => f.path.endsWith('.png')), isEmpty);
    final restored = (await append([good])).saved.book;
    expect(restored.bpm, 104);
    expect(restored.measureRange, (start: 0, end: 1));
    expect(restored.legacyDots, isTrue);
    expect(restored.pages.last.read(62, true).notes.single.midi, 74);
  });

  testWidgets('多页全部就绪才追加，旧谱可改可播，问号不锁住旧选段或停止键', (t) async {
    final reader = _Reader(2);
    await mount(t, reader, count: 2);
    await click(t, '导入文字');
    final finished = await start(t, '追加谱页', reader);
    expect(find.text('正在识别 1/2 · 新页0.png'), findsOneWidget);
    expect(button(t, '追加谱页').onPressed, isNull);
    expect(button(t, '乐谱修改器').onPressed, isNotNull);
    await t.enterText(find.byKey(const ValueKey('score-editor')), '7 6 | 5 4');
    await t.pump();
    await click(t, '播放乐谱');
    expect(output.playing, isTrue);
    final stops = output.stops;
    await drive(t, () async {
      reader.answers[0].complete(const ScoreDraft('3 2', '本地识读'));
      await reader.started[1].future;
    });
    await t.pump();
    expect(find.text('正在识别 2/2 · 新页1.png'), findsOneWidget);
    expect(find.text('正在识别 1/2 · 新页0.png'), findsNothing);
    expect(find.text('第 1 / 1 页'), findsOneWidget);
    expect(find.textContaining('/ 3 页'), findsNothing);
    expect(output.playing, isTrue);
    await drive(t, () async {
      reader.answers[1].complete(const ScoreDraft('?', '需核对'));
      await finished();
    });
    await t.pump();
    expect(find.textContaining('正在识别'), findsNothing);
    expect(controller(t).text, '7 6 | 5 4');
    expect(find.text('第 1 / 3 页'), findsOneWidget);
    expect(output.stops, stops);
    expect(output.starts, 1);
    expect(button(t, '停止播放').onPressed, isNotNull);
    expect(t.widget<ScoreRangePicker>(find.byType(ScoreRangePicker)).range, (
      start: 0,
      end: 4,
    ));
    await click(t, '停止播放');
    await click(t, '播放选段');
    expect(output.starts, 2);
    await click(t, '停止播放');
    // Closing the page queues its last save. Read behind it before deleting
    // the test library, whose lock file cannot be removed while open on Windows.
    await t.pumpWidget(const SizedBox());
    await drive(t, () async {
      final entry = (await library.recent()).single;
      final stored = (await library.open(entry.id!)).book.pages;
      expect(stored.map((p) => p.text), ['7 6 | 5 4', '3 2', '?']);
      expect(
        stored.skip(1).every((p) => File(p.file!.path).existsSync()),
        isTrue,
      );
      expect(images.every((f) => !File(f.path).existsSync()), isTrue);
    });
    expect(t.takeException(), isNull);
  });

  testWidgets('图片识谱后可直接切换三种唱谱声部，每次使用新选择的音频', (t) async {
    final reader = _Reader(1);
    await mount(t, reader);
    expect(find.byType(DropdownButton<ScoreVoice>), findsNothing);
    final done = await start(t, '导入谱图', reader);
    const text = '[C4&G4] [=C4&A4]';
    await drive(t, () async {
      reader.answers.single.complete(const ScoreDraft(text, '双声部'));
      await done();
    });
    await t.pump();
    for (final (part, label) in [
      (ScoreVoice.upper, '高声部'),
      (ScoreVoice.lower, '低声部'),
      (ScoreVoice.both, '都唱'),
    ]) {
      final select = find.byType(DropdownButton<ScoreVoice>);
      await t.ensureVisible(select);
      await t.tap(select);
      await t.pumpAndSettle();
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
      await click(t, '唱谱');
      expect(
        File(output.lastPath!).readAsBytesSync(),
        orderedEquals(
          renderWave(Score.parse(text), 80, Timbre.solfege, voice: part),
        ),
      );
      await click(t, '停止播放');
    }
    await t.pumpWidget(const SizedBox());
    await drive(t, () async {
      await library.recent();
    });
    expect(t.takeException(), isNull);
  });

  testWidgets('打开修改器后新谱完成不抢焦点，显式打开前保留原谱改动', (t) async {
    final reader = _Reader(1);
    await mount(t, reader);
    await click(t, '导入文字');
    final done = await start(t, '导入谱图', reader);
    await t.enterText(find.byKey(const ValueKey('score-editor')), '4 3 2 1');
    await t.pump();
    await t.ensureVisible(find.text('乐谱修改器'));
    await t.tap(find.text('乐谱修改器'));
    await t.pumpAndSettle();
    expect(find.byType(ScoreEditorPage), findsOneWidget);
    await drive(t, () async {
      reader.answers[0].complete(const ScoreDraft('6 7', '新谱'));
      await done();
    });
    await t.pump();
    expect(find.byType(ScoreEditorPage), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(controller(t).text, '4 3 2 1');
    await click(t, '打开识别结果');
    final source = find.text('整页文字');
    await t.ensureVisible(source);
    await t.tap(source);
    await t.pumpAndSettle();
    expect(controller(t).text, '6 7');
    await drive(t, () async {
      final old = (await library.recent()).firstWhere((v) => v.name == '原谱');
      expect((await library.open(old.id!)).book.pages.single.text, '4 3 2 1');
    });
    await t.pumpWidget(const SizedBox());
    expect(t.takeException(), isNull);
  });

  for (final deleted in [false, true]) {
    testWidgets(deleted ? '原谱被删除时单独保存识别页' : '切谱并移动原谱后追加仍跟随原谱', (t) async {
      final reader = _Reader(1);
      await mount(t, reader);
      await click(t, '导入文字');
      final done = await start(t, '追加谱页', reader);
      await t.enterText(find.byKey(const ValueKey('score-editor')), '2 4 6');
      await t.pump();
      await click(t, '导入文字');
      expect(controller(t).text, '5 6');
      await drive(t, () async {
        final original = (await library.recent()).firstWhere(
          (e) => e.name == '原谱',
        );
        if (deleted) {
          await library.remove(original);
        } else {
          await library.createFolder('', '移动后');
          await library.relocate(original, '移动后', newName: '移调稿');
        }
        reader.answers[0].complete(const ScoreDraft('3 3', '读谱'));
        await done();
        final entries = await library.recent();
        expect(entries.length, 2);
        final destination = entries.firstWhere((e) => e.name != '另一谱');
        final stored = (await library.open(destination.id!)).book;
        expect(
          stored.pages.map((p) => p.text),
          deleted ? ['3 3'] : ['2 4 6', '3 3'],
        );
        if (!deleted) expect(destination.path, '移动后/移调稿.xianpu');
      });
      await t.pump();
      expect(controller(t).text, '5 6');
      expect(find.text('打开识别结果'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('存盘临界区内继续编辑并切谱，延迟自动保存不会抹掉追加结果', (t) async {
    final reader = _Reader(1);
    await mount(t, reader);
    await click(t, '导入文字');
    library.pause = true;
    final finished = await start(t, '追加谱页', reader);
    await drive(t, () async {
      reader.answers[0].complete(const ScoreDraft('3 3', '已识读'));
      await library.written.future;
    });
    await t.enterText(find.byKey(const ValueKey('score-editor')), '5 4 3 2');
    await t.pump(const Duration(milliseconds: 700));
    await drive(t, () async {
      final changeBook = invoke(t, '导入文字');
      library.resume.complete();
      await finished();
      await changeBook;
      final old = (await library.recent()).firstWhere((e) => e.name == '原谱');
      expect((await library.open(old.id!)).book.pages.map((p) => p.text), [
        '5 4 3 2',
        '3 3',
      ]);
    });
    await t.pump();
    expect(controller(t).text, '5 6');
    await t.pumpWidget(const SizedBox());
    expect(t.takeException(), isNull);
  });

  testWidgets('页面在识读中销毁会释放临时原图并忽略迟到的结果', (t) async {
    final reader = _Reader(1);
    await mount(t, reader);
    final done = await start(t, '导入谱图', reader);
    await t.pumpWidget(const SizedBox());
    await drive(t, () async {
      reader.answers[0].complete(const ScoreDraft('1', '识读完成'));
      await done();
      expect(await library.recent(), isEmpty);
      expect(File(images.single.path).existsSync(), isFalse);
    });
    expect(t.takeException(), isNull);
  });
}
