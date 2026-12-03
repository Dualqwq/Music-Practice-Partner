import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_editor.dart';

JianpuGlyph glyph(ScoreNote note, {bool staff = false}) =>
    JianpuNoteSymbol.lineFor(note, staffMode: staff).notes.single.glyph;

(String, String, int) reading(JianpuGlyph g) => (g.sign, g.digit, g.octave);

void main() {
  test('G 调按照音名与主音八度换算，保留同音异名和和弦各声部', () {
    final notes = Score.parse(
      '1=G4 E4 E5 F4 F#4 E#4 #6, b7, [F4+Db4+E#5]',
    ).notes;
    expect(notes.take(7).map((n) => reading(glyph(n))), [
      ('', '6', -1),
      ('', '6', 0),
      ('♭', '7', -1),
      ('', '7', -1),
      ('♯', '6', -1),
      ('♯', '6', -1),
      ('♭', '7', -1),
    ]);
    expect(notes.take(7).map((n) => n.staff!.spell(n).single), [
      'E4',
      'E5',
      'F4',
      'F#4',
      'E#4',
      'E#4',
      'F4',
    ]);
    expect(reading(glyph(Score.parse('1=G3 E4').notes.single)), ('', '6', 0));

    final chord = notes.last,
        low = glyph(chord),
        staff = glyph(chord, staff: true);
    expect(chord.staff!.spell(chord), ['Db4', 'F4', 'E#5']);
    expect(reading(low), ('♭', '5', -1));
    expect(low.upperVoices, [
      (digit: '7', sign: '♭', octave: -1),
      (digit: '6', sign: '♯', octave: 0),
    ]);
    expect(staff.positions, [-1, 1, 7]);
    expect(staff.accidentals, [-1, 0, 1]);
  });

  test('15 个调号中的升降级数与五线谱双向换算保留音级、八度和实际音高', () {
    for (var fifths = -7; fifths <= 7; fifths++) {
      final key = StaffSignature(fifths: fifths);
      for (final sign in ['', '#', 'b']) {
        for (final octave in [',', '', '.']) {
          final words = [for (var i = 1; i <= 7; i++) '$sign$i$octave'];
          final score = Score.parse('1=${key.tonicName}4 ${words.join(' ')}');
          expect(score.notes.first.staff!.fifths, fifths);
          expect(key.tonicWithOctave(score.tonic), '${key.tonicName}4');
          final letters = [for (final n in score.notes) key.spell(n).single];
          final absolute = Score.parse(
            '1=${key.tonicName}4 ${letters.join(' ')}',
          );
          for (var i = 0; i < 7; i++) {
            final fromNumber = score.notes[i], fromName = absolute.notes[i];
            expect(fromNumber.midi, fromName.midi);
            expect(
              reading(glyph(fromName)),
              (
                sign == '#'
                    ? '♯'
                    : sign == 'b'
                    ? '♭'
                    : '',
                '${i + 1}',
                octave == ','
                    ? -1
                    : octave == '.'
                    ? 1
                    : 0,
              ),
              reason: '${key.tonicName}4 ${words[i]} / ${letters[i]}',
            );
            expect(
              glyph(fromName, staff: true).positions,
              glyph(fromNumber, staff: true).positions,
            );
          }
        }
      }
    }
  });

  test('降 C 的局部转调沿用谱面上首调 1 的书写八度', () {
    final score = Score.parse(
      '1=G4 1 1 1',
      staffChanges: {
        1: const StaffSignature(fifths: -7),
        2: const StaffSignature(fifths: 1),
      },
    );
    expect(score.notes.map((n) => n.midi), [67, 59, 67]);
    expect(score.notes.map((n) => n.staff!.spell(n).single), [
      'G4',
      'Cb4',
      'G4',
    ]);
    for (final n in score.notes) {
      expect(reading(glyph(n)), ('', '1', 0));
    }
  });

  test('降 G 调的谱图和文字谱在编辑、存档与重载后保留调号拼写', () {
    for (final p in [
      ScoreSheet.fromText('图谱', '1 #7 b4', detectedTonic: 'G♭4'),
      ScoreSheet.fromText('文字', '1=Gb4 1 #7 b4'),
    ]) {
      final tonic = p.effectiveTonic(62), edits = ScoreEdits(p, tonic, false);
      expect(edits.score.notes.first.staff!.tonicName, 'Gb');
      final before = edits.score.notes.map((n) => n.pitches).toList();
      edits.changeSignatures((start: 0, end: 3), numerator: 3, denominator: 4);
      final book = ScoreBook(
        [p],
        tonic: tonic,
        bpm: 80,
        legacyDots: false,
        display: ScoreDisplay.staff,
      );
      final after = ScoreBook.decode(
        book.encode(),
      )!.pages.single.read(tonic, false);
      expect(after.notes.map((n) => n.pitches), before);
      expect(after.notes.first.staff!.fifths, -6);
      expect(reading(glyph(after.notes.last)), ('♭', '4', 0));
    }
  });

  for (final size in [
    const Size(390, 844),
    const Size(1080, 700),
    const Size(740, 360),
  ]) {
    testWidgets('选中音在两种主谱面设置下并排显示，局部转调和跨页换谱同步 (${size.width})', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final g = ScoreSheet.fromText('示例', '1=G4 1 | E4_ E4 0 ?');
      g.signatures[g.point(2)] = const StaffSignature(
        fifths: -3,
        clef: StaffClef.bass,
      );
      final second = ScoreSheet.fromText('下一页', '1=D4 [F#4+A4]');
      final outer = size.width < 500
          ? ScoreDisplay.staff
          : ScoreDisplay.numbered;
      await t.pumpWidget(
        MaterialApp(
          home: NotationScope(
            mode: outer,
            child: ScoreEditorPage(
              pages: [g, second],
              tonic: 62,
              legacy: false,
              initialEvent: 1,
              onChanged: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Finder symbol(ScoreDisplay mode) => find.byWidgetPredicate(
        (w) => w is JianpuNoteSymbol && w.mode == mode,
      );
      JianpuGlyph shown(ScoreDisplay mode) {
        final paint = t.widget<CustomPaint>(
          find.descendant(of: symbol(mode), matching: find.byType(CustomPaint)),
        );
        return (paint.painter! as JianpuLinePainter).line.notes.single.glyph;
      }

      Future<void> next() async {
        await t.tap(find.byTooltip('下一音'));
        await t.pumpAndSettle();
      }

      const num = ScoreDisplay.numbered, staff = ScoreDisplay.staff;
      expect(find.text('第 1 页 · 第 2 小节 · 4/4 · 1 = G4'), findsOneWidget);
      expect(find.text('E4'), findsOneWidget);
      expect(
        t.getRect(symbol(num)).right,
        lessThan(t.getRect(symbol(staff)).left),
      );
      expect(
        t.getCenter(symbol(num)).dy,
        closeTo(t.getCenter(symbol(staff)).dy, .1),
      );
      expect((reading(shown(num)), shown(num).beams), (('', '6', -1), 1));
      expect(shown(staff).positions, [0]); // E4 on the bottom treble line.
      final canvas = t.getRect(
        find.byKey(const ValueKey('score-editor-canvas')),
      );
      final row = find.byKey(const ValueKey('editor-staff-0'));
      final line =
          (t.widget<CustomPaint>(row).painter! as JianpuLinePainter).line;
      final selected = line.notes.singleWhere((p) => p.glyph.mark.event == 1);
      final point = t
          .renderObject<RenderBox>(row)
          .localToGlobal(
            Offset(selected.x, line.staffY(selected.glyph.positions.single)),
          );
      expect(canvas.contains(point), isTrue);
      expect(shown(staff).staff!.fifths, 1);
      await next();
      expect(find.textContaining('1 = E♭4'), findsOneWidget);
      expect(
        (reading(shown(num)), shown(staff).staff!.clef),
        (('♯', '1', 0), StaffClef.bass),
      );
      await next();
      expect((shown(num).digit, shown(staff).digit), ('0', '0'));
      expect(find.text('休止符'), findsOneWidget);
      await next();
      expect((shown(num).digit, shown(staff).digit), ('?', '?'));
      expect(find.text('待辨音'), findsOneWidget);
      await next();
      expect(find.text('第 2 页 · 第 1 小节 · 4/4 · 1 = D4'), findsOneWidget);
      expect(find.text('F♯4 · A4'), findsOneWidget);
      expect(
        (shown(num).digit, shown(num).upperVoices.single.digit),
        ('3', '5'),
      );
      expect(shown(staff).positions, [1, 3]);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('拖动中即预览；松手提交，取消手势或越界都保留原谱；还原号同时反映在两谱', (t) async {
    final p = ScoreSheet.fromText('两种读法', '1=G E4 | B4');
    var writes = 0;
    await t.pumpWidget(
      MaterialApp(
        home: ScoreEditorPage(
          pages: [p],
          tonic: 67,
          legacy: false,
          onChanged: () => writes++,
        ),
      ),
    );
    await t.pumpAndSettle();
    final staff = find.byKey(const ValueKey('editor-staff-0'));
    final painter = t.widget<CustomPaint>(staff).painter! as JianpuLinePainter;
    final point = t
        .renderObject<RenderBox>(staff)
        .localToGlobal(Offset(painter.line.notes.first.x, painter.line.y));
    Finder read(String name) => find.bySemanticsLabel(RegExp('^$name，'));
    Future<void> moveAndCheck({bool cancel = false}) async {
      final drag = await t.startGesture(point);
      await drag.moveBy(const Offset(0, -5.2));
      await t.pump();
      expect(find.text('F♯4'), findsOneWidget);
      expect(read('简谱，低音7'), findsOneWidget);
      expect(p.text, '1=G E4 | B4');
      if (cancel) {
        await drag.cancel();
      } else {
        await drag.up();
      }
      await t.pumpAndSettle();
    }

    await moveAndCheck(cancel: true);
    expect(find.text('E4'), findsOneWidget);
    expect(writes, 0);
    final invalid = await t.startGesture(point);
    await invalid.moveBy(const Offset(0, -218));
    await t.pump();
    expect(find.text('E4'), findsOneWidget);
    await invalid.up();
    await t.pumpAndSettle();
    expect(writes, 0);
    await moveAndCheck();
    expect(writes, 1);
    expect(p.read(67, false).notes.first.midi, 66);
    await t.tap(find.widgetWithText(ChoiceChip, '还原'));
    await t.pumpAndSettle();
    expect(find.text('F4'), findsOneWidget);
    expect(read('简谱，低音♭7'), findsOneWidget);
    expect(p.read(67, false).notes.first.midi, 65);
    expect(writes, 2);
    expect(t.takeException(), isNull);
  });
}
