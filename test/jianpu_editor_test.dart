import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Optional host fonts for a readable exported proof. The geometric checks
  // also run in Flutter's standard, platform-independent test font environment.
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

  test('同一次解析保留原文位置、空格后缀、跨小节延音和实际音高', () {
    const input = '\uFEFF  1 = G4  1 . ♯4\\_ ♮4 | \r\n－ 0＿ 5，，__ 6:1/3';
    final score = Score.parse(input, keepMarks: true);
    final audible = Score.parse(input);
    expect(score.tonic, 67);
    expect(
      score.notes.map((n) => (n.midi, n.beats, n.measure)),
      audible.notes.map((n) => (n.midi, n.beats, n.measure)),
    );
    expect(score.marks.map((m) => input.substring(m.start, m.end)), [
      '1 .',
      r'♯4\_',
      '♮4',
      '－',
      '0＿',
      '5，，__',
      '6:1/3',
    ]);
    expect(score.marks[3].event, score.marks[2].event);
    expect((score.marks[3].lineBreak, score.marks[3].measure), (true, 2));
    final glyphs = JianpuLayout.arrange(
      score,
      input,
      680,
    ).lines.expand((l) => l.notes).map((p) => p.glyph).toList();
    expect((glyphs[0].digit, glyphs[0].octave), ('1', 1));
    expect((glyphs[1].sign, glyphs[1].beams), ('♯', 1));
    expect(glyphs[2].sign, '♮');
    expect(glyphs[3].digit, '–');
    expect(
      (glyphs[5].octave, glyphs[5].beams, glyphs.last.durationLabel),
      (-2, 2, '1/3'),
    );
    const letters = '1=G4 G5 Db4 #7 b1 5· 0:3';
    final pitched = JianpuLayout.arrange(
      Score.parse(letters, keepMarks: true),
      letters,
      700,
    ).lines.single.notes;
    expect(pitched.map((p) => (p.glyph.digit, p.glyph.sign, p.glyph.octave)), [
      ('1', '', 1),
      ('5', '♭', -1),
      ('7', '♯', 0),
      ('1', '♭', 0),
      ('5', '', 0),
      ('0', '', 0),
    ]);
    expect(pitched.last.glyph.holds, 2);
    final legacy = JianpuLayout.arrange(
      Score.parse('5.', legacyDots: true, keepMarks: true),
      '5.',
      300,
    ).lines.single.notes.single.glyph;
    expect((legacy.octave, legacy.dots), (0, 1));
  });

  test('优先整小节换行，保留手动换行，超宽小节内每个符号仍只出现一次', () {
    const input = '1 2 3 4 | 5 6 7 1. |\n1_ 2_ 3_ 4_ 5_ 6_ 7_ 1._ |';
    final score = Score.parse(input, keepMarks: true);
    final wide = JianpuLayout.arrange(score, input, 750).lines;
    expect(wide.map((l) => l.notes.length), [8, 8]);
    final narrow = JianpuLayout.arrange(score, input, 230).lines;
    expect(narrow[0].notes.map((p) => p.glyph.mark.measure).toSet(), {1});
    expect(narrow[1].notes.map((p) => p.glyph.mark.measure).toSet(), {2});
    expect(narrow.expand((l) => l.notes).map((p) => p.glyph.mark), score.marks);
    for (final row in narrow) {
      for (final p in row.notes) {
        expect(p.bounds.left, greaterThanOrEqualTo(0));
        expect(p.bounds.right, lessThanOrEqualTo(230));
      }
    }
  });

  test('实际光栅中的上下八度点、附点、连线与小节线分别出现在正确位置', () async {
    const input = '1.. 2,_ 3,__ 4,__ | 5__· 6__ |';
    const width = 580;
    final score = Score.parse(input, keepMarks: true);
    final line = JianpuLayout.arrange(
      score,
      input,
      width.toDouble(),
    ).lines.single;
    final picture = ui.PictureRecorder(), canvas = Canvas(picture);
    canvas.drawColor(Colors.white, BlendMode.src);
    const pixels = 3.0;
    canvas.scale(pixels);
    JianpuLinePainter(
      line,
      const TextSelection.collapsed(offset: -1),
      null,
      null,
    ).paint(canvas, Size(width.toDouble(), line.height));
    final recording = picture.endRecording();
    final image = await recording.toImage(
      (width * pixels).ceil(),
      (line.height * pixels).ceil(),
    );
    try {
      final rgba = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      bool dark(double x, double y) =>
          rgba.getUint8(
            4 * ((y * pixels).floor() * image.width + (x * pixels).floor()),
          ) <
          140;
      final y = line.y, n = line.notes.map((p) => p.x).toList();
      // Sample distinct ink runs down the physical centre of a low sixteenth:
      // two thin bars, a strip of paper, then a round low-octave dot.
      expect(dark(n[0], y - 17) && dark(n[0], y - 23), isTrue);
      expect(dark(n[0], y - 20), isFalse);
      expect(dark(n[0], y + 21), isFalse);
      expect(dark(n[1], y + 13), isTrue);
      expect(dark(n[1], y + 17), isFalse);
      expect(dark(n[1], y + 21), isTrue);
      expect(dark(n[2], y + 13) && dark(n[2], y + 17), isTrue);
      expect(dark(n[2], y + 21), isFalse);
      expect(dark(n[2], y + 25), isTrue);
      expect(dark(n[2] + 4, y + 25), isFalse);
      expect(dark(n[4] + 11, y), isTrue);
      expect(dark(n[4], y - 17), isFalse);
      expect(dark((n[1] + n[2]) / 2, y + 13), isTrue);
      expect(dark((n[1] + n[2]) / 2, y + 17), isFalse);
      expect(dark((n[2] + n[3]) / 2, y + 17), isTrue);
      final barX = line.notes[3].bounds.right - 5;
      expect(dark(barX, y - 8), isTrue);
      expect(dark(barX + 4, y + 13), isFalse);
      expect(dark(n[0], y) || dark(n[0] + 1, y) || dark(n[0] - 1, y), isTrue);
    } finally {
      image.dispose();
      recording.dispose();
    }
  });

  testWidgets('真实编辑页的点选、键盘光标、改音与拖选播放共用原文位置', (tester) async {
    tester.view.physicalSize = const Size(842, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ScorePage())),
    );
    final field = find.byKey(const ValueKey('score-editor'));
    const input = '1=G 1. ♭7,__ 3_ | - 5· 0 |';
    await tester.enterText(field, input);
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(field).controller!;
    final first = find.byKey(const ValueKey('jianpu-line-0'));
    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    JianpuLinePainter painter() =>
        tester.widget<CustomPaint>(first).painter! as JianpuLinePainter;
    Offset point(int i) =>
        tester.getTopLeft(first) +
        Offset(painter().line.notes[i].x, painter().line.y);
    await tester.tapAt(point(1));
    await tester.pumpAndSettle();
    expect(controller.selection.textInside(input), '♭7,__');
    expect(painter().caret, controller.selection);
    controller.selection = TextSelection.collapsed(
      offset: input.indexOf('5·') + 2,
    );
    await tester.pumpAndSettle();
    expect(painter().caret.textInside(input), '5·');
    await tester.tapAt(point(1));
    await tester.pumpAndSettle();
    final selected = controller.selection;
    controller.value = TextEditingValue(
      text: input.replaceRange(selected.start, selected.end, '#4..__'),
      selection: TextSelection.collapsed(offset: selected.start + 6),
    );
    await tester.pumpAndSettle();
    final changed = painter().line.notes[1].glyph;
    expect(
      (changed.digit, changed.sign, changed.octave, changed.beams),
      ('4', '♯', 2, 2),
    );
    await tester.dragFrom(point(2), point(0) - point(2));
    await tester.pumpAndSettle();
    expect(find.text('播放选段'), findsOneWidget);
    expect(painter().range, (start: 0, end: 3));
    await tester.enterText(field, '1=G ?');
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    await tester.enterText(field, '1=G 1.');
    await tester.pumpAndSettle();
    expect(painter().line.notes.single.glyph.octave, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长谱光标移动自动露出对应行，窄屏仍可点选最后一个音', (tester) async {
    tester.view.physicalSize = const Size(360, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ScorePage())),
    );
    final field = find.byKey(const ValueKey('score-editor'));
    final text = List.filled(30, '1 2 3,__ 1. |').join('\n');
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
    final c = tester.widget<TextField>(field).controller!;
    c.selection = const TextSelection.collapsed(offset: 0);
    await tester.pumpAndSettle();
    c.selection = TextSelection.collapsed(offset: text.lastIndexOf('1.'));
    await tester.pumpAndSettle();
    final target = find.byKey(const ValueKey('jianpu-line-29'));
    final surface = find.byKey(const ValueKey('jianpu-surface'));
    await tester.ensureVisible(surface);
    await tester.pumpAndSettle();
    final paint =
        tester.widget<CustomPaint>(target).painter! as JianpuLinePainter;
    final at =
        tester.getTopLeft(target) +
        Offset(paint.line.notes.last.x, paint.line.y);
    expect(tester.getRect(surface).contains(at), isTrue);
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(c.selection.textInside(text), '1.');
    expect(tester.takeException(), isNull);
  });

  testWidgets('导出实际 Flutter 编辑器的谱面排版样张', (tester) async {
    const text =
        '1=D 1. 2,_ 3,__ 4,__ 5· 0_ | 6 5 3 - |\n'
        '1.. #4_ b7,_ 2__ 3__ 4__ 5__ 1 | 6,,_ 5,_ 1· 2_ 1 |';
    final score = Score.parse(text, keepMarks: true),
        editor = TextEditingController(text: text);
    addTearDown(editor.dispose);
    final photo = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'ProofText'),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 690,
              child: RepaintBoundary(
                key: photo,
                child: Material(
                  child: JianpuEditor(
                    score: score,
                    controller: editor,
                    range: null,
                    onRange: (_) {},
                    onEdit: () {},
                    enabled: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('jianpu-line-1')), findsOneWidget);
    final proof = Platform.environment['XIAN_JIANPU_PROOF'];
    if (proof != null) {
      final boundary =
          photo.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final picture = await boundary.toImage(pixelRatio: 2);
        try {
          final bytes = (await picture.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          final file = File(proof)..parent.createSync(recursive: true);
          file.writeAsBytesSync(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          );
        } finally {
          picture.dispose();
        }
      });
    }
  });
}
