import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_editor.dart';

Future<ScoreSheet> openEditor(WidgetTester t) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(390, 720);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  final music = List.filled(4, 'B4 A4 G4 E4 |').join('\n');
  final first = ScoreSheet.fromText('前页', music);
  await t.pumpWidget(
    MaterialApp(
      home: ScoreEditorPage(
        pages: [first, ScoreSheet.fromText('后页', music)],
        tonic: 67,
        legacy: false,
        onChanged: () {},
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(position(t).maxScrollExtent, greaterThan(400));
  return first;
}

ScrollPosition position(WidgetTester t) =>
    t.widget<ListView>(find.byType(ListView)).controller!.position;
Rect viewport(WidgetTester t) =>
    t.getRect(find.byKey(const ValueKey('score-editor-canvas')));
Offset firstNote(WidgetTester t) {
  final row = find.byKey(const ValueKey('editor-staff-0'));
  final line = (t.widget<CustomPaint>(row).painter! as JianpuLinePainter).line;
  final note = line.notes.first;
  return t
      .renderObject<RenderBox>(row)
      .localToGlobal(Offset(note.x, line.staffY(note.glyph.positions.single)));
}

void main() {
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets('从弧线实际端点拖动可修改连弓线范围', (t) async {
      final sheet = ScoreSheet.fromText('连线练习', 'D5:1/3 C5:1/3 B4:1/3 A4 |');
      sheet.link(0, sheet, 2, ArcKind.slur);
      await t.pumpWidget(
        MaterialApp(
          home: ScoreEditorPage(
            pages: [sheet],
            tonic: 62,
            legacy: false,
            onChanged: () {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('连线'));
      await t.pumpAndSettle();
      final row = find.byKey(const ValueKey('editor-staff-0'));
      final line =
          (t.widget<CustomPaint>(row).painter as JianpuLinePainter).line;
      final box = t.renderObject<RenderBox>(row);
      final first = line.notes.first;
      await t.tapAt(
        box.localToGlobal(
          Offset(first.x, line.staffY(first.glyph.positions.first)),
        ),
      );
      await t.pumpAndSettle();
      final tip = line.engraving.curves.first.end;
      final start = box.localToGlobal(tip);
      await t.dragFrom(
        start,
        box.localToGlobal(Offset(line.notes.last.x, tip.dy)) - start,
      );
      await t.pumpAndSettle();
      expect(sheet.arcs.map((a) => (a.start.event, a.end.event)), [(0, 3)]);
    }, variant: TargetPlatformVariant.only(platform));
  }
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '${platform.name} 双指从已选音开始上下翻谱，不改变音符',
      (t) async {
        final first = await openEditor(t), original = first.text;
        final start = firstNote(t);
        final a = await t.startGesture(start);
        final b = await t.startGesture(start + const Offset(70, 20));
        await a.moveBy(const Offset(0, -70));
        await b.moveBy(const Offset(0, -70));
        await t.pump();
        final down = position(t).pixels;
        expect(down, greaterThan(30), reason: '双指上推应露出下面的谱行');
        await a.moveBy(const Offset(0, 40));
        await b.moveBy(const Offset(0, 40));
        await t.pump();
        expect(position(t).pixels, lessThan(down - 15));
        await a.up();
        await b.up();
        await t.pumpAndSettle();
        expect(first.text, original);
        expect(t.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );

    testWidgets(
      '${platform.name} 拖动右侧滑块可到最后一页并返回第一页',
      (t) async {
        final first = await openEditor(t), original = first.text;
        final rect = viewport(t);
        final kind = platform == TargetPlatform.windows
            ? PointerDeviceKind.mouse
            : PointerDeviceKind.touch;
        final top = Offset(rect.right - 5, rect.top + 14);
        final bottom = Offset(top.dx, rect.bottom - 4);
        final drag = await t.startGesture(top, kind: kind);
        await t.pump(const Duration(milliseconds: 550));
        await drag.moveTo(Offset(top.dx, top.dy + 28));
        await drag.moveTo(bottom);
        await t.pumpAndSettle();
        expect(position(t).extentAfter, lessThan(8), reason: '滑块到底应显示最后一行');
        await drag.moveTo(Offset(bottom.dx, bottom.dy - 25));
        await drag.moveTo(Offset(top.dx, rect.top));
        await t.pump();
        expect(position(t).pixels, lessThan(8));
        await drag.up();
        await t.pumpAndSettle();
        expect(first.text, original);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'Windows 精密触控板双指平移能上下翻谱',
    (t) async {
      await openEditor(t);
      final center = viewport(t).center,
          pad = await t.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(center);
      await pad.panZoomUpdate(center, pan: const Offset(0, -35));
      await pad.panZoomUpdate(center, pan: const Offset(0, -115));
      await t.pump();
      final down = position(t).pixels;
      expect(down, greaterThan(50));
      await pad.panZoomUpdate(center, pan: const Offset(0, -35));
      await pad.panZoomEnd();
      await t.pumpAndSettle();
      expect(position(t).pixels, lessThan(down - 30));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Android 单指从谱面空白上下滑动能翻页',
    (t) async {
      final first = await openEditor(t), original = first.text;
      final rect = viewport(t),
          start = Offset(rect.left + 12, rect.bottom - 24);
      for (var i = 0; i < 6; i++) {
        await t.dragFrom(start, Offset(0, -rect.height * .7));
        await t.pumpAndSettle();
      }
      expect(position(t).extentAfter, lessThan(4));
      for (var i = 0; i < 6; i++) {
        await t.dragFrom(
          Offset(start.dx, rect.top + 24),
          Offset(0, rect.height * .7),
        );
        await t.pumpAndSettle();
      }
      expect(position(t).pixels, lessThan(4));
      expect(first.text, original);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Android 在已选音上方的空白单指滑动不会改音',
    (t) async {
      final first = await openEditor(t), original = first.text;
      final row = find.byKey(const ValueKey('editor-staff-0'));
      final line =
          (t.widget<CustomPaint>(row).painter! as JianpuLinePainter).line;
      final blank = t
          .renderObject<RenderBox>(row)
          .localToGlobal(Offset(line.notes.first.x, 3));
      await t.dragFrom(blank, const Offset(0, -60));
      await t.pumpAndSettle();
      expect(position(t).pixels, greaterThan(20));
      expect(first.text, original);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final tool in ['改音', '选段', '连线']) {
    testWidgets(
      '$tool 中第二指接管已开始的编辑，抬指后仍能滚动',
      (t) async {
        final page = await openEditor(t), original = page.text;
        if (tool != '改音') {
          await t.tap(find.text(tool));
          await t.pumpAndSettle();
        }
        final start = firstNote(t);
        final a = await t.startGesture(start);
        await a.moveBy(
          tool == '改音' ? const Offset(0, -5.2) : const Offset(68, 0),
        );
        await t.pump();
        if (tool == '改音') expect(find.text('C5'), findsOneWidget);
        if (tool == '选段') expect(find.textContaining('已选 1 音'), findsNothing);
        final b = await t.startGesture(start + const Offset(55, 18));
        await t.pump();
        expect(find.text('B4'), findsOneWidget);
        if (tool == '选段') expect(find.textContaining('已选 1 音'), findsOneWidget);
        await b.moveBy(const Offset(0, -40));
        await a.moveBy(const Offset(0, -40));
        await t.pump();
        final beforeLift = position(t).pixels;
        expect(beforeLift, greaterThan(24));
        await a.up();
        expect(position(t).pixels, beforeLift);
        await b.moveBy(const Offset(0, -56));
        await t.pump();
        expect(position(t).pixels, greaterThan(beforeLift + 30));
        await b.cancel();
        await t.pumpAndSettle();
        expect(page.text, original);
        expect(page.arcs, isEmpty);
        expect(find.text('B4'), findsOneWidget);
        await t.tap(find.byTooltip('下一音'));
        await t.pumpAndSettle();
        expect(find.text('A4'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'Windows 滚轮每次只滚动一次',
    (t) async {
      await openEditor(t);
      final cursor = TestPointer(42, PointerDeviceKind.mouse);
      await t.sendEventToBinding(cursor.hover(viewport(t).center));
      await t.sendEventToBinding(cursor.scroll(const Offset(0, 90)));
      await t.pumpAndSettle();
      expect(position(t).pixels, closeTo(90, .1));
      await t.sendEventToBinding(cursor.scroll(const Offset(0, -60)));
      await t.pumpAndSettle();
      expect(position(t).pixels, closeTo(30, .1));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
