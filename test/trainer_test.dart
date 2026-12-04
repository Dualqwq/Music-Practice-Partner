import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/audio/pitch.dart';
import 'package:xianyin/audio/song.dart';
import 'package:xianyin/main.dart';
import 'package:xianyin/score/reader.dart';

void main() {
  test('分弓中强第二、第三谐波仍读基音，纯音保持原八度', () {
    final meter = PitchMeter();
    const spectra = [
      [0.136, 1.0, .066, .115, .142, .428],
      [.10, .17, 1.0, .08, .06, .23],
      [1.0],
    ];
    for (final hz in [146.832, 293.665, 440.0, 740.0, 1318.51]) {
      for (final spectrum in spectra) {
        final samples = Float32List.fromList(
          List.generate(PitchMeter.frameSize, (i) {
            final phase = 2 * math.pi * hz * i / PitchMeter.sampleRate;
            var value = 0.0;
            for (var h = 0; h < spectrum.length; h++) {
              value += .35 * spectrum[h] * math.sin((h + 1) * phase + h * .37);
            }
            return value;
          }),
        );
        final observed = meter.analyze(samples, 7)!;
        expect(
          1200 * (math.log(observed.hz / hz) / math.ln2).abs(),
          lessThan(2),
          reason: '$hz $spectrum',
        );
      }
    }
  });
  test('六声部根据手机可用内存选择，五声部始终可选', () {
    expect(useSixStems(requested: true, availableMiB: 2650), isFalse);
    expect(useSixStems(requested: true, availableMiB: 4200), isTrue);
    expect(useSixStems(requested: false, availableMiB: 4200), isFalse);
    expect(useSixStems(requested: true), isTrue);
  });
  test('A4、D4、弱基音和静音', () {
    final meter = PitchMeter();
    for (final hz in [293.664768, 440.0, 445.0, 875.0, 1760.0]) {
      final frame = Float32List.fromList(
        List.generate(PitchMeter.frameSize, (i) {
          final t = 2 * math.pi * hz * i / PitchMeter.sampleRate;
          return .12 * math.sin(t) +
              .31 * math.sin(2 * t) +
              .18 * math.sin(3 * t);
        }),
      );
      final result = meter.analyze(frame, 5)!;
      expect(
        1200 * (math.log(result.hz / hz) / math.ln2).abs(),
        lessThan(1),
        reason: '$hz Hz',
      );
      expect(
        result.partials[1].dbfs - result.partials[0].dbfs,
        closeTo(20 * math.log(.31 / .12) / math.ln10, .3),
      );
    }
    final detuned = meter.analyze(
      Float32List.fromList(
        List.generate(
          2048,
          (i) => .4 * math.sin(2 * math.pi * 445 * i / 24000),
        ),
      ),
      7,
    )!;
    expect(detuned.nearest, 69);
    expect(detuned.deltaHz, closeTo(5, .05));
    expect(detuned.cents, closeTo(19.56, .15));
    expect(meter.analyze(Float32List(2048), 3), isNull);
    final rng = math.Random(21);
    expect(
      meter.analyze(
        Float32List.fromList(
          List.generate(2048, (_) => rng.nextDouble() * .3 - .15),
        ),
        3,
      ),
      isNull,
    );
  });
  test('调号、八度、休止、延音与 WAV 时长', () {
    final s = Score.parse("1=D 1 2/ #4· | 0 5, - 1' A4:1/2");
    expect(s.notes.map((n) => n.midi), [62, 64, 68, null, 57, 74, 69]);
    expect(s.beats, 7.5);
    final wave = renderWave(s, 120, Timbre.sine);
    expect(wave.length, 44 + (24000 * s.beats * .5).round() * 2);
    expect(ascii.decode(wave.sublist(0, 4)), 'RIFF');
    expect(() => Score.parse('1 水 2'), throwsFormatException);
    expect(() => Score.parse('1:1/0'), throwsFormatException);
  });
  test('弱起、跨节延音、缺少首拍', () {
    final s = Song.decode(
      'D\t4\nB\t0.5\nM\t0.5\nM\t2.5\nN\t1\t2.0\t3.1\t50\t50\t0.8\t2.0,50\n',
    );
    final bars = s.measures();
    expect(bars.map((b) => b.label), ['首拍前', '第 1 小节', '第 2 小节']);
    expect(bars[1].notes.single, bars[2].notes.single);
    expect(Song.decode('D\t1.2\n').measures().single.label, '待定拍段');
  });
  test('后台合成的 A4 音频可按样本重新测出 440 Hz', () async {
    final bytes = await renderInBackground(
      Score.parse('A4'),
      120,
      Timbre.bowed,
    );
    final pcm = ByteData.sublistView(bytes);
    final window = Float32List.fromList(
      List.generate(
        2048,
        (i) => pcm.getInt16(44 + 2 * (i + 1200), Endian.little) / 32768,
      ),
    );
    final measured = PitchMeter().analyze(window, 5)!;
    expect(measured.hz, closeTo(440, .03));
  });
  test('简谱组件、八度点和减时线进入可演奏文本', () {
    final raw = File('test/printed.rgba').readAsBytesSync();
    final draft = recognize(
      raw,
      360,
      82,
      File('assets/digits.json').readAsStringSync(),
    );
    expect(draft.text, "1 2 3' | 5/ 6 0");
    expect(Score.parse(draft.text).beats, 5.5);
  });
  test('单行高音谱表按线间位置读取 E4 G4 A4', () {
    const width = 260, height = 118;
    final page = Uint8List(width * height * 4)
      ..fillRange(0, width * height * 4, 255);
    void dot(int x, int y) {
      for (var c = 0; c < 3; c++) {
        page[4 * (y * width + x) + c] = 0;
      }
    }

    for (var y = 35; y <= 75; y += 10) {
      for (var x = 8; x < 249; x++) {
        dot(x, y);
      }
    }
    for (final head in [(80, 75), (141, 65), (201, 60)]) {
      for (var y = -4; y <= 4; y++) {
        for (var x = -6; x <= 6; x++) {
          if (x * x / 36 + y * y / 16 <= 1) {
            dot(head.$1 + x, head.$2 + y);
          }
        }
      }
      for (var y = head.$2 - 26; y < head.$2; y++) {
        dot(head.$1 + 5, y);
      }
    }
    final draft = recognize(
      page,
      width,
      height,
      File('assets/digits.json').readAsStringSync(),
    );
    expect(Score.parse(draft.text).notes.map((n) => n.midi), [64, 67, 69]);
  });
  testWidgets('窄屏三页可进入且无需开启话筒', (tester) async {
    tester.view.physicalSize = const Size(392, 825);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const Studio());
    await tester.pumpAndSettle();
    expect(find.text('开启监听'), findsOneWidget);
    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pumpAndSettle();
    expect(find.text('选择音频'), findsOneWidget);
    await tester.tap(find.byType(NavigationDestination).at(2));
    await tester.pumpAndSettle();
    expect(find.text('导入谱图'), findsOneWidget);
  });
  for (final size in const [Size(392, 825), Size(1120, 800)]) {
    testWidgets('关于琴搭子显示完整的作者、许可与反馈邮箱（${size.width}）', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const Studio());
      await tester.pumpAndSettle();
      final about = size.width < 870
          ? find.byTooltip('关于琴搭子')
          : find.text('关于琴搭子');
      await tester.tap(about);
      await tester.pumpAndSettle();
      final dialog = find.byType(AboutDialog);
      final body = tester.widget<SelectableText>(
        find.descendant(of: dialog, matching: find.byType(SelectableText)),
      );
      expect(
        body.data,
        '琴搭子（英文名 Music Practice Partner）是由 github 用户 Dualqwq 开发的音乐练习辅助工具，'
        '项目以 Apache 2.0 协议开源。问题反馈请联系 dualqwq@gmail.com',
      );
      final labels = MaterialLocalizations.of(tester.element(dialog));
      expect(find.text(labels.viewLicensesButtonLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
