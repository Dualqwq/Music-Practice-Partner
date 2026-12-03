import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/library.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/score_library_page.dart';
import 'package:xianyin/ui/score_page.dart';

Future<void> waitForWidget(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 150 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
  expect(finder, findsWidgets);
}

void main() {
  late Directory temp, root;
  late ScoreLibrary library;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('xianzhun-library-test-');
    root = Directory('${temp.path}/谱库');
    library = ScoreLibrary(root: root);
  });
  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('清空正在修改的谱页后仍可从历史打开草稿', () async {
    final sheet = ScoreSheet.fromText('草稿', '1 | 2 | 3 |');
    final book = ScoreBook(
      [sheet],
      tonic: 62,
      bpm: 80,
      legacyDots: false,
      measureRange: (start: 1, end: 3),
    );
    final entry = await library.save(book, title: '草稿.txt');
    sheet.edit('');
    await library.save(book, title: entry.name, id: entry.id);
    final draft = (await library.open(entry.id!)).book;
    expect(draft.pages.single.text, '');
    expect(draft.measureRange, isNull);
  });

  test('原图移走后重启可恢复多页谱、复核位置和乐句，移动与删除只作用于谱库副本', () async {
    final file = File('${temp.path}/原图.jpg');
    await file.writeAsBytes([0, 1, 2, 3]);
    const rect = Rect.fromLTWH(.2, .1, .3, .4);
    final img = ImportedFile(file.path, '原图.jpg');
    final source = await ScoreLibrary.imageOrigin([img]);
    final sheet = ScoreSheet(
      img,
      const ScoreDraft('{2}3 4', '本地识读', [rect, rect], 1.5, {1: '待核'}, 'G'),
    );
    sheet.approve(sheet.notes[1]);
    final b = ScoreSheet.fromText('第二页', '1_~turn 5');
    sheet.link(1, b, 1, ArcKind.slur);
    final book = ScoreBook(
      [sheet, b],
      tonic: 67,
      bpm: 112,
      legacyDots: false,
      range: (start: 1, end: 3),
    );
    final saved = await library.save(book, title: '原图.jpg', origin: source);
    await file.delete();
    library = ScoreLibrary(root: root);
    var loaded = await library.open(saved.id!);
    expect(loaded.book.pages.length, 2);
    expect(loaded.book.pages.first.notes[1].confirmed, isTrue);
    expect(loaded.book.pages.first.notes[1].box, rect);
    expect(loaded.book.pages.first.localDraft.aspectRatio, 1.5);
    expect(await File(loaded.book.pages.first.file!.path).readAsBytes(), [
      0,
      1,
      2,
      3,
    ]);
    expect(
      loaded.book.pages.first.arcs.single.end.page,
      same(loaded.book.pages.last),
    );
    expect(loaded.book.encode(), isNot(contains('"photo"')));
    expect(loaded.book.encode(), isNot(contains(root.path)));
    await library.createFolder('', '练琴');
    await library.createFolder('练琴', '第一周');
    await library.relocate(saved, '练琴/第一周', newName: '长弓');
    final folder = (await library.children('')).single;
    await expectLater(
      library.relocate(folder, '练琴/第一周'),
      throwsFormatException,
    );
    await expectLater(library.remove(folder), throwsFormatException);
    await expectLater(library.createFolder('', '..'), throwsFormatException);
    await library.relocate(folder, '', newName: '练习');
    loaded = await library.open(saved.id!);
    expect(loaded.entry.path, '练习/第一周/长弓.xianpu');
    expect(await File(loaded.book.pages.first.file!.path).exists(), isTrue);
    expect((await library.imported(source))!.id, saved.id);
    loaded.book.pages.last.edit('5~lower');
    await library.save(loaded.book, title: 'ignored', id: saved.id);
    expect((await library.open(saved.id!)).book.pages.last.text, '5~lower');
    final again = await library.save(book, title: '改名.jpg', origin: source);
    expect(again.id, saved.id);
    final other = ScoreBook(
      [ScoreSheet.fromText('原图', '1~tr')],
      tonic: 62,
      bpm: 90,
      legacyDots: false,
    );
    final first = await library.save(other, title: '同名.txt', origin: 'a');
    final second = await library.save(other, title: '同名.txt', origin: 'b');
    expect(second.name, '同名 (2)');
    await expectLater(
      library.relocate(second, '', newName: first.name),
      throwsFormatException,
    );
    await library.remove(again);
    expect(await library.imported(source), isNull);
    expect((await library.children('练习/第一周')), isEmpty);
    expect((await library.recent()).length, 2);
  });

  testWidgets('追加文字页并从练习界面命名整谱，保存到指定的二级文件夹', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(850, 1050);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final files = [File('${temp.path}/前奏.txt'), File('${temp.path}/主题.txt')];
    await tester.runAsync(() async {
      await files[0].writeAsString('1=D 1 2');
      await files[1].writeAsString('3 4');
      await library.createFolder('', '曲集');
      await library.createFolder('曲集', '练习');
    });
    var i = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScorePage(
            library: library,
            pickText: () async {
              final f = files[i++];
              return ImportedFile(f.path, f.uri.pathSegments.last);
            },
          ),
        ),
      ),
    );
    for (final label in ['导入文字', '追加文字谱']) {
      final dynamic press = tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label))
          .onPressed;
      await tester.runAsync(() async {
        await press();
      });
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('合为整谱入库'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      ),
      '二胡练习',
    );
    await tester.tap(find.text('谱库根目录'));
    await tester.pump();
    for (final folder in ['曲集', '练习']) {
      final entry = find.widgetWithText(ListTile, folder);
      await waitForWidget(tester, entry);
      await tester.tap(entry);
      await tester.pump();
    }
    await tester.tap(find.text('选用此文件夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存整谱'));
    await tester.pump();
    await waitForWidget(tester, find.text('乐谱编辑 · 二胡练习'));
    await tester.runAsync(() async {
      final saved = (await library.children('曲集/练习')).single;
      expect(saved.name, '二胡练习');
      expect((await library.open(saved.id!)).book.pages.map((p) => p.text), [
        '1=D 1 2',
        '3 4',
      ]);
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('文字谱自动入库，移走外部文件后，导入历史点一次即可恢复并播放所选小节', (tester) async {
    tester.view.physicalSize = const Size(720, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = File('${temp.path}/小练习.xianpu.txt');
    final original = ScoreBook(
      [ScoreSheet.fromText('第一行', '1=D {2}3 | 5~tr')],
      tonic: 62,
      bpm: 108,
      legacyDots: false,
      range: (start: 1, end: 2),
      measureRange: (start: 1, end: 2),
    );
    await tester.runAsync(() => source.writeAsString(original.encode()));
    Widget app() => MaterialApp(
      home: Scaffold(
        body: ScorePage(
          library: ScoreLibrary(root: root),
          pickText: () async => ImportedFile(source.path, '小练习.xianpu.txt'),
        ),
      ),
    );
    await tester.pumpWidget(app());
    final button = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, '导入文字'),
    );
    await tester.runAsync(() async {
      final dynamic press = button.onPressed;
      await press();
    });
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('score-editor'));
    expect(tester.widget<TextField>(input).controller!.text, '1=D {2}3 | 5~tr');
    await tester.enterText(input, '1=D {2}3 | 5~lower');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() => source.delete());
    await tester.pumpWidget(app());
    await tester.tap(find.text('我的谱库'));
    await tester.pump();
    await waitForWidget(tester, find.text('小练习'));
    expect(find.byType(ScoreLibraryPage), findsOneWidget);
    await tester.tap(find.text('小练习'));
    final restored = find.byWidgetPredicate(
      (w) => w is TextField && w.controller?.text == '1=D {2}3 | 5~lower',
    );
    await waitForWidget(tester, restored);
    expect(
      find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == '108',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机窄屏可在库内新建子文件夹、移动曲谱并通过导入历史打开', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      await library.createFolder('', '考级');
      await library.save(
        ScoreBook(
          [ScoreSheet.fromText('一页', '5~tr')],
          tonic: 62,
          bpm: 80,
          legacyDots: false,
        ),
        title: '颤音练习.txt',
      );
    });
    LibraryEntry? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await Navigator.push<LibraryEntry>(
                  ctx,
                  MaterialPageRoute(builder: (_) => ScoreLibraryPage(library)),
                );
              },
              child: const Text('进入'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('进入'));
    await tester.pump();
    await waitForWidget(tester, find.text('颤音练习'));
    await tester.tap(find.text('文件夹').first);
    await tester.pump();
    await waitForWidget(tester, find.text('考级'));
    await tester.tap(find.text('考级'));
    await tester.pump();
    await waitForWidget(tester, find.text('文件夹为空'));
    await tester.tap(find.byTooltip('新建文件夹'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '一级');
    await tester.tap(find.text('保存'));
    await tester.pump();
    await waitForWidget(tester, find.widgetWithText(ListTile, '一级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入历史'));
    await tester.pump();
    await waitForWidget(tester, find.text('颤音练习'));
    await tester.tap(find.byTooltip('管理颤音练习'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动'));
    await tester.pump();
    final dialog = find.byType(AlertDialog);
    final exam = find.descendant(of: dialog, matching: find.text('考级'));
    await waitForWidget(tester, exam);
    await tester.tap(exam);
    await tester.pump();
    final level = find.descendant(of: dialog, matching: find.text('一级'));
    await waitForWidget(tester, level);
    await tester.tap(level);
    await tester.pump();
    await tester.tap(find.text('移到这里'));
    await tester.pump();
    await waitForWidget(
      tester,
      find.descendant(
        of: find.widgetWithText(ListTile, '颤音练习'),
        matching: find.textContaining('考级 / 一级'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('颤音练习'));
    await tester.pumpAndSettle();
    expect(selected?.parent, '考级/一级');
    expect(tester.takeException(), isNull);
  });
}
