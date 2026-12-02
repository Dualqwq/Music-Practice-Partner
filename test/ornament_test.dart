import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/jianpu_score.dart';

void main() {
  test('复合装饰音保留主音、谱字、拍长、校对范围以及连线地址', () {
    const text = '1=G {2 ♭3.} ♮4_~颤音>{A4 2,} 5 | - 6~turn';
    final score = Score.parse(text, keepMarks: true);
    final n = score.notes.first, o = n.ornament!;
    expect(n.midi, 72);
    expect(n.beats, .5);
    expect(o.before.map((p) => p.midi), [69, 82]);
    expect(o.after.map((p) => p.midi), [69, 57]);
    expect(o.kind, OrnamentKind.trill);
    expect(score.beats, 3.5);
    expect(scoreTokens(text).map((m) => m.group(0)), [
      '{2 ♭3.} ♮4_~颤音>{A4 2,}',
      '5',
      '6~turn',
    ]);
    final mark = score.marks.first;
    expect(
      text.substring(mark.start, mark.end),
      scoreTokens(text).first.group(0),
    );
    final glyph = JianpuNoteSymbol.lineFor(n).notes.single.glyph;
    expect((glyph.digit, glyph.sign, glyph.beams), ('4', '♮', 1));
    expect(glyph.ornamentsLabel, contains('后倚音'));
    final page = ScoreSheet.fromText('试奏', text);
    page.link(0, page, 2, ArcKind.slur);
    final portable = ScoreBook(
      [page],
      tonic: 67,
      bpm: 90,
      legacyDots: false,
    ).encode();
    expect(portable, startsWith('XIANZHUN-SCORE/3'));
    final reopened = ScoreBook.decode(portable)!.pages.single;
    expect(reopened.text, text);
    expect(reopened.arcs.single.end.event, 2);
    expect(
      Score.parse(reopened.text).notes.last.ornament!.kind,
      OrnamentKind.turn,
    );
    expect(
      ScoreBook.decode(
        portable.replaceFirst('/3', '/2'),
      )!.pages.single.arcs.length,
      1,
    );
    for (final invalid in [
      '{}1',
      '{2',
      '{0}1',
      '{2}0',
      '0~tr',
      '1~other',
      '1>{}',
      '{2}|1',
      '1~tr~tr',
    ]) {
      expect(
        () => Score.parse(invalid),
        throwsFormatException,
        reason: invalid,
      );
    }
  });

  test('读取生成的波形验证倚音、颤音、上下波音、回音和选段的实际音高', () {
    const rate = 24000;
    // Measure periods from positive zero crossings of the exported PCM samples.
    double pitch(ByteData d, double from, double to) {
      final points = <int>[];
      for (
        var i = math.max(1, (from * rate).round());
        i < (to * rate).round();
        i++
      ) {
        if (d.getInt16(44 + 2 * (i - 1), Endian.little) < 0 &&
            d.getInt16(44 + 2 * i, Endian.little) >= 0) {
          points.add(i);
        }
      }
      expect(points.length, greaterThan(3));
      return (points.length - 1) * rate / (points.last - points.first);
    }

    ByteData wave(Score s) =>
        ByteData.sublistView(renderWave(s, 60, Timbre.sine, sampleRate: rate));
    final withGrace = wave(Score.parse('1=C {3}5>{6} 1'));
    expect(withGrace.lengthInBytes, 44 + 4 * rate);
    for (final part in [
      (.012, .064, 64),
      (.2, .4, 67),
      (.935, .984, 69),
      (1.10, 1.25, 60),
    ]) {
      expect(
        pitch(withGrace, part.$1, part.$2),
        closeTo(frequency(part.$3), 1.1),
      );
    }
    for (final pair in {
      'mord': [(.012, .059, 67), (.079, .126, 69), (.26, .32, 67)],
      'lower': [(.012, .059, 67), (.079, .126, 65), (.26, .32, 67)],
      'turn': [
        (.012, .059, 69),
        (.079, .126, 67),
        (.147, .194, 65),
        (.26, .32, 67),
      ],
      'tr': [
        (.012, .054, 67),
        (.077, .123, 69),
        (.148, .19, 67),
        (.944, .987, 67),
      ],
    }.entries) {
      final d = wave(Score.parse('1=C 5~${pair.key}'));
      expect(d.lengthInBytes, 44 + 2 * rate);
      for (final part in pair.value) {
        expect(
          pitch(d, part.$1, part.$2),
          closeTo(frequency(part.$3), 1.2),
          reason: pair.key,
        );
      }
    }
    final tied = Score.parse('1=C {3}5>{6} | - | 1');
    const bar = (start: 1, end: 2);
    final clipped = wave(tied.excerpt(tied.eventsForBars(bar), bars: bar));
    expect(clipped.lengthInBytes, 44 + 2 * rate);
    expect(pitch(clipped, .014, .065), closeTo(frequency(67), 1));
    expect(pitch(clipped, .937, .987), closeTo(frequency(69), 1));
  });
}
