import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_range.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('${platform.name} 长谱双指缩放保留焦点、选区与原文光标', (tester) async {
      final input = List.filled(100, '♭7,__ 2_ 5. 3 | 1 2 0 4__ |').join('\n');
      final model = Score.parse(input, keepMarks: true);
      final controller = TextEditingController(text: input);
      final ranges = <NoteRange>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 430,
                child: JianpuEditor(
                  score: model,
                  controller: controller,
                  range: (start: 3, end: 6),
                  onRange: ranges.add,
                  onEdit: () {},
                  enabled: true,
                ),
              ),
            ),
          ),
        ),
      );
      final surface = find.byKey(const ValueKey('jianpu-surface'));
      final viewport = tester.getRect(surface);
      final list = tester.widget<ListView>(
        find.descendant(of: surface, matching: find.byType(ListView)),
      );
      list.controller!.jumpTo(list.controller!.position.maxScrollExtent * .6);
      await tester.pumpAndSettle();
      final middle = viewport.center;
      (ScoreMark, double) at(Offset p) {
        for (final el
            in find
                .descendant(of: surface, matching: find.byType(CustomPaint))
                .evaluate()) {
          final paint = (el.widget as CustomPaint).painter;
          if (paint is! JianpuLinePainter) continue;
          final box = el.renderObject! as RenderBox;
          final local = box.globalToLocal(p);
          if (local.dy < 0 || local.dy >= box.size.height) continue;
          final near = paint.line.notes.reduce(
            (a, b) => (a.x - local.dx).abs() < (b.x - local.dx).abs() ? a : b,
          );
          final scale =
              (box.localToGlobal(const Offset(0, 10)) -
                      box.localToGlobal(Offset.zero))
                  .distance /
              10;
          return (near.glyph.mark, scale);
        }
        throw StateError('No rendered line at focal point');
      }

      final before = at(middle);
      expect(before.$1.event, greaterThan(300));
      Future<void> pinch(double scale) async {
        if (platform == TargetPlatform.windows) {
          final pad = await tester.createGesture(
            kind: PointerDeviceKind.trackpad,
          );
          await pad.panZoomStart(middle);
          await pad.panZoomUpdate(middle, scale: scale);
          await tester.pump();
          await pad.panZoomEnd();
        } else {
          final a = await tester.startGesture(
            middle - const Offset(30, 0),
            pointer: 7,
          );
          final b = await tester.startGesture(
            middle + const Offset(30, 0),
            pointer: 8,
          );
          await a.moveTo(middle - Offset(30 * scale, 0));
          await b.moveTo(middle + Offset(30 * scale, 0));
          await tester.pump();
          await a.up();
          await b.up();
        }
        await tester.pumpAndSettle();
      }

      await pinch(1.7);
      final after = at(middle);
      expect(after.$2, closeTo(1.7, .02));
      expect((after.$1.event - before.$1.event).abs(), lessThanOrEqualTo(5));
      expect(ranges, isEmpty);
      expect(controller.selection.isValid, isFalse);
      await pinch(.5);
      expect(at(middle).$2, closeTo(.85, .02));
      expect(find.text('85%'), findsOneWidget);
      if (platform == TargetPlatform.windows) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: middle,
            scrollDelta: const Offset(0, -90),
          ),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(at(middle).$2, greaterThan(1));
        await tester.tap(find.byKey(const ValueKey('score-zoom')));
        await tester.pumpAndSettle();
        expect(at(middle).$2, closeTo(1, .01));
      }
      final mark = at(middle).$1;
      // Tap the painted symbol, including its scaled content transform.
      final row = find
          .descendant(of: surface, matching: find.byType(CustomPaint))
          .evaluate()
          .firstWhere((el) {
            final p = (el.widget as CustomPaint).painter;
            return p is JianpuLinePainter &&
                p.line.notes.any((n) => identical(n.glyph.mark, mark));
          });
      final glyph =
          ((row.widget as CustomPaint).painter! as JianpuLinePainter).line;
      final point = (row.renderObject! as RenderBox).localToGlobal(
        Offset(
          glyph.notes.firstWhere((n) => identical(n.glyph.mark, mark)).x,
          glyph.y,
        ),
      );
      await tester.tapAt(point);
      await tester.pump();
      expect(controller.selection.start, mark.start);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  }

  testWidgets('选段端点与选择列表使用同一谱字，低八度点、两条分时线和高八度点均保留', (tester) async {
    final score = Score.parse('1=G ♭7,__ ♮4 | 0 1.__ -', keepMarks: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScoreRangePicker(
            score: score,
            range: score.fullRange,
            onChanged: (_) {},
          ),
        ),
      ),
    );
    JianpuGlyph printed(Key key) {
      final symbol = tester.widget<JianpuNoteSymbol>(find.byKey(key));
      return JianpuNoteSymbol.lineFor(symbol.note).notes.single.glyph;
    }

    final first = printed(const ValueKey('start-note-symbol')),
        last = printed(const ValueKey('end-note-symbol'));
    expect((first.sign, first.octave, first.beams), ('♭', -1, 2));
    expect((last.digit, last.octave, last.beams), ('1', 1, 2));
    expect(find.textContaining('7,__'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('end-note-symbol')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(JianpuNoteSymbol),
      ),
      findsNWidgets(4),
    );
    expect(
      JianpuNoteSymbol.lineFor(score.notes[1]).notes.single.glyph.sign,
      '♮',
    );
    expect(tester.takeException(), isNull);
  });
}
