import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_page.dart';

void main() {
  test('连续休止在模型数字范围内复核，超过范围采用印刷数字', () {
    int read(int printed, List<int> scans) {
      final result = decodeStaffReads(
        [
          {
            'mid': [.5, .5],
            'gap': .02,
            'left': .1,
            'right': .9,
            'reads': [
              for (final count in scans)
                [
                  ['clef_G2', '_', '_', '_', '_', .13, .93],
                  ['rest_${count}m', '_', '_', '_', '_', .55, .93],
                ],
            ],
            'bars': [
              {'rest': printed, 'x': .55, 'read': []},
            ],
          },
        ],
        600,
        300,
      )!;
      return Score.parse(result.text).measures.length;
    }

    expect(read(8, [3, 3, 3]), 3);
    expect(read(2, [5, 7, 7]), 2);
    expect(read(16, [8, 8, 8]), 16);
  });
  test('五线谱独立文件保留拼写、双音、休止和精确拍长，结构更改优先', () {
    const key = StaffSignature(
      clef: StaffClef.bass,
      fifths: -2,
      numerator: 6,
      denominator: 8,
    );
    const text = '[Bb2+D3]:3/2 0:1/2 | {F3}Gb3:1/3~tr Ab3:1/3 Bb3:1/3 |';
    final sheet = ScoreSheet.fromText('低声部', text)..staffOverride = key;
    final book = ScoreBook(
      [sheet],
      tonic: 58,
      bpm: 90,
      legacyDots: false,
      display: ScoreDisplay.staff,
    );
    final data = book.encode();
    expect(data, startsWith('XIANZHUN-SCORE/4\n'));
    final restored = ScoreBook.decode(data)!;
    expect(restored.encode(), data);
    expect(restored.pages.single.text, text);
    final raw = jsonDecode(data.substring(data.indexOf('\n') + 1)) as Map;
    final page = raw['pages'][0], staff = page['staff'];
    expect(staff['time'], [6, 8]);
    expect(staff['measures'][0][0], {
      'pitches': ['Bb2', 'D3'],
      'beats': '3/2',
    });
    expect(staff['measures'][1][0]['before'], ['F3']);
    staff['measures'][0][0]['pitches'] = ['A2', 'Db3'];
    String encode() => 'XIANZHUN-SCORE/4\n${jsonEncode(raw)}';
    expect(
      ScoreBook.decode(encode())!.pages.single.text,
      startsWith('[A2+Db3]:3/2'),
    );
    page.remove('text');
    final structured = ScoreBook.decode(encode())!.pages.single;
    expect(structured.staff!.clef, StaffClef.bass);
    expect(Score.parse(structured.text).notes.first.pitches, [45, 49]);
    staff['measures'][0][0]['beats'] = '0/0';
    expect(() => ScoreBook.decode(encode()), throwsFormatException);
  });
  test('双音都进入合成波形，并在选段中保留', () {
    final phrase = Score.parse('0 | [D4+A4] -').excerpt((start: 1, end: 2));
    expect(phrase.notes.single.pitches, [62, 69]);
    final wav = ByteData.sublistView(
      renderWave(phrase, 60, Timbre.sine, sampleRate: 8000),
    );
    double amplitude(double hz) {
      double re = 0, im = 0;
      for (var i = 400; i < 4400; i++) {
        final v = wav.getInt16(44 + 2 * i, Endian.little) / 32768,
            angle = 2 * math.pi * i * hz / 8000;
        re += v * math.cos(angle);
        im += v * math.sin(angle);
      }
      return math.sqrt(re * re + im * im) / 2000;
    }

    expect(amplitude(frequency(62)), greaterThan(.20));
    expect(amplitude(440), greaterThan(.20));
    expect(amplitude(350), lessThan(.01));
  });
  test('谱号、调号、同小节还原与跨小节重置进入具体字形', () {
    const sig = StaffSignature(fifths: 2);
    const source = '[F#4+A4] F4 F4 F#4 | F4 F4 |';
    final s = Score.parse(source, staff: sig, keepMarks: true);
    final marks = JianpuLayout.arrange(
      s,
      source,
      360,
      staffMode: true,
    ).lines.expand((l) => l.notes).map((p) => p.glyph).toList();
    expect(marks.first.positions, [1, 3]);
    expect(marks.map((g) => g.accidentals), [
      [null, null],
      [0],
      [null],
      [1],
      [0],
      [null],
    ]);
    final numbered = JianpuLayout.arrange(
      s,
      source,
      360,
    ).lines.first.notes.first.glyph;
    expect(numbered.digit, '3');
    expect(numbered.upperVoices.single.digit, '5');
  });
  testWidgets('窄屏切换会同步整谱、起终点和弹出的端点列表，并保留选段', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(392, 810);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: ScorePage())));
    Finder paintings(Finder el) => find.descendant(
      of: el,
      matching: find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is JianpuLinePainter,
      ),
    );
    JianpuLinePainter painter(Finder el) =>
        t.widget<CustomPaint>(paintings(el).first).painter!
            as JianpuLinePainter;
    final toggle = find.text('五线谱');
    await t.ensureVisible(toggle);
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(
      painter(find.byType(JianpuEditor)).line.notes.first.glyph.staff,
      isNotNull,
    );
    final start = find.byKey(const ValueKey('start-note-symbol')),
        end = find.byKey(const ValueKey('end-note-symbol'));
    await t.ensureVisible(start);
    await t.pumpAndSettle();
    expect(painter(start).line.notes.first.glyph.staff, isNotNull);
    expect(painter(end).line.notes.first.glyph.staff, isNotNull);
    await t.tap(start);
    await t.pumpAndSettle();
    expect(
      painter(find.byType(AlertDialog)).line.notes.first.glyph.staff,
      isNotNull,
    );
    final choices = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(ListTile),
    );
    await t.tap(choices.at(1));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    final old = t.widget<JianpuNoteSymbol>(start).note.label;
    expect(old, '2_');
    await t.ensureVisible(find.text('简谱'));
    await t.tap(find.text('简谱'));
    await t.pumpAndSettle();
    expect(painter(start).line.notes.first.glyph.staff, isNull);
    expect(t.widget<JianpuNoteSymbol>(start).note.label, old);
    expect(t.takeException(), isNull);
  });
}
