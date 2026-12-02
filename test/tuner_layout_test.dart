import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/audio/pitch.dart';
import 'package:xianyin/ui/tuner.dart';

class _Tones implements MicrophoneInput {
  double hz = 442;
  int polls = 0, opens = 0, closes = 0;
  bool active = false;
  Completer<void>? permission;
  @override
  Future<void> openMic() async {
    opens++;
    final previousCloses = closes;
    if (permission != null) await permission!.future;
    if (closes == previousCloses) active = true;
  }

  @override
  void closeMic() {
    closes++;
    active = false;
  }

  @override
  Float32List pollMic() {
    if (!active) throw StateError('试图读取已关闭的话筒');
    polls++;
    return Float32List.fromList(
      List.generate(
        PitchMeter.frameSize,
        (i) => .7 * math.sin(2 * math.pi * hz * i / PitchMeter.sampleRate),
      ),
    );
  }
}

Future<void> _showTab(
  WidgetTester tester,
  _Tones tones,
  int tab, {
  double a4 = 440,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: IndexedStack(
        index: tab,
        children: [
          TunerPage(visible: tab == 0, microphone: tones, a4: a4),
          const Text('其他页面'),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('切到其他页持续测音，返回立即显示新读数，手动停止后不再采集', (tester) async {
    final tones = _Tones()..hz = 440;
    await _showTab(tester, tones, 0);
    await tester.tap(find.text('开启监听'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('标准 440.00 Hz'), findsOneWidget);
    await _showTab(tester, tones, 1, a4: 442);
    tones.hz = 884;
    final before = tones.polls;
    for (var tick = 0; tick < 3; tick++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tones.polls, before + 3);
    expect(tones.closes, 0);
    await _showTab(tester, tones, 0, a4: 442);
    expect(find.text('停止监听'), findsOneWidget);
    expect(find.text('标准 884.00 Hz'), findsOneWidget);
    expect(tones.opens, 1);
    await tester.tap(find.text('停止监听'));
    await tester.pump();
    await _showTab(tester, tones, 1);
    await tester.pump(const Duration(seconds: 1));
    await _showTab(tester, tones, 0);
    expect(tones.polls, before + 3);
    expect(tones.active, isFalse);
    expect(find.text('开启监听'), findsOneWidget);
  });

  testWidgets('授权期间切页仍能开始监听，应用退到后台会释放麦克风', (tester) async {
    final tones = _Tones()..permission = Completer<void>();
    await _showTab(tester, tones, 0);
    await tester.tap(find.text('开启监听'));
    await tester.pump();
    expect(find.text('正在开启…'), findsOneWidget);
    await _showTab(tester, tones, 1);
    tones.permission!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tones.polls, 1);
    expect(tones.active, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _showTab(tester, tones, 0);
    expect(tones.active, isFalse);
    expect(find.text('开启监听'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tones.polls, 1);
  });

  testWidgets('应用在授权结果到达前暂停或退出，不会在授权完成后开启录音', (tester) async {
    for (final dispose in [false, true]) {
      final tones = _Tones()..permission = Completer<void>();
      await _showTab(tester, tones, 0);
      await tester.tap(find.text('开启监听'));
      await tester.pump();
      if (dispose) {
        await tester.pumpWidget(const SizedBox());
      } else {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      tones.permission!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tones.active, isFalse);
      expect(tones.polls, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Android 窄窗改变实测频率时三个指标和下方键盘保持原位', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [320.0, 360.0, 400.0]) {
      tester.view.physicalSize = Size(width, 980);
      final tones = _Tones();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: TunerPage(
              key: ValueKey(width),
              visible: true,
              microphone: tones,
            ),
          ),
        ),
      );
      await tester.tap(find.text('开启监听'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 199));
      expect(tones.polls, 0);
      List<Offset> positions() => [
        for (final label in [
          '实测基频',
          '频率差',
          '音分差',
          '标准音键盘',
          '条长相对最强谐波，电平以数字满幅为 0 dBFS。',
        ])
          tester.getTopLeft(find.text(label)),
      ];
      final expected = positions();
      for (final hz in [55.2, 442.1, 2389.5, 68.331]) {
        tones.hz = hz;
        final previous = tones.polls;
        await tester.pump(const Duration(milliseconds: 200));
        expect(tones.polls, previous + 1);
        if (hz == 442.1) expect(find.text('最近标准音'), findsOneWidget);
        expect(positions(), expected, reason: '窗宽 $width，频率 $hz Hz');
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
