import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../main.dart' show PageBody;
import '../audio/device.dart';
import '../audio/music.dart';
import '../audio/song.dart';
import '../score/cloud.dart';
import '../settings.dart';
import 'style.dart';

class SongPage extends StatefulWidget {
  const SongPage({
    super.key,
    this.a4 = 440,
    this.provider = CloudProvider.gemini,
    this.cloudEnabled = false,
  });
  final double a4;
  final CloudProvider provider;
  final bool cloudEnabled;
  @override
  State<SongPage> createState() => _SongPageState();
}

class _SongPageState extends State<SongPage> {
  final device = AudioDevice.instance;
  ImportedFile? source;
  Song? song;
  List<Measure> bars = [];
  bool busy = false,
      cancelling = false,
      choosing = false,
      precise = Platform.isWindows,
      playing = false;
  String? error, modeNote;
  int progress = 0, index = 0;
  final visible = <int>{0, 1, 2, 3, 4};
  Timer? ticker, playback;
  final cloudNotes = <int, ({CloudProvider provider, ClipReading reading})>{};
  final showCloud = <int>{};
  bool reviewing = false;
  bool reviewWhole = false, stopAfterClip = false, useWhole = false;
  int cloudPercent = 0;
  Song? cloudSong;
  CloudProvider? activeProvider, wholeProvider;
  Future<void> reviewBar() async {
    final original = source, s = song, i = index;
    if (reviewing || original == null || s == null || !widget.cloudEnabled) {
      return;
    }
    final provider = widget.provider;
    final shown = bars[i], seconds = math.min(20.0, shown.end - shown.start);
    final bar = useWhole
        ? Measure(
            shown.label,
            shown.start,
            shown.end,
            shown.beatCount,
            s.notes
                .where((n) => n.end > shown.start && n.start < shown.end)
                .toList(),
          )
        : shown;
    setState(() {
      reviewing = true;
      activeProvider = provider;
    });
    try {
      final access = PracticeSettings.instance.reviewAccess(provider);
      final wav = await device.excerpt(original.path, bar.start, seconds);
      final result = await reviewAudioClip(
        apiKey: access.key,
        permit: access.permit,
        wave: wav,
        bar: bar,
        seconds: seconds,
        provider: provider,
        beats: s.beats,
        downbeats: s.downbeats,
      );
      access.permit.check();
      if (mounted && identical(song, s) && identical(source, original)) {
        setState(() {
          final cut = bar.start + seconds;
          cloudNotes[i] = (
            provider: provider,
            reading: (
              notes: [
                ...result.notes,
                if (cut < bar.end)
                  for (final n in bar.notes)
                    if (n.start >= cut)
                      n
                    else if (n.end > cut)
                      SongNote(
                        n.track,
                        cut,
                        n.end,
                        n.key,
                        n.meanMidi,
                        n.strength,
                        n.trace.where((p) => p.$1 >= cut).toList(),
                      ),
              ],
              downbeats: result.downbeats,
            ),
          );
          showCloud.add(i);
        });
      }
    } catch (e) {
      if (mounted) tell(context, e);
    } finally {
      if (mounted) {
        setState(() {
          reviewing = false;
          activeProvider = null;
        });
      }
    }
  }

  void wholeVersion(bool enabled) {
    final start = bars.isNotEmpty ? bars[index].start : 0.0;
    stop();
    setState(() {
      useWhole = enabled;
      bars = (enabled ? cloudSong! : song!).measures();
      index = math.max(0, bars.indexWhere((b) => b.end > start));
      cloudNotes.clear();
      showCloud.clear();
    });
  }

  Future<void> reviewSong() async {
    final base = song, original = source, provider = widget.provider;
    if (base == null || original == null || reviewing || !widget.cloudEnabled) {
      return;
    }
    setState(() {
      reviewing = true;
      reviewWhole = true;
      activeProvider = provider;
      stopAfterClip = false;
      cloudPercent = 0;
    });
    final notes = <SongNote>[], down = <double>[];
    try {
      final access = PracticeSettings.instance.reviewAccess(provider);
      final edges = base.downbeats;
      for (double from = 0; from < base.duration - .001;) {
        access.permit.check();
        var end = math.min(from + 20, base.duration);
        if (end < base.duration) {
          for (final edge in edges) {
            if (edge > end) break;
            if (edge > from + 12) {
              end = edge;
              break;
            }
          }
        }
        final start = from,
            section = Measure(
              '',
              from,
              end,
              0,
              base.notes.where((n) => n.start < end && n.end > start).toList(),
            );
        final wave = await device.excerpt(original.path, from, end - from);
        if (!mounted || !identical(song, base) || stopAfterClip) return;
        final part = await reviewAudioClip(
          apiKey: access.key,
          permit: access.permit,
          wave: wave,
          bar: section,
          seconds: end - from,
          provider: provider,
          beats: base.beats,
          downbeats: base.downbeats,
        );
        if (!mounted || !identical(song, base) || stopAfterClip) return;
        final open = <int, int>{};
        for (var k = notes.length - 1; k >= 0; k--) {
          if (notes[k].start < from - 20.01) break;
          if ((notes[k].end - from).abs() < .025) {
            open[notes[k].track * 128 + notes[k].key] = k;
          }
        }
        for (final n in part.notes) {
          final k = open.remove(n.track * 128 + n.key);
          if (k != null && n.start - from < .025) {
            final prev = notes[k];
            notes[k] = SongNote(
              n.track,
              prev.start,
              n.end,
              n.key,
              n.meanMidi,
              (prev.strength + n.strength) / 2,
              [...prev.trace, ...n.trace],
            );
          } else {
            notes.add(n);
          }
        }
        for (final t in part.downbeats) {
          if (down.isEmpty || t - down.last > .20) down.add(t);
        }
        from = end;
        setState(() => cloudPercent = (100 * from / base.duration).round());
      }
      access.permit.check();
      cloudSong = Song(
        base.duration,
        base.beats,
        down.length >= 2 ? down : base.downbeats,
        notes,
      );
      wholeProvider = provider;
      wholeVersion(true);
    } catch (e) {
      if (mounted) tell(context, e);
    } finally {
      if (mounted) {
        setState(() {
          reviewing = false;
          activeProvider = null;
          reviewWhole = false;
        });
      }
    }
  }

  @override
  void didUpdateWidget(SongPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!widget.cloudEnabled || oldWidget.provider != widget.provider) &&
        reviewWhole) {
      stopAfterClip = true;
    }
  }

  @override
  void dispose() {
    ticker?.cancel();
    playback?.cancel();
    if (busy) device.cancel();
    super.dispose();
  }

  Future<void> choose(bool demo) async {
    if (choosing || busy || reviewing) return;
    setState(() => choosing = true);
    try {
      final chosen = demo ? await device.demo() : await device.pick(0);
      if (chosen == null || !mounted) return;
      device.stop();
      playback?.cancel();
      final old = source;
      setState(() {
        source = chosen;
        cloudNotes.clear();
        showCloud.clear();
        cloudSong = null;
        useWhole = false;
        song = null;
        bars = [];
        error = null;
        modeNote = null;
        index = 0;
        playing = false;
      });
      if (old != null) await old.release();
      await analyze();
    } catch (e) {
      if (mounted) tell(context, e);
    } finally {
      if (mounted) setState(() => choosing = false);
    }
  }

  Future<void> analyze() async {
    if (source == null || busy || reviewing) return;
    device.stop();
    playback?.cancel();
    setState(() {
      busy = true;
      cancelling = false;
      playing = false;
      error = null;
      modeNote = null;
      progress = 0;
    });
    ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) {
        final next = device.progress();
        if (next != progress) setState(() => progress = next);
      }
    });
    try {
      if (precise) {
        final available = await device.availableAnalysisMiB();
        if (!mounted || cancelling) throw const FormatException('已取消分析');
        if (!useSixStems(requested: precise, availableMiB: available)) {
          setState(() {
            precise = false;
            modeNote =
                '当前可用内存约 ${(available! / 1024).toStringAsFixed(1)} GiB，本次已切换为五声部分析。';
          });
        }
      }
      final result = Song.decode(
        await device.analyze(source!.path, precise: precise),
      );
      if (mounted) {
        setState(() {
          song = result;
          cloudNotes.clear();
          showCloud.clear();
          cloudSong = null;
          useWhole = false;
          bars = result.measures();
          index = 0;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = e is FormatException ? e.message : e.toString());
      }
    } finally {
      ticker?.cancel();
      if (mounted) {
        setState(() {
          busy = false;
          cancelling = false;
        });
      }
    }
  }

  void stop() {
    device.stop();
    playback?.cancel();
    setState(() => playing = false);
  }

  void audition() {
    if (playing) {
      stop();
      return;
    }
    final bar = bars[index];
    try {
      device.play(source!.path, start: bar.start, seconds: bar.end - bar.start);
      setState(() => playing = true);
      playback = Timer.periodic(const Duration(milliseconds: 130), (t) {
        if (!mounted || !device.playing) {
          t.cancel();
          if (mounted) setState(() => playing = false);
        }
      });
    } catch (e) {
      tell(context, e);
    }
  }

  void select(int i) {
    stop();
    setState(() => index = i);
  }

  @override
  Widget build(BuildContext context) {
    final s = useWhole ? cloudSong : song;
    return PageBody(
      children: [
        pageTitle('歌曲分析', '导入一首歌，按小节听辨人声和乐器的音高。'),
        const SizedBox(height: 20),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                source == null ? '导入歌曲' : source!.name,
                icon: Icons.audiotrack_outlined,
              ),
              const SizedBox(height: 9),
              Text(
                !widget.cloudEnabled
                    ? 'MP3、WAV、FLAC · 整曲在本机分析。可在设置中开启云端复核。'
                    : widget.provider == CloudProvider.deepseek
                    ? 'MP3、WAV、FLAC · 整曲在本机分析。点按 DeepSeek 复核会发送频谱图、候选音和拍点，原音频留在设备上。'
                    : 'MP3、WAV、FLAC · 整曲在本机分析。点按 Gemini 复听会发送所选片段的音频和候选音。',
                style: const TextStyle(color: muted, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in [(false, '轻量 · 五声部'), (true, '精细 · 六声部')])
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: precise == entry.$1,
                      onSelected: busy || choosing || reviewing
                          ? null
                          : (_) {
                              if (precise != entry.$1) {
                                setState(() {
                                  precise = entry.$1;
                                  useWhole = false;
                                  cloudSong = null;
                                  cloudNotes.clear();
                                  showCloud.clear();
                                  song = null;
                                  bars = [];
                                  error = null;
                                  modeNote = null;
                                });
                              }
                            },
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                precise
                    ? 'HT-Demucs 分离人声、贝斯、吉他、钢琴、鼓和其他乐器，适合内存较充足的设备。'
                    : 'Spleeter 分离人声、贝斯、钢琴、鼓和其他乐器，适合手机。',
                style: const TextStyle(color: muted, fontSize: 12, height: 1.5),
              ),
              if (modeNote != null) ...[
                const SizedBox(height: 4),
                Text(
                  modeNote!,
                  style: const TextStyle(color: accent, fontSize: 12),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 9,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: busy || choosing ? null : () => choose(false),
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: Text(source == null ? '选择音频' : '更换音频'),
                  ),
                  if (source == null)
                    OutlinedButton.icon(
                      onPressed: choosing ? null : () => choose(true),
                      icon: const Icon(Icons.music_note_rounded, size: 17),
                      label: const Text('分析内置片段'),
                    ),
                  if (source != null && !busy && s == null)
                    OutlinedButton.icon(
                      onPressed: analyze,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('开始分析'),
                    ),
                  if (busy)
                    OutlinedButton(
                      onPressed: cancelling
                          ? null
                          : () {
                              device.cancel();
                              setState(() => cancelling = true);
                            },
                      child: Text(cancelling ? '正在取消…' : '取消分析'),
                    ),
                ],
              ),
              if (busy) ...[
                const SizedBox(height: 17),
                LinearProgressIndicator(
                  value: progress == 0 ? null : progress / 100,
                ),
                const SizedBox(height: 8),
                Text(
                  cancelling
                      ? '等待当前推理窗口结束…'
                      : progress == 0
                      ? '准备本地模型与音频…'
                      : progress < 15
                      ? '正在识别拍点与小节首拍 · $progress%'
                      : '正在分离声部、匹配音符 · $progress%',
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: const TextStyle(color: accent)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (s == null && !busy)
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading('逐小节音高', icon: Icons.stacked_line_chart_rounded),
                const SizedBox(height: 12),
                const Text(
                  '分析完成后，在这里选择小节、切换声部，点按音名即可听对应的标准音。',
                  style: TextStyle(color: muted, height: 1.6),
                ),
              ],
            ),
          ),
        if (s != null && bars.isNotEmpty) _result(s),
      ],
    );
  }

  Widget _result(Song s) {
    final bar = bars[index],
        listed =
            (showCloud.contains(index)
                    ? cloudNotes[index]!.reading.notes
                    : bar.notes)
                .where((n) => visible.contains(n.track))
                .toList();
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('逐小节音高', icon: Icons.stacked_line_chart_rounded),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (widget.cloudEnabled)
                OutlinedButton.icon(
                  onPressed: reviewing ? null : reviewSong,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(
                    reviewWhole
                        ? '${activeProvider!.label} 整曲复核 $cloudPercent%'
                        : widget.provider == CloudProvider.deepseek
                        ? 'DeepSeek 复核整曲频谱'
                        : '发送整曲给 Gemini 复核',
                  ),
                ),
              if (reviewWhole)
                TextButton(
                  onPressed: stopAfterClip
                      ? null
                      : () => setState(() => stopAfterClip = true),
                  child: Text(stopAfterClip ? '等待当前片段结束' : '停止整曲复核'),
                ),
              if (cloudSong != null)
                FilterChip(
                  label: Text('使用 ${wholeProvider!.label} 的小节与音符'),
                  selected: useWhole,
                  onSelected: reviewing ? null : wholeVersion,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '原曲 ${timestamp(s.duration)}  ·  ${s.bpm == null ? '速度待定' : '约 ${s.bpm!.round()} BPM'}  ·  ${s.downbeats.length} 个候选首拍',
            style: const TextStyle(color: muted, fontSize: 13),
          ),
          const Divider(height: 26),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 5,
            children: [
              IconButton(
                tooltip: '上一小节',
                onPressed: index > 0 ? () => select(index - 1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              DropdownButton<int>(
                value: index,
                items: List.generate(
                  bars.length,
                  (i) => DropdownMenuItem(value: i, child: Text(bars[i].label)),
                ),
                onChanged: (v) {
                  if (v != null) select(v);
                },
                menuMaxHeight: 340,
              ),
              IconButton(
                tooltip: '下一小节',
                onPressed: index < bars.length - 1
                    ? () => select(index + 1)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
              OutlinedButton.icon(
                onPressed: audition,
                icon: Icon(
                  playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                ),
                label: Text(playing ? '停止' : '听原曲小节'),
              ),
              if (widget.cloudEnabled)
                OutlinedButton.icon(
                  onPressed: reviewing ? null : reviewBar,
                  icon: const Icon(Icons.cloud_outlined),
                  label: Text(
                    reviewing
                        ? '${activeProvider!.label} 正在复核…'
                        : widget.provider == CloudProvider.deepseek
                        ? (bar.end - bar.start > 20
                              ? 'DeepSeek 复核前 20 秒频谱'
                              : 'DeepSeek 复核本小节频谱')
                        : (bar.end - bar.start > 20
                              ? 'Gemini 复听前 20 秒'
                              : 'Gemini 复听本小节'),
                  ),
                ),
              if (cloudNotes.containsKey(index))
                FilterChip(
                  label: Text('显示 ${cloudNotes[index]!.provider.label} 候选'),
                  selected: showCloud.contains(index),
                  onSelected: (v) => setState(() {
                    if (v) {
                      showCloud.add(index);
                    } else {
                      showCloud.remove(index);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (showCloud.contains(index) &&
              cloudNotes[index]!.reading.downbeats.isNotEmpty)
            Text(
              '复核首拍 · ${cloudNotes[index]!.reading.downbeats.map((t) => '${t.toStringAsFixed(2)} 秒').join('、')}',
              style: const TextStyle(color: muted, fontSize: 13),
            ),
          Text(
            '${bar.start.toStringAsFixed(2)} – ${bar.end.toStringAsFixed(2)} 秒  ·  检出 ${bar.beatCount} 拍',
            style: mono(12, color: muted),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (
                var t = 0;
                t < (precise || useWhole || showCloud.contains(index) ? 5 : 4);
                t++
              )
                FilterChip(
                  label: Text(Song.tracks[t]),
                  selected: visible.contains(t),
                  avatar: Icon(Icons.circle, size: 9, color: trackColors[t]),
                  showCheckmark: false,
                  onSelected: (v) => setState(() {
                    if (v) {
                      visible.add(t);
                    } else {
                      visible.remove(t);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            label: '各声部音高随时间的变化',
            child: SizedBox(
              height: 172,
              width: double.infinity,
              child: CustomPaint(
                painter: _Roll(bar, listed, s.beats, widget.a4),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            listed.isEmpty ? '本段未检出所选声部的稳定音符。' : '候选音符 · 点按对照标准音',
            style: const TextStyle(color: ink, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          if (listed.isNotEmpty) ...[
            for (final n in listed)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  width: 4,
                  height: 30,
                  decoration: BoxDecoration(
                    color: trackColors[n.track],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                title: Text(
                  '${noteName(midiOf(frequency(n.meanMidi), widget.a4).round())}   ${Song.tracks[n.track]}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  '${math.max(n.start, bar.start).toStringAsFixed(2)}–${math.min(n.end, bar.end).toStringAsFixed(2)} 秒  ·  约 ${frequency(n.meanMidi).toStringAsFixed(1)} Hz'
                  '${n.start < bar.start ? '  ·  前节延音' : ''}${n.strength < .45 ? '  ·  待核听' : ''}',
                ),
                trailing: const Icon(
                  Icons.volume_up_outlined,
                  size: 18,
                  color: muted,
                ),
                onTap: () async {
                  stop();
                  try {
                    await device.playKey(
                      midiOf(frequency(n.meanMidi), widget.a4).round(),
                      .8,
                      a4: widget.a4,
                    );
                  } catch (e) {
                    if (mounted) tell(context, e);
                  }
                },
              ),
          ],
          const Divider(),
          const Text(
            '音名按十二平均律匹配。鼓用于分轨，密集和声、弱起和拖拍请结合原曲核听。',
            style: TextStyle(fontSize: 12, color: muted, height: 1.5),
          ),
        ],
      ),
    );
  }
}

class _Roll extends CustomPainter {
  const _Roll(this.bar, this.notes, this.beats, this.a4);
  final double a4;
  final Measure bar;
  final List<SongNote> notes;
  final List<double> beats;
  @override
  void paint(Canvas c, Size size) {
    final brush = Paint();
    c.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
      brush..color = paper,
    );
    const left = 42.0, top = 11.0;
    final height = size.height - 24,
        width = math.max(1.0, size.width - left - 10);
    final shift = midiOf(440, a4) - 69;
    final lo = notes.isEmpty
        ? 60
        : (notes.map((n) => n.key).reduce(math.min) + shift).floor() - 2;
    final hi = notes.isEmpty
        ? 74
        : (notes.map((n) => n.key).reduce(math.max) + shift).ceil() + 2;
    double y(double p) => top + height - (p - lo) * height / (hi - lo);
    double x(double t) =>
        left + (t - bar.start) * width / (bar.end - bar.start);
    for (var k = lo; k <= hi; k++) {
      if (k % 12 != 0 && (hi - lo > 16 || k % 4 != 0)) continue;
      final yy = y(k.toDouble());
      c.drawLine(
        Offset(left, yy),
        Offset(left + width, yy),
        brush
          ..color = line
          ..strokeWidth = 1,
      );
      final text = TextPainter(
        text: TextSpan(
          text: noteName(k),
          style: mono(10, color: muted),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(c, Offset(5, yy - text.height / 2));
    }
    for (final b in beats) {
      if (b >= bar.start && b < bar.end) {
        c.drawLine(
          Offset(x(b), top),
          Offset(x(b), height + top),
          brush
            ..color = line
            ..strokeWidth = .8,
        );
      }
    }
    c.save();
    c.clipRect(Rect.fromLTWH(left, 0, width, size.height));
    for (final n in notes) {
      final pts = n.trace,
          path = Path()
            ..moveTo(
              x(n.start),
              y(shift + (pts.isEmpty ? n.meanMidi : pts.first.$2)),
            );
      for (final p in pts) {
        path.lineTo(x(p.$1), y(p.$2 + shift));
      }
      path.lineTo(
        x(n.end),
        y(shift + (pts.isEmpty ? n.meanMidi : pts.last.$2)),
      );
      c.drawPath(
        path,
        Paint()
          ..color = trackColors[n.track]
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Roll old) => true;
}
