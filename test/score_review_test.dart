import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/score/library.dart';
import 'package:xianyin/ui/score_page.dart';
import 'package:xianyin/ui/score_review.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/score/reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    for (final family in ['Roboto', 'monospace', 'ProofText']) {
      final path =
          Platform.environment[family == 'ProofText'
              ? 'XIAN_PROOF_TEXT'
              : 'XIAN_PROOF_DIGITS'];
      if (path == null) continue;
      final loader = FontLoader(family)
        ..addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
        );
      await loader.load();
    }
  });
  test('同一位置、相同音高与拍长只计一次，等价写法和自然延音均可通过', () {
    const boxes = [
      Rect.fromLTWH(.12, .21, .025, .03),
      Rect.fromLTWH(.28, .21, .025, .03),
      Rect.fromLTWH(.44, .21, .025, .03),
      Rect.fromLTWH(.60, .21, .025, .03),
    ];
    const a = ScoreDraft('1. 2_ 2_ 3 - |', '', boxes);
    const b = ScoreDraft("1' 2/ 2:0.5 3:2 |", '', boxes);
    expect(reconcileScoreReads(a, b).review, isEmpty);
  });

  test('问号保留在谱面并逐个待核，多处证据合并到同一源位置', () {
    const text = '?_ ? 3, |';
    final score = Score.parse(text, keepMarks: true, allowUnknown: true);
    expect(() => Score.parse(text), throwsFormatException);
    final glyphs = JianpuLayout.arrange(score, text, 400).lines.single.notes;
    expect(glyphs.first.glyph.digit, '?');
    expect(glyphs.first.glyph.beams, 1);
    const box = Rect.fromLTWH(.1, .2, .1, .1);
    final sheet = ScoreSheet(
      const ImportedFile('sample', 'sample'),
      const ScoreDraft(text, '', [box, box, box]),
    );
    expect(sheet.pending, 2);
    sheet.notes[1].start = sheet.notes[0].start;
    sheet.notes[1].end = sheet.notes[0].end;
    expect(sheet.pending, 1);
    sheet.approve(sheet.notes[0]);
    expect(sheet.pending, 0);
  });

  test('云端重读尊重已改读法和已核准位置，撤销时保留原页状态', () {
    const boxes = [
      Rect.fromLTWH(.1, .2, .08, .08),
      Rect.fromLTWH(.3, .2, .08, .08),
      Rect.fromLTWH(.5, .2, .08, .08),
    ];
    final sheet = ScoreSheet(
      const ImportedFile('page', 'page'),
      const ScoreDraft('1 2 3 |', '本地', boxes, 1, {1: '八度存疑', 2: '时值存疑'}, 'G'),
    );
    sheet.approve(sheet.notes[1]);
    sheet.edit('#1 2 3 |');
    final cloud = sheet.withCloud(
      const ScoreDraft(
        '1 2 3 |',
        '复读',
        boxes,
        1,
        {0: '变音', 1: '八度', 2: '读法不同'},
        'G',
        {0: 'b1', 1: '2.', 2: '3_'},
      ),
    );
    expect(cloud.text, '#1 2 3 |');
    expect(cloud.notes.map((n) => cloud.text.substring(n.start, n.end)), [
      '#1',
      '2',
      '3',
    ]);
    expect(cloud.notes[0].edited, isTrue);
    expect(cloud.notes[1].confirmed, isTrue);
    expect(cloud.notes[1].alternative, isNull);
    expect(cloud.pending, 1);
    expect(cloud.notes.last.alternative, '3_');
    cloud.approve(cloud.notes.last);
    expect(cloud.pending, 0);
    expect(sheet.pending, 1);
  });

  testWidgets('原图实际导入后可在手写谱核准、编辑、跳转，窄屏和桌面保留清晰的对照布局', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1040, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = appTheme();
    final cloudEnabled = ValueNotifier(false);
    final storage = Directory.systemTemp.createTempSync('xianzhun-review-');
    final library = ScoreLibrary(root: storage);
    addTearDown(() => storage.deleteSync(recursive: true));
    addTearDown(cloudEnabled.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'ProofText'),
        ),
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: cloudEnabled,
            builder: (_, enabled, child) => ScorePage(
              library: library,
              cloudEnabled: enabled,
              pickImages: () async => [
                ImportedFile(File('test1.jpg').absolute.path, 'test1.jpg'),
              ],
            ),
          ),
        ),
      ),
    );
    final importButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, '导入谱图'),
    );
    await tester.runAsync(() async {
      await precacheImage(
        FileImage(File('test1.jpg').absolute),
        tester.element(find.byType(ScorePage)),
      );
      final dynamic pick = importButton.onPressed;
      await pick();
      final stored = (await library.open(
        (await library.recent()).single.id!,
      )).book;
      await precacheImage(
        FileImage(File(stored.pages.first.file!.path)),
        tester.element(find.byType(ScorePage)),
      );
    });
    await tester.pumpAndSettle();
    final review = find.byType(ScoreReviewPanel);
    expect(review, findsOneWidget);
    final cloudButton = find.text('Gemini 复核本页');
    expect(cloudButton, findsNothing);
    cloudEnabled.value = true;
    await tester.pumpAndSettle();
    expect(cloudButton, findsOneWidget);
    cloudEnabled.value = false;
    await tester.pumpAndSettle();
    expect(cloudButton, findsNothing);
    expect(review, findsOneWidget);
    expect(
      tester
          .widget<RawImage>(
            find.descendant(of: review, matching: find.byType(RawImage)),
          )
          .image,
      isNotNull,
    );
    ScoreReviewPanel panel() => tester.widget<ScoreReviewPanel>(review);
    final originalPending = panel().sheet.pending;
    expect(originalPending, greaterThan(0));
    expect(tester.testTextInput.isVisible, isFalse);
    for (
      var i = 0;
      i < originalPending && find.text('备选读法').evaluate().isEmpty;
      i++
    ) {
      final jump = find.text('跳至下一处待核');
      await tester.ensureVisible(jump);
      await tester.tap(jump);
      await tester.pumpAndSettle();
    }
    expect(find.text('备选读法'), findsOneWidget);
    final target = panel().selected, proposed = target.alternative!;
    for (final size in [const Size(1040, 1000), const Size(392, 900)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final photo = tester.getRect(find.text('原谱局部')),
          staff = tester.getRect(find.text('识别简谱'));
      if (size.width > 700) {
        expect(photo.right, lessThan(staff.left));
        expect(photo.top, closeTo(staff.top, 1));
      } else {
        expect(photo.bottom, lessThan(staff.top));
      }
      final glyphs = tester
          .widgetList<CustomPaint>(
            find.descendant(of: review, matching: find.byType(CustomPaint)),
          )
          .map((c) => c.painter)
          .whereType<JianpuLinePainter>();
      expect(
        glyphs.any((p) => p.line.notes.any((n) => n.glyph.beams > 0)),
        isTrue,
      );
      expect(
        glyphs.any((p) => p.caret.isValid && p.caret.start == target.start),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      final dir = Platform.environment['XIAN_REVIEW_PROOF'];
      if (dir != null) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('review-card')),
        );
        await tester.runAsync(() async {
          final im = await boundary.toImage(pixelRatio: 1.5);
          try {
            final data = (await im.toByteData(format: ui.ImageByteFormat.png))!;
            File(
              '$dir/review-${size.width > 700 ? 'desktop' : 'phone'}.png',
            ).writeAsBytesSync(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            );
          } finally {
            im.dispose();
          }
        });
      }
    }
    final alternate = find.text('备选读法');
    await tester.ensureVisible(alternate);
    await tester.tap(alternate);
    await tester.pumpAndSettle();
    expect(panel().sheet.text.substring(target.start, target.end), proposed);
    final edit = find.text('当前读法');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('review-note-input')),
      '@',
    );
    await tester.tap(find.text('应用修改'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('review-note-input')),
      proposed,
    );
    await tester.tap(find.text('应用修改'));
    await tester.pumpAndSettle();
    final confirm = find.text('确认并继续');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(panel().sheet.pending, originalPending - 1);
    await tester.ensureVisible(find.byTooltip('返回整页简谱'));
    await tester.tap(find.byTooltip('返回整页简谱'));
    await tester.pumpAndSettle();
    expect(find.byType(JianpuEditor), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !File('test1.jpg').existsSync());
}
