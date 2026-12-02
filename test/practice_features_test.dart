import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/audio/pitch.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/metronome.dart';
import 'package:xianyin/ui/tuner.dart';

void main() {
  test('下划线、八度、变音和附点可组合，旧谱有显式兼容模式', () {
    final score = Score.parse(
      r'1=D 5_ 5__ 5. 5.. 5, ♯4._ b7__ 2\_\_ 5_. 5 _ 5· 5:0.75',
    );
    expect(score.notes.map((n) => n.beats), [
      .5,
      .25,
      1,
      1,
      1,
      .5,
      .25,
      .25,
      .5,
      .5,
      1.5,
      .75,
    ]);
    expect(score.notes.map((n) => n.midi), [
      69,
      69,
      81,
      93,
      57,
      80,
      72,
      64,
      81,
      69,
      69,
      69,
    ]);
    expect(Score.parse('5.', legacyDots: true).beats, 1.5);
  });
  test('A4 调整会同时改变合成与误差基准，并保留原始实测 Hz', () async {
    final data = ByteData.sublistView(
      await renderInBackground(Score.parse('A4'), 100, Timbre.sine, a4: 442.3),
    );
    final frame = Float32List.fromList(
      List.generate(
        2048,
        (i) => data.getInt16(44 + 2 * (i + 1200), Endian.little) / 32768,
      ),
    );
    final m = PitchMeter().analyze(frame, 4, a4: 442.3)!;
    expect(m.hz, closeTo(442.3, .03));
    expect(m.nearest, 69);
    expect(m.cents, closeTo(0, .1));
    expect(m.deltaHz, closeTo(0, .03));
    expect(PitchMeter().analyze(frame, 4)!.deltaHz, closeTo(2.3, .03));
  });
  test('调整前文不会丢失下一处校对的原图位置', () {
    final sheet = ScoreSheet(
      const ImportedFile('test', 'p1'),
      const ScoreDraft(
        '1=G 1 2__ | ? 3.',
        '',
        [Rect.zero, Rect.zero, Rect.zero, Rect.zero],
        1,
        {2: '模糊'},
      ),
    );
    final issue = sheet.notes[2];
    sheet.edit('1=G #1. 2__ | ? 3.');
    expect(sheet.text.substring(issue.start, issue.end), '?');
    sheet.edit('1=G #1. 2__ | b7,_ 3.');
    expect(sheet.text.substring(issue.start, issue.end), 'b7,_');
    expect(sheet.eventAt(issue), 2);
    expect(scoreTokens(r"1=G 1\_ - | ♯4._ 0:4 ?").map((m) => m.group(0)), [
      r'1\_',
      '♯4._',
      '0:4',
      '?',
    ]);
  });
  test('逻辑重音和复拍的 BPM 单位', () {
    final four = Meter.choices.singleWhere((m) => m.label == '4/4');
    final six = Meter.choices.singleWhere((m) => m.label == '6/8');
    expect(List.generate(4, four.accent), ['强', '弱', '次强', '弱']);
    expect(List.generate(6, six.accent), ['强', '弱', '弱', '次强', '弱', '弱']);
    expect(six.subdivisions, 3);
  });
  testWidgets('琴键左滑进入高音，反向恢复；滑动不会误发音', (tester) async {
    int? played;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 490,
            child: ScrollingPiano(
              span: 2,
              selected: 62,
              sounding: null,
              onNote: (n) => played = n,
            ),
          ),
        ),
      ),
    );
    expect(find.text('C4 – B5'), findsOneWidget);
    final scroll = find.byKey(const Key('scrolling-piano'));
    final c = tester.widget<SingleChildScrollView>(scroll).controller!;
    final start = c.offset;
    await tester.drag(scroll, const Offset(-230, 0));
    await tester.pumpAndSettle();
    expect(c.offset, greaterThan(start + 150));
    expect(played, isNull);
    await tester.drag(scroll, const Offset(230, 0));
    await tester.pumpAndSettle();
    expect(c.offset, closeTo(start, 4));
    expect(played, isNull);
    await tester.tapAt(tester.getTopLeft(scroll) + const Offset(15, 75));
    await tester.pump();
    expect(played, 60);
  });
}
