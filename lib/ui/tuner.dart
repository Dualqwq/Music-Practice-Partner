import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import '../audio/music.dart';
import '../audio/device.dart';
import '../audio/pitch.dart';
import '../audio/live_pitch.dart';
import '../audio/capture_frames.dart';
import '../main.dart' show PageBody;
import 'style.dart';

class TunerPage extends StatefulWidget {
  const TunerPage({
    super.key,
    required this.visible,
    this.a4 = 440,
    this.octaves = 2,
    this.microphone,
    this.inputAnalyzer,
  });
  final bool visible;
  final MicrophoneInput? microphone;
  final PitchMeter? inputAnalyzer;
  final double a4;
  final int octaves;
  @override
  State<TunerPage> createState() => _TunerPageState();
}

class _TunerPageState extends State<TunerPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final device = AudioDevice.instance;
  LivePitch? analyzer;
  final needle = ValueNotifier<double>(0);
  late final Ticker motion;
  Duration lastFrame = Duration.zero;
  double target = 0;
  MicrophoneInput get mic => widget.microphone ?? device;
  bool listening = false, opening = false;
  Timer? poll, release;
  Reading? reading;
  int partials = 5, key = 62;
  int? sounding;
  int keyPress = 0;
  double seconds = 1.5;
  int micGeneration = 0, lastSound = 0, lastLabels = -10;
  int observations = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    motion = createTicker((elapsed) {
      final dt = (elapsed - lastFrame).inMicroseconds.clamp(0, 50000);
      lastFrame = elapsed;
      final distance = target - needle.value;
      if (distance.abs() < .06) {
        needle.value = target;
        motion.stop();
      } else {
        needle.value += distance * (1 - math.exp(-dt / 42000));
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _close();
    motion.dispose();
    needle.dispose();
    release?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (listening || opening) {
        _close();
        if (mounted) setState(() {});
      }
    }
  }

  @override
  void didUpdateWidget(TunerPage old) {
    super.didUpdateWidget(old);
    if (widget.a4 != old.a4) analyzer?.configure(partials, widget.a4);
    if (!widget.visible && old.visible) {
      motion.stop();
      release?.cancel();
      sounding = null;
    }
    if (widget.visible && !old.visible) _aim(reading?.cents ?? 0);
  }

  void _aim(double cents) {
    target = cents.clamp(-50, 50);
    if (widget.visible &&
        !motion.isActive &&
        (target - needle.value).abs() > .01) {
      lastFrame = Duration.zero;
      motion.start();
    }
  }

  void _observe(Reading? result) {
    if (!mounted || !listening) return;
    final tick = ++observations;
    if (result == null && tick - lastSound < 12) return;
    if (result != null) lastSound = tick;
    _aim(result?.cents ?? 0);
    final changed = reading?.nearest != result?.nearest;
    reading = result;
    if (widget.visible &&
        (changed || (result != null && tick - lastLabels >= 6))) {
      lastLabels = tick;
      setState(() {});
    }
  }

  void _close() {
    micGeneration++;
    poll?.cancel();
    analyzer?.close();
    analyzer = null;
    motion.stop();
    needle.value = target = 0;
    if (listening || opening) mic.closeMic();
    listening = false;
    reading = null;
    lastSound = 0;
    observations = 0;
    lastLabels = -10;
  }

  Future<void> _toggle() async {
    if (opening) return;
    if (listening) {
      setState(_close);
      return;
    }
    final generation = ++micGeneration;
    setState(() => opening = true);
    try {
      await mic.openMic();
      if (!mounted || generation != micGeneration) return;
      listening = true;
      if (widget.inputAnalyzer == null) {
        analyzer = LivePitch(_observe);
        final native = mic is AudioDevice;
        await analyzer!.start(
          session: native ? CaptureFrames.currentSession() : null,
          partials: partials,
          a4: widget.a4,
        );
        if (!mounted || generation != micGeneration) return;
        if (native) return;
      }
      poll = Timer.periodic(const Duration(milliseconds: 10), (_) {
        final buf = mic.pollMic();
        if (buf == null) return;
        if (widget.inputAnalyzer case final meter?) {
          _observe(meter.analyze(buf, partials, a4: widget.a4));
        } else {
          analyzer!.submit(buf, partials, widget.a4);
        }
      });
    } catch (e) {
      if (mounted && generation == micGeneration) {
        _close();
        tell(context, e);
      }
    } finally {
      // Serialize permission requests even if the app paused while awaiting one.
      if (mounted) setState(() => opening = false);
    }
  }

  Future<void> play(int m) async {
    final press = ++keyPress, duration = seconds;
    release?.cancel();
    setState(() {
      key = m;
      sounding = m;
    });
    try {
      await device.playKey(m, duration, a4: widget.a4, piano: true);
    } catch (e) {
      if (mounted && press == keyPress && sounding == m) {
        setState(() => sounding = null);
        tell(context, e);
      }
      return;
    }
    if (!mounted || press != keyPress || sounding != m) return;
    release = Timer(Duration(milliseconds: (duration * 1000).round()), () {
      if (mounted) setState(() => sounding = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = reading, active = r != null;
    final primary = active ? r.nearest : key;
    final tuned = active && r.cents.abs() <= 5;
    final display = active
        ? (tuned
              ? '音准稳定'
              : r.cents > 0
              ? '偏高 · 向低音调整'
              : '偏低 · 向高音调整')
        : listening
        ? '等待稳定的单音'
        : '等待开启监听';
    return PageBody(
      children: [
        pageTitle(
          '实时调音',
          '拉响一根弦，观察指针与中央准音区的距离。',
          action: FilledButton.icon(
            onPressed: opening ? null : _toggle,
            icon: Icon(
              listening ? Icons.mic_off_outlined : Icons.mic_none_rounded,
              size: 19,
            ),
            label: Text(
              opening
                  ? '正在开启…'
                  : listening
                  ? '停止监听'
                  : '开启监听',
            ),
          ),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 17),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF183F3D), Color(0xFF234D46)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow = box.maxWidth < 530;
              final details = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: listening ? signal : const Color(0xFFACC2B6),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        display,
                        style: const TextStyle(
                          color: Color(0xFFDCEDDD),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      SizedBox(
                        width: narrow ? math.min(106, box.maxWidth * .50) : 154,
                        height: narrow ? 58 : 80,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            noteName(primary),
                            style: mono(
                              narrow ? 49 : 67,
                              color: const Color(0xFFFAF6E9),
                              weight: FontWeight.w600,
                            ).copyWith(height: 1.12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          active ? '最近标准音' : '参考琴键',
                          style: const TextStyle(
                            color: Color(0xFFCDDCD3),
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '标准 ${frequency(primary, widget.a4).toStringAsFixed(2)} Hz',
                    style: mono(14, color: const Color(0xFFC4D8C9)),
                  ),
                ],
              );
              final gauge = Semantics(
                label: active ? '音分偏差 ${signed(r.cents)}' : '等待测音',
                child: AspectRatio(
                  aspectRatio: 2.6,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const RepaintBoundary(
                        child: CustomPaint(painter: _Gauge()),
                      ),
                      RepaintBoundary(
                        child: CustomPaint(
                          key: const ValueKey('tuning-needle'),
                          foregroundPainter: _Needle(needle, active),
                        ),
                      ),
                    ],
                  ),
                ),
              );
              final stats = Row(
                children: [
                  _metric('实测基频', active ? r.hz.toStringAsFixed(2) : '—', 'Hz'),
                  const SizedBox(width: 6),
                  _metric('频率差', active ? signed(r.deltaHz, 2) : '—', 'Hz'),
                  const SizedBox(width: 6),
                  _metric('音分差', active ? signed(r.cents) : '—', '¢'),
                ],
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (narrow) ...[
                    details,
                    const SizedBox(height: 6),
                    gauge,
                  ] else
                    Row(
                      children: [
                        Expanded(flex: 4, child: details),
                        Expanded(
                          flex: 6,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 150),
                            child: gauge,
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  const Divider(color: Color(0xFF52716A), height: 1),
                  const SizedBox(height: 12),
                  stats,
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, box) {
            final keyboard = _keyboard(), spectrum = _spectrum();
            if (box.maxWidth < 760) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [keyboard, const SizedBox(height: 14), spectrum],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 13, child: keyboard),
                const SizedBox(width: 14),
                Expanded(flex: 10, child: spectrum),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _metric(String name, String value, String unit) => Expanded(
    child: Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF2B534D),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                name,
                maxLines: 1,
                style: const TextStyle(color: Color(0xFFD2E1D7), fontSize: 12),
              ),
            ),
          ),
          const SizedBox(height: 3),
          Expanded(
            flex: 2,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  text: value,
                  children: [
                    TextSpan(
                      text: ' $unit',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
                style: mono(19, color: const Color(0xFFF6F7E9)),
                maxLines: 1,
              ),
            ),
          ),
        ],
      ),
    ),
  );
  Widget _keyboard() => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading('标准音键盘', icon: Icons.piano_outlined),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 7,
          children: [
            for (final n in [62, 69])
              ActionChip(
                avatar: const Icon(Icons.volume_up_outlined, size: 16),
                label: Text(n == 62 ? '内弦 D4' : '外弦 A4'),
                onPressed: () => play(n),
                backgroundColor: key == n ? pale : card,
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        ScrollingPiano(
          span: widget.octaves,
          selected: key,
          sounding: sounding,
          onNote: play,
        ),
        const SizedBox(height: 13),
        Row(
          children: [
            const Icon(Icons.hourglass_empty_rounded, size: 16, color: muted),
            const SizedBox(width: 6),
            const Text('发音时长', style: TextStyle(color: muted, fontSize: 13)),
            const Spacer(),
            Text('${seconds.toStringAsFixed(1)} 秒', style: mono(13)),
          ],
        ),
        SizedBox(
          height: 32,
          child: Slider(
            value: seconds,
            min: .5,
            max: 5,
            divisions: 9,
            label: '$seconds 秒',
            onChanged: (v) => setState(() => seconds = v),
          ),
        ),
        Text(
          '${noteName(key)}  ·  ${frequency(key, widget.a4).toStringAsFixed(2)} Hz     /     A4 = ${widget.a4} Hz',
          style: mono(12, color: muted),
        ),
      ],
    ),
  );
  Widget _spectrum() {
    final items = reading?.partials ?? [];
    final maxDb = items.fold(-100.0, (a, p) => math.max(a, p.dbfs));
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(
            '泛音分布',
            icon: Icons.graphic_eq_rounded,
            trailing: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: partials,
                isDense: true,
                style: const TextStyle(fontSize: 12, color: muted),
                items: [3, 5, 7, 11, 15]
                    .map(
                      (n) => DropdownMenuItem(value: n, child: Text('$n 次泛音')),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    setState(() => partials = v);
                    analyzer?.configure(v, widget.a4);
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Row(
            children: [
              Expanded(
                child: Text('谐波', style: TextStyle(color: muted, fontSize: 11)),
              ),
              Text(
                '频率 Hz  /  电平 dBFS',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 7),
          for (var i = 0; i < partials + 1; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 39,
                    child: Text(
                      i == 0 ? '基音' : 'H${i + 1}',
                      style: mono(12, color: muted),
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: i >= items.length
                            ? 0
                            : ((items[i].dbfs - maxDb + 54) / 54).clamp(0, 1),
                        minHeight: 6,
                        backgroundColor: const Color(0xFFEDECE5),
                        color: i == 0 ? accent : const Color(0xFF62877B),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 88,
                    height: 20,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        i >= items.length
                            ? '—  /  —'
                            : '${items[i].hz.round()} / ${items[i].dbfs.toStringAsFixed(1)}',
                        textAlign: TextAlign.end,
                        style: mono(11),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 18),
          Text(
            '条长相对最强谐波，电平以数字满幅为 0 dBFS。',
            style: const TextStyle(color: muted, fontSize: 12, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class ScrollingPiano extends StatefulWidget {
  const ScrollingPiano({
    super.key,
    required this.span,
    required this.selected,
    required this.sounding,
    required this.onNote,
  });
  final int span, selected;
  final int? sounding;
  final ValueChanged<int> onNote;
  @override
  State<ScrollingPiano> createState() => _ScrollingPianoState();
}

class _ScrollingPianoState extends State<ScrollingPiano> {
  ScrollController? controller;
  double octaveWidth = 0, position = 3;
  @override
  void dispose() {
    controller?.dispose();
    super.dispose();
  }

  void move(int direction) {
    final c = controller!;
    if (c.hasClients) {
      c.animateTo(
        ((position + direction).round() * octaveWidth).clamp(
          0.0,
          c.position.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth / widget.span;
      if (controller == null) {
        controller = ScrollController(initialScrollOffset: position * width);
      } else if (width != octaveWidth) {
        final target = position.clamp(0, 7 - widget.span) * width;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && controller!.hasClients) {
            controller!.jumpTo(
              target.clamp(0.0, controller!.position.maxScrollExtent),
            );
          }
        });
      }
      octaveWidth = width;
      const whites = [0, 2, 4, 5, 7, 9, 11];
      final first = (position * 7 + .05).floor().clamp(0, 49 - 7 * widget.span);
      int whiteMidi(int i) => 24 + 12 * (i ~/ 7) + whites[i % 7];
      return Column(
        children: [
          Row(
            children: [
              Text(
                '${noteName(whiteMidi(first))} – ${noteName(whiteMidi(first + 7 * widget.span - 1))}',
                style: mono(12, color: muted),
              ),
              const Spacer(),
              IconButton(
                tooltip: '降低一个八度',
                onPressed: position > .01 ? () => move(-1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              IconButton(
                tooltip: '升高一个八度',
                onPressed: position < 7 - widget.span - .01
                    ? () => move(1)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n is ScrollUpdateNotification &&
                  n.metrics.axis == Axis.horizontal) {
                final next = (n.metrics.pixels / width).clamp(
                  0.0,
                  7.0 - widget.span,
                );
                if ((next - position).abs() > .001) {
                  setState(() => position = next);
                }
              }
              return false;
            },
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
              child: SingleChildScrollView(
                key: const Key('scrolling-piano'),
                controller: controller,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var o = 1; o <= 7; o++)
                      SizedBox(
                        width: width,
                        child: _Piano(
                          octave: o,
                          selected: widget.selected,
                          sounding: widget.sounding,
                          onNote: widget.onNote,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _Piano extends StatelessWidget {
  const _Piano({
    required this.octave,
    required this.selected,
    required this.sounding,
    required this.onNote,
  });
  final int octave, selected;
  final int? sounding;
  final ValueChanged<int> onNote;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth / 7, base = 12 * (octave + 1);
      const whites = [0, 2, 4, 5, 7, 9, 11],
          blacks = {1: 1, 2: 3, 4: 6, 5: 8, 6: 10};
      Widget key(int midi, bool black) {
        final pressed = midi == sounding, sel = selected == midi;
        final color = pressed
            ? (black ? accent : const Color(0xFFEFC1AC))
            : black
            ? ink
            : sel
            ? const Color(0xFFE6EFE4)
            : const Color(0xFFFFFEF8);
        return Semantics(
          button: true,
          label: '播放 ${noteName(midi)}',
          child: Material(
            color: color,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(6),
            ),
            child: InkWell(
              onTap: () => onNote(midi),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(6),
              ),
              child: Container(
                alignment: Alignment.bottomCenter,
                padding: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: black ? ink : const Color(0xFFBAC2B7),
                  ),
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(6),
                  ),
                ),
                child: Text(
                  width < 22
                      ? (black ? '' : (midi % 12 == 0 ? noteName(midi) : ''))
                      : black
                      ? '♯'
                      : noteName(midi),
                  style: mono(
                    width < 22
                        ? 9
                        : black
                        ? 11
                        : 13,
                    color: black
                        ? Colors.white
                        : sel
                        ? sea
                        : muted,
                  ),
                ),
              ),
            ),
          ),
        );
      }

      return SizedBox(
        height: 94,
        child: Stack(
          children: [
            Positioned.fill(
              child: Row(
                children: [
                  for (final w in whites) Expanded(child: key(base + w, false)),
                ],
              ),
            ),
            for (final e in blacks.entries)
              Positioned(
                left: e.key * width - width * .30,
                top: 0,
                width: width * .60,
                height: 58,
                child: key(base + e.value, true),
              ),
          ],
        ),
      );
    },
  );
}

class _Gauge extends CustomPainter {
  const _Gauge();
  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width * .45, size.height * .84),
        center = Offset(size.width / 2, size.height * .93);
    const a = math.pi * 1.145, sweep = math.pi * .71;
    double angle(double v) => a + (v + 50) / 100 * sweep;
    Offset at(double t, double dist) =>
        center + Offset(math.cos(t), math.sin(t)) * dist;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final band = Rect.fromCircle(center: center, radius: r);
    paint
      ..strokeWidth = 5
      ..color = const Color(0xFF709085);
    canvas.drawArc(band, a, sweep, false, paint);
    paint.color = signal;
    canvas.drawArc(band, angle(-5), angle(5) - angle(-5), false, paint);
    for (var i = -50; i <= 50; i += 2) {
      final major = i % 10 == 0, theta = angle(i.toDouble());
      paint
        ..strokeWidth = major ? 1.7 : 1
        ..color = i.abs() <= 4 ? signal : const Color(0xFFB1C4B7);
      canvas.drawLine(
        at(theta, r - 5),
        at(theta, r - (major ? 15 : 10)),
        paint,
      );
    }
    for (final n in [-50, -25, 0, 25, 50]) {
      final text = TextPainter(
        text: TextSpan(
          text: n > 0 ? '+$n' : '$n',
          style: mono(10, color: const Color(0xFFD9E5D5)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pos = at(angle(n.toDouble()), r - 24);
      text.paint(canvas, pos - Offset(text.width / 2, text.height / 2));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_Gauge old) => false;
}

class _Needle extends CustomPainter {
  _Needle(this.value, this.active) : super(repaint: value);
  final ValueNotifier<double> value;
  final bool active;
  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width * .45, size.height * .84);
    final center = Offset(size.width / 2, size.height * .93);
    final angle = math.pi * (1.145 + .71 * (value.value + 50) / 100);
    final tip = center + Offset(math.cos(angle), math.sin(angle)) * (r - 4);
    final paint = Paint()..strokeCap = StrokeCap.round;
    paint
      ..strokeWidth = 3
      ..color = active ? const Color(0xFFF2AB80) : const Color(0xFF6E8C80);
    canvas.drawLine(center, tip, paint);
    paint
      ..style = PaintingStyle.fill
      ..color = active ? const Color(0xFFF2AB80) : const Color(0xFF9AB4A5);
    canvas.drawCircle(center, 5, paint);
  }

  @override
  bool shouldRepaint(_Needle old) => old.value != value || old.active != active;
}
