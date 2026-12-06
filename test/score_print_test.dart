import 'dart:io';
import 'dart:ui' as ui;
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/print_source.dart';
import 'package:xianyin/score/print_writer.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/score_print_layout.dart';
import 'package:xianyin/ui/score_print_preview.dart';

PrintSource source(List<ScoreSheet> sheets) => PrintSource.capture(
  ScoreBook(sheets, tonic: 62, bpm: 84, legacyDots: false),
  '乐谱',
);
ScoreSheet sheet(String text) => ScoreSheet.fromText('谱页', text);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('双声部共用同一时间轴，低音谱号、各自的休止和延音随谱导出', () {
    final src = source([sheet('[D3&F#4] [=D3&G4] [0&A4] [A2&=A4] |')]);
    for (final mode in ScoreDisplay.values) {
      final plan = ScorePrintPlan.arrange(src, [
        0,
      ], ScorePrintOptions(notation: mode));
      final upper = plan.pages.single.rows.single.system.line,
          lower = upper.lower!;
      expect(lower.notes.map((p) => p.x), upper.notes.map((p) => p.x));
      expect(lower.notes[1].glyph.mark.isHold, isTrue);
      expect(lower.notes[2].glyph.digit, '0');
      expect(upper.notes.last.glyph.mark.isHold, isTrue);
      expect(lower.notes.first.glyph.keySignature.clef, StaffClef.bass);
      expect(upper.systemHeight, greaterThan(upper.height + lower.height));
    }
  });
  test('源页范围、接续小节、跨页弧线和快照互相独立', () {
    final a = sheet('1=G 1 2 | 3'),
        b = sheet('4 | 5 - - - |')..joinsPreviousBar = true;
    a.link(1, b, 1, ArcKind.slur);
    final snapshot = source([a, b, sheet('2 |')]);
    a.text = '7';
    expect(parsePrintPages('3，1-2, 1', 3), [0, 1, 2]);
    for (final s in ['', '0', '3-1', '2,4', 'a']) {
      expect(() => parsePrintPages(s, 3), throwsFormatException);
    }
    final joined = snapshot.sections([0, 1], ScoreDisplay.staff).single;
    expect(joined.marks.map((m) => m.measure), [1, 1, 2, 2, 3]);
    expect(joined.marks.last.beats, 4);
    expect(joined.notes.first.midi, 67);
    expect((joined.arcs.single.first, joined.arcs.single.last), (1, 4));
    final fragment = snapshot.sections([1], ScoreDisplay.numbered).single;
    expect(fragment.notes.first.staff!.tonicName, 'G');
    expect(fragment.marks.first.measure, 2);
    expect(fragment.arcs.single.first, isNegative);
    final partial = ScorePrintPlan.arrange(snapshot, [
      0,
    ], const ScorePrintOptions());
    expect(
      partial.pages.last.rows.last.system.line.notes.last.glyph.barAfter,
      isFalse,
    );
    expect(snapshot.sections([0, 2], ScoreDisplay.numbered), hasLength(2));
    final bad = source([sheet('invalid'), sheet('1 2 3')]);
    expect(
      () => bad.sections([0], ScoreDisplay.staff).toList(),
      throwsFormatException,
    );
    expect(bad.sections([1], ScoreDisplay.staff).single.notes, hasLength(3));
  });

  test('窄长图和宽幅纸张重新换行，两种记谱都恪守页面边界', () {
    final src = source([sheet(List.filled(36, '1_ 2_ 3. 5 1 |').join('\n'))]);
    for (final mode in ScoreDisplay.values) {
      int count(int width) => ScorePrintPlan.arrange(
        src,
        [0],
        ScorePrintOptions(
          format: PrintFormat.png,
          layout: PrintLayout.continuous,
          imageWidth: width,
          notation: mode,
        ),
      ).pages.single.rows.length;
      expect(count(720), greaterThan(count(2400)));
      final p = ScorePrintPlan.arrange(
        src,
        [0],
        ScorePrintOptions(
          format: PrintFormat.png,
          landscape: true,
          imageWidth: 720,
          notation: mode,
        ),
      );
      expect(p.pages.length, greaterThan(1));
      final bars = <int>{};
      for (final page in p.pages) {
        for (final r in page.rows) {
          expect(
            r.y + r.system.line.height * r.scale,
            lessThanOrEqualTo(page.size.height - p.margin),
          );
          bars.addAll(r.system.line.notes.map((n) => n.glyph.mark.measure));
        }
      }
      expect(bars, hasLength(36));
    }
  });

  test('PNG 与预览逐像素一致，跨条带和分页图集均可解码，取消会停止输出', () async {
    final root = await Directory.systemTemp.createTemp('print-proof-test-');
    addTearDown(() => root.delete(recursive: true));
    final src = source([sheet(List.filled(7, '1_ 2_ 3 5 1 |').join(' '))]);
    final plan = ScorePrintPlan.arrange(
      src,
      [0],
      const ScorePrintOptions(
        format: PrintFormat.png,
        layout: PrintLayout.continuous,
        imageWidth: 720,
      ),
    );
    final png = img.decodePng(
      await (await writeScorePrint(plan, root)).readAsBytes(),
    )!;
    final page = plan.pages.single, scale = png.width / page.size.width;
    expect(png.height, greaterThan(512));
    expect(png.height, (page.size.height * scale).ceil());
    final recorder = ui.PictureRecorder(),
        canvas = Canvas(recorder)..scale(scale);
    plan.paint(
      canvas,
      page,
      Rect.fromLTWH(0, 0, page.size.width, png.height / scale),
    );
    final pic = recorder.endRecording();
    final raster = await pic.toImage(png.width, png.height);
    final rgba = (await raster.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    var dark = 0, mismatched = 0;
    for (var y = 0; y < png.height; y++) {
      for (var x = 0; x < png.width; x++) {
        final pixel = png.getPixel(x, y).r,
            expected = rgba.getUint8(4 * (y * png.width + x));
        if (pixel < 128) dark++;
        if ((pixel - expected).abs() > 2) mismatched++;
      }
    }
    raster.dispose();
    pic.dispose();
    expect(dark, greaterThan(1000));
    expect(mismatched, 0);
    final multiple = ScorePrintPlan.arrange(
      src,
      [0],
      const ScorePrintOptions(
        format: PrintFormat.png,
        imageWidth: 720,
        landscape: true,
      ),
    );
    final packed = ZipDecoder().decodeBytes(
      await (await writeScorePrint(multiple, root)).readAsBytes(),
      verify: true,
    );
    expect(packed.length, multiple.pages.length);
    expect(packed.first.name, '001.png');
    expect(img.decodePng(packed.last.content)!.width, 720);
    final pdf = await writeScorePrint(
      ScorePrintPlan.arrange(src, [0], const ScorePrintOptions()),
      root,
    );
    expect(String.fromCharCodes((await pdf.readAsBytes()).take(5)), '%PDF-');
    await expectLater(
      writeScorePrint(plan, root, cancelled: () => true),
      throwsA(isA<PrintCancelled>()),
    );
  });

  for (final width in [390.0, 1200.0]) {
    testWidgets('宽度 $width 能切换记谱、指定原谱页和预览选项', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: ScorePrintPreview(
            source: source([sheet('1 2 |'), sheet('3 4 |')]),
            currentPage: 1,
            notation: ScoreDisplay.numbered,
          ),
        ),
      );
      if (width < 840) {
        await tester.tap(find.text('排版设置'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('指定页'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '0');
      await tester.pumpAndSettle();
      expect(find.textContaining('页码须在').first, findsOneWidget);
      await tester.enterText(find.byType(TextField), '2');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('五线谱'));
      await tester.tap(find.text('五线谱'));
      await tester.pumpAndSettle();
      if (width < 840) {
        await tester.tap(find.text('查看预览'));
        await tester.pumpAndSettle();
      }
      expect(find.text('五线谱 · 分页 · PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
