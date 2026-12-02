import 'dart:math' as math;
import 'music.dart';

// The six-stem model peaked at 2384 MiB in a standalone CPU run. Leave room
// for the decoder, pitch model and Flutter, beyond Android's low-memory reserve.
bool useSixStems({required bool requested, int? availableMiB}) =>
    requested && (availableMiB == null || availableMiB >= 3000);

class SongNote {
  SongNote(
    this.track,
    this.start,
    this.end,
    this.key,
    this.meanMidi,
    this.strength,
    this.trace,
  );
  final int track, key;
  final double start, end, meanMidi, strength;
  final List<(double, double)> trace;
  String get name => noteName(key);
}

class Measure {
  const Measure(this.label, this.start, this.end, this.beatCount, this.notes);
  final String label;
  final double start, end;
  final int beatCount;
  final List<SongNote> notes;
}

class Song {
  Song(this.duration, this.beats, this.downbeats, this.notes);
  final double duration;
  final List<double> beats, downbeats;
  final List<SongNote> notes;
  static const tracks = ['人声', '贝斯', '钢琴', '其他乐器', '吉他'];
  double? get bpm {
    final intervals = <double>[];
    for (var i = 1; i < beats.length; i++) {
      final d = beats[i] - beats[i - 1];
      if (d > .15 && d < 2.5) intervals.add(d);
    }
    if (intervals.isEmpty) return null;
    intervals.sort();
    return 60 / intervals[intervals.length ~/ 2];
  }

  factory Song.decode(String text) {
    var length = 0.0;
    final beats = <double>[], bars = <double>[], notes = <SongNote>[];
    for (final line in text.split('\n')) {
      final fields = line.trim().split('\t');
      switch (fields[0]) {
        case 'D':
          length = double.parse(fields[1]);
        case 'B':
          beats.add(double.parse(fields[1]));
        case 'M':
          bars.add(double.parse(fields[1]));
        case 'N':
          final points = fields[7]
              .trim()
              .split(' ')
              .where((s) => s.isNotEmpty)
              .map((s) {
                final pair = s.split(',');
                return (double.parse(pair[0]), double.parse(pair[1]));
              })
              .toList();
          notes.add(
            SongNote(
              int.parse(fields[1]),
              double.parse(fields[2]),
              double.parse(fields[3]),
              int.parse(fields[4]),
              double.parse(fields[5]),
              double.parse(fields[6]),
              points,
            ),
          );
      }
    }
    notes.sort((a, b) => a.start.compareTo(b.start));
    return Song(length, beats, bars, notes);
  }

  /// No downbeat evidence is represented as one unmetered passage. Straddling notes
  /// are included in both measures; their original onset and offset are preserved.
  List<Measure> measures() {
    final edges = downbeats.where((t) => t >= 0 && t < duration - .02).toList()
      ..sort();
    final pickup = edges.isNotEmpty && edges.first > .16;
    if (edges.isEmpty || pickup) {
      edges.insert(0, 0);
    } else {
      edges[0] = 0;
    }
    edges.add(duration);
    final result = <Measure>[];
    var active = <SongNote>[];
    var ni = 0, bi = 0;
    for (var i = 0; i < edges.length - 1; i++) {
      final start = edges[i], end = edges[i + 1];
      if (end <= start) continue;
      active = active.where((n) => n.end > start).toList();
      while (ni < notes.length && notes[ni].start < end) {
        active.add(notes[ni++]);
      }
      var beatCount = 0;
      while (bi < beats.length && beats[bi] < math.min(duration, end - .001)) {
        if (beats[bi++] >= start - .001) beatCount++;
      }
      final label = downbeats.isEmpty
          ? '待定拍段'
          : pickup && i == 0
          ? '首拍前'
          : '第 ${i + (pickup ? 0 : 1)} 小节';
      result.add(Measure(label, start, end, beatCount, List.of(active)));
    }
    return result;
  }
}
