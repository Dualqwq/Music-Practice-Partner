import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/library.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_editor.dart';
import 'package:xianyin/ui/score_page.dart';

void main() {
  test(
    'changing pitch and inserting adjacent notes retain source anchors, grace, voice and cross-page slur',
    () {
      const r = Rect.fromLTWH(.1, .1, .1, .1);
      final sheet = ScoreSheet(
        const ImportedFile('sample.jpg', '乐谱'),
        const ScoreDraft('{3}[C4+E4]_~tr 2 | 3', '', [r, r, r], 1, {1: '校对'}),
      );
      final next = ScoreSheet.fromText('二', 'G4');
      sheet.link(1, next, 0, ArcKind.slur);
      final e = ScoreEdits(sheet, 60, false), anchor = sheet.notes[1];
      e.pitch(0, steps: 1);
      expect(e.score.notes.first.pitches, [60, 65]);
      expect(e.score.notes.first.ornament!.kind, OrnamentKind.trill);
      expect(e.score.notes.first.beats, .5);
      e.pitch(0, sign: 0, chooseSign: true);
      expect(e.score.notes.first.printedAccidental, 0);
      e.insert(1, 'A4_', before: true);
      e.insert(2, '0__', before: false);
      expect(sheet.eventAt(anchor), 2);
      expect(sheet.arcs.single.start.event, 2);
      expect(sheet.pending, 1);
      e.replace(1, '');
      expect(sheet.arcs.single.start.event, 1);
      final saved = ScoreBook.decode(
        ScoreBook(
          [sheet, next],
          tonic: 60,
          bpm: 80,
          legacyDots: false,
          display: ScoreDisplay.staff,
        ).encode(),
      )!;
      expect(
        saved.pages.first.read(60, false).notes.first.printedAccidental,
        0,
      );
      expect(saved.pages.first.arcs.single.end.page, same(saved.pages.last));
      expect(saved.pages.first.eventAt(saved.pages.first.notes[1]), 1);
    },
  );

  test(
    'scoped key changes affect written pitches only in range; rebar keeps exact duration and permits joined pages',
    () {
      final p = ScoreSheet.fromText('一', 'C4 F4 D4:4 - | F4'),
          q = ScoreSheet.fromText('二', 'A4 B4');
      final e = ScoreEdits(p, 60, false), next = ScoreEdits(q, 60, false);
      e.pitch(0, sign: 0, chooseSign: true);
      e.changeSignatures((start: 1, end: 3), fifths: 1);
      expect(e.score.notes.map((n) => n.midi), [60, 66, 62, 65]);
      expect(e.score.notes[1].staff!.fifths, 1);
      final before = e.score.notes
          .map((n) => (n.pitches.join('+'), n.beats))
          .toList();
      e.changeSignatures((start: 0, end: 4), numerator: 3, denominator: 4);
      expect(e.score.measures.map((b) => b.toBeat - b.fromBeat), [3, 3, 2]);
      expect(e.score.notes.map((n) => (n.pitches.join('+'), n.beats)), before);
      next.changeSignatures(
        (start: 0, end: 2),
        numerator: 3,
        denominator: 4,
        beatOffset: 2,
      );
      expect(q.joinsPreviousBar, isTrue);
      expect(next.score.measures.map((b) => b.toBeat - b.fromBeat), [1, 1]);
      p.link(2, q, 0, ArcKind.slur);
      final encoded = ScoreBook(
        [p, q],
        tonic: 60,
        bpm: 92,
        legacyDots: false,
      ).encode();
      expect(encoded, startsWith('XIANZHUN-SCORE/5'));
      final book = ScoreBook.decode(encoded)!;
      expect(book.pages[0].text, p.text);
      expect(book.pages[1].joinsPreviousBar, isTrue);
      expect(book.pages[1].read(60, false).notes.first.staff!.numerator, 3);
      expect(book.pages[0].arcs.single.end.page, same(book.pages[1]));
      final restored = book.pages[0].read(60, false);
      expect(restored.notes.map((n) => (n.pitches.join('+'), n.beats)), before);
      final rows = JianpuLayout.arrange(
        restored,
        p.text,
        900,
        staffMode: true,
      ).lines;
      expect(rows.map((r) => r.notes.first.glyph.staff!.fifths), [0, 1, 0]);
    },
  );

  test(
    'named merged file saves directly in a nested folder, survives source deletion and a name collision',
    () async {
      final root = await Directory.systemTemp.createTemp('mpp-merged-');
      addTearDown(() => root.delete(recursive: true));
      final library = ScoreLibrary(root: Directory('${root.path}/library'));
      await library.createFolder('', '二胡');
      await library.createFolder('二胡', '练习曲');
      final source = await File(
        '${root.path}/page.png',
      ).writeAsBytes([1, 2, 3, 4]);
      final a = ScoreSheet(
        ImportedFile(source.path, '第一张.png'),
        const ScoreDraft('1 2', '', [Rect.zero, Rect.zero]),
      );
      final b = ScoreSheet.fromText('第二张', '3 4');
      a.link(1, b, 0, ArcKind.slur);
      final book = ScoreBook([a, b], tonic: 62, bpm: 81, legacyDots: false);
      final entry = await library.save(
        book,
        title: '长弓',
        destination: '二胡/练习曲',
      );
      expect(entry.parent, '二胡/练习曲');
      await expectLater(
        library.save(book, title: '长弓', destination: entry.parent),
        throwsFormatException,
      );
      await source.delete();
      final result = await library.open(entry.id!);
      expect(result.book.pages.map((p) => p.text), ['1 2', '3 4']);
      expect(File(result.book.pages.first.file!.path).existsSync(), isTrue);
      expect(
        result.book.pages.first.arcs.single.end.page,
        same(result.book.pages.last),
      );
      expect(
        await File(
          '${root.path}/library/${entry.path}/score.xianpu.txt',
        ).exists(),
        isTrue,
      );
    },
  );

  testWidgets(
    'touch editing a clean note and a flagged note in the same staff, including insertion and slur handles',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 830);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final s = ScoreSheet.fromText('练习', 'C4 D4 E4 F4 | G4 A4');
      s.notes.add(SourceNote(3, 5, Rect.zero, '核对'));
      var writes = 0;
      await t.pumpWidget(
        MaterialApp(
          home: ScoreEditorPage(
            pages: [s],
            tonic: 60,
            legacy: false,
            onChanged: () => writes++,
          ),
        ),
      );
      await t.pumpAndSettle();
      Offset point(int event) {
        for (final element in find.byType(CustomPaint).evaluate()) {
          final p = (element.widget as CustomPaint).painter;
          if (p is! JianpuLinePainter) continue;
          final g = p.line.notes
              .where((n) => n.glyph.mark.event == event)
              .firstOrNull;
          if (g != null) {
            return (element.renderObject as RenderBox).localToGlobal(
              Offset(g.x, p.line.y),
            );
          }
        }
        throw StateError('missing head $event');
      }

      await t.dragFrom(point(0), const Offset(0, -10.4));
      await t.pumpAndSettle();
      expect(s.read(60, false).notes.first.midi, 64);
      await t.tap(find.text('待核 1'));
      await t.pump();
      await t.tap(find.text('降号'));
      await t.pumpAndSettle();
      expect(s.read(60, false).notes[1].midi, 61);
      await t.tap(find.text('后插音'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('review-note-input')), 'A4_');
      await t.tap(find.text('应用修改'));
      await t.pumpAndSettle();
      expect(s.read(60, false).notes[2].midi, 69);
      await t.tap(find.text('连线'));
      await t.pumpAndSettle();
      await t.dragFrom(point(0), point(2) - point(0));
      await t.pumpAndSettle();
      expect((s.arcs.single.start.event, s.arcs.single.end.event), (0, 2));
      await t.dragFrom(point(2), point(3) - point(2));
      await t.pumpAndSettle();
      expect(s.arcs.single.end.event, 3);
      await t.tap(find.text('选段'));
      await t.pumpAndSettle();
      await t.dragFrom(point(1), point(2) - point(1));
      await t.pumpAndSettle();
      expect(find.textContaining('已选 2 音'), findsOneWidget);
      await t.tap(find.text('修改拍号 / 调号'));
      await t.pumpAndSettle();
      expect(find.text('应用于 2 个音符或休止'), findsOneWidget);
      await t.tap(find.text('应用到谱面'));
      await t.pumpAndSettle();
      expect(s.read(60, false).notes.length, 7);
      expect(writes, greaterThanOrEqualTo(6));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('practice screen opens the independent editor for typed music', (
    t,
  ) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: ScorePage())));
    await t.tap(find.widgetWithText(FilledButton, '乐谱修改器'));
    await t.pumpAndSettle();
    expect(find.byType(ScoreEditorPage), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('score-editor')), findsOneWidget);
  });
}
