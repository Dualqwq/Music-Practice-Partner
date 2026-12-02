import 'dart:async';
import 'package:flutter/material.dart';
import '../audio/device.dart';
import '../main.dart' show PageBody;
import 'style.dart';

class Meter {
  const Meter(this.label, this.count, this.secondary, [this.subdivisions = 1]);
  final String label;
  final int count, secondary, subdivisions;
  static const choices = [
    Meter('2/4', 2, 0),
    Meter('3/4', 3, 0),
    Meter('4/4', 4, 4),
    Meter('3/8', 3, 0),
    Meter('6/8', 6, 8, 3),
    Meter('9/8', 9, 72, 3),
    Meter('12/8', 12, 584, 3),
    Meter('2/2', 2, 0),
    Meter('5/4', 5, 8),
    Meter('7/8', 7, 20),
  ];
  String accent(int i) => i == 0
      ? '强'
      : (secondary & (1 << i)) != 0
      ? '次强'
      : '弱';
  String get unit => subdivisions == 3
      ? '附点四分音符'
      : label.endsWith('/8')
      ? '八分音符'
      : label.endsWith('/2')
      ? '二分音符'
      : '四分音符';
}

class MetronomePage extends StatefulWidget {
  const MetronomePage({super.key});
  @override
  State<MetronomePage> createState() => _MetronomePageState();
}

class _MetronomePageState extends State<MetronomePage> {
  Meter meter = Meter.choices[2];
  int tempo = 80, beat = -1;
  bool running = false;
  final input = TextEditingController(text: '80');
  Timer? poll;
  void stop() {
    poll?.cancel();
    if (running) AudioDevice.instance.stopClick();
    running = false;
    beat = -1;
  }

  void sound() {
    try {
      AudioDevice.instance.startClick(
        tempo,
        meter.count,
        meter.subdivisions,
        meter.secondary,
      );
      running = true;
      beat = 0;
      poll?.cancel();
      poll = Timer.periodic(const Duration(milliseconds: 35), (_) {
        final n = AudioDevice.instance.clickBeat();
        if (mounted && n != beat) setState(() => beat = n);
      });
    } catch (e) {
      stop();
      tell(context, e);
    }
  }

  void change(int n, {Meter? signature}) {
    setState(() {
      tempo = n.clamp(20, 300);
      input.text = '$tempo';
      if (signature != null) meter = signature;
      if (running) sound();
    });
  }

  bool commit() {
    final n = int.tryParse(input.text.trim());
    if (n == null || n < 20 || n > 300) {
      tell(context, '速度请输入 20–300 的整数');
      return false;
    }
    if (n != tempo) change(n);
    return true;
  }

  @override
  void dispose() {
    stop();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageBody(
    children: [
      pageTitle('节拍器', '跟随重音起弓。切换练习页时，节拍会继续。'),
      const SizedBox(height: 20),
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            heading('速度', icon: Icons.speed_rounded),
            const SizedBox(height: 12),
            Row(
              children: [
                IconButton(
                  tooltip: '慢一拍',
                  onPressed: tempo > 20 ? () => change(tempo - 1) : null,
                  icon: const Icon(Icons.remove),
                ),
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: input,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    style: mono(24),
                    decoration: const InputDecoration(suffixText: 'BPM'),
                    onSubmitted: (_) => commit(),
                  ),
                ),
                IconButton(
                  tooltip: '快一拍',
                  onPressed: tempo < 300 ? () => change(tempo + 1) : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            Slider(
              min: 20,
              max: 300,
              divisions: 280,
              value: tempo.toDouble(),
              onChanged: (v) => change(v.round()),
            ),
            const Divider(height: 25),
            heading('拍号', icon: Icons.music_note_outlined),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final m in Meter.choices)
                  ChoiceChip(
                    label: Text(m.label),
                    selected: m == meter,
                    onSelected: (_) => change(tempo, signature: m),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '每分钟 $tempo 个${meter.unit}。',
              style: const TextStyle(color: muted),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (var i = 0; i < meter.count; i++)
                  Semantics(
                    label: '第 ${i + 1} 拍，${meter.accent(i)}',
                    child: Container(
                      width: 45,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: i == beat
                            ? sea
                            : meter.accent(i) == '弱'
                            ? paper
                            : pale,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        children: [
                          Text(
                            '${i + 1}',
                            style: mono(
                              18,
                              color: i == beat ? Colors.white : ink,
                            ),
                          ),
                          Text(
                            meter.accent(i),
                            style: TextStyle(
                              fontSize: 11,
                              color: i == beat ? Colors.white : muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () {
                if (running) {
                  setState(stop);
                } else if (commit()) {
                  setState(sound);
                }
              },
              icon: Icon(
                running ? Icons.stop_rounded : Icons.play_arrow_rounded,
              ),
              label: Text(running ? '停止节拍器' : '开始节拍'),
            ),
          ],
        ),
      ),
    ],
  );
}
