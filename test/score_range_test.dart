import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/audio/pitch.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/ui/score_page.dart';
import 'package:xianyin/ui/score_range.dart';

void main() {
  test('选段生成的音高、休止、跨小节延音和采样长度都按所选 BPM', () {
    final score = Score.parse('1=D 1 2/ | 0 5 | - 7');
    final phrase = score.excerpt((start: 1, end: 4));
    expect(phrase.notes.map((n) => (n.label, n.measure, n.beats)), [
      ('2/', 1, .5),
      ('0', 2, 1.0),
      ('5', 2, 2.0),
    ]);
    for (final bpm in [60.0, 120.0]) {
      final wav = renderWave(phrase, bpm, Timbre.sine);
      const sr = PitchMeter.sampleRate;
      final framesPerBeat = sr * 60 / bpm;
      expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
      expect(wav.length, 44 + (framesPerBeat * 3.5).round() * 2);
      final pcm = ByteData.sublistView(wav);
      double at(double beat) {
        final start = (beat * framesPerBeat).round();
        final frame = Float32List.fromList(
          List.generate(
            PitchMeter.frameSize,
            (i) => pcm.getInt16(44 + (start + i) * 2, Endian.little) / 32768,
          ),
        );
        return PitchMeter().analyze(frame, 3)!.hz;
      }

      expect(at(.1), closeTo(frequency(64), .1));
      expect(
        wav
            .sublist(
              44 + 2 * (.5 * framesPerBeat).round(),
              44 + 2 * (1.5 * framesPerBeat).round(),
            )
            .every((v) => v == 0),
        isTrue,
      );
      expect(at(2.5), closeTo(440, .1));
    }
    expect(score.excerpt(score.fullRange), same(score));
  });

  testWidgets('手机拖动边界与窗口，改变速度、文本和恢复全谱', (tester) async {
    tester.view.physicalSize = const Size(392, 830);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ScorePage())),
    );
    final editor = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == '简谱或音名',
    );
    final speed = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.suffixText == 'BPM',
    );
    await tester.enterText(editor, '1 2/ | 0 5 - 1/');
    await tester.pumpAndSettle();
    final strip = find.byKey(const ValueKey('score-range-strip'));
    await tester.ensureVisible(strip);
    await tester.pumpAndSettle();
    final r = tester.getRect(strip), step = (r.width - 36) / 5;
    Offset pos(double i) => Offset(r.left + 18 + step * i, r.center.dy);
    await tester.dragFrom(pos(0), Offset(step, 0));
    await tester.pumpAndSettle();
    await tester.dragFrom(pos(5), Offset(-step, 0));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 2–4 个音符或休止  ·  3.5 拍'), findsOneWidget);
    await tester.dragFrom(
      pos(2.5),
      Offset(step, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('第 3–5 个音符或休止  ·  3.5 拍'), findsOneWidget);
    await tester.ensureVisible(speed);
    await tester.enterText(speed, '120');
    await tester.pumpAndSettle();
    expect(find.textContaining('3.5 拍  ·  1.75 秒'), findsOneWidget);
    expect(find.text('播放选段'), findsOneWidget);
    expect(find.text('导出选段 WAV'), findsOneWidget);
    await tester.enterText(editor, '0 1');
    await tester.pumpAndSettle();
    expect(find.textContaining('第 2–2 个音符或休止'), findsOneWidget);
    await tester.ensureVisible(find.text('选全谱'));
    await tester.tap(find.text('选全谱'));
    await tester.pumpAndSettle();
    expect(find.text('播放乐谱'), findsOneWidget);
    await tester.enterText(editor, '?');
    await tester.pumpAndSettle();
    expect(strip, findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '播放乐谱'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('长谱单音窗口可平移到谱首并用下端柄扩大', (tester) async {
    final score = Score(List.generate(320, (i) => const ScoreNote(62, 1)));
    NoteRange range = (start: 149, end: 150);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: StatefulBuilder(
                builder: (_, update) => ScoreRangePicker(
                  score: score,
                  range: range,
                  onChanged: (next) => update(() => range = next),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final strip = tester.getRect(
      find.byKey(const ValueKey('score-range-strip')),
    );
    final step = (strip.width - 36) / score.notes.length;
    double x(double index) => strip.left + 18 + index * step;
    await tester.dragFrom(
      Offset(x(149.5), strip.center.dy),
      const Offset(-180, 0),
    );
    await tester.pumpAndSettle();
    expect(range, (start: 0, end: 1));
    await tester.dragFrom(
      Offset(x(1), strip.bottom - 14),
      Offset(step * 40, 0),
    );
    await tester.pumpAndSettle();
    expect(range, (start: 0, end: 41));
  });

  testWidgets('在有留白的原图上逆向划选，与文字谱使用相同的事件范围', (tester) async {
    final draft = recognize(
      File('test/printed.rgba').readAsBytesSync(),
      360,
      82,
      File('assets/digits.json').readAsStringSync(),
    );
    final score = Score.parse(draft.text);
    expect(draft.noteBounds, hasLength(score.notes.length));
    var selected = score.fullRange;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 360,
            height: 190,
            child: StatefulBuilder(
              builder: (context, update) => ScoreImageSelection(
                draft: draft,
                range: selected,
                onChanged: (range) => update(() => selected = range),
                child: const ColoredBox(color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
    final r = tester.getRect(
      find.byKey(const ValueKey('score-image-selection')),
    );
    Offset point(int note) =>
        r.topLeft +
        Offset(
          360 * draft.noteBounds[note].center.dx,
          (190 - 82) / 2 + 82 * draft.noteBounds[note].center.dy,
        );
    await tester.dragFrom(point(4), point(1) - point(4));
    await tester.pumpAndSettle();
    expect(selected, (start: 1, end: 5));
    expect(score.excerpt(selected).notes.map((n) => n.label), [
      '2',
      "3'",
      '5/',
      '6',
    ]);
    expect(score.excerpt(selected).beats, 3.5);
    await tester.tapAt(point(5));
    await tester.pumpAndSettle();
    expect(score.excerpt(selected).notes.single.midi, isNull);
  });
}
