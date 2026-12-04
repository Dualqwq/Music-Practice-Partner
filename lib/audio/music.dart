import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

part 'ornament.dart';
part 'staff_notation.dart';
part 'score_voices.dart';

const noteNames = [
  'C',
  'C♯',
  'D',
  'D♯',
  'E',
  'F',
  'F♯',
  'G',
  'G♯',
  'A',
  'A♯',
  'B',
];
double frequency(num midi, [double a4 = 440]) =>
    a4 * math.pow(2, (midi - 69) / 12);
double midiOf(double hz, [double a4 = 440]) =>
    69 + 12 * math.log(hz / a4) / math.ln2;
String noteName(int midi) => '${noteNames[midi % 12]}${midi ~/ 12 - 1}';
String signed(double value, [int digits = 1]) =>
    '${value.abs() < .5 * math.pow(10, -digits)
        ? ''
        : value < 0
        ? '−'
        : '+'}${value.abs().toStringAsFixed(digits)}';
String timestamp(double seconds) {
  final n = seconds.floor();
  return '${n ~/ 60}:${(n % 60).toString().padLeft(2, '0')}';
}

class ScoreNote {
  const ScoreNote(
    this.midi,
    this.beats, {
    this.notation,
    this.measure = 1,
    this.head,
    this.ornament,
    this.offsetBeats = 0,
    this.fullBeats,
    this.lowerPitches = const [],
    this.voices,
    this.staff,
    this.printedAccidental,
  });
  final int? midi;
  final List<int> lowerPitches;
  final StaffVoices? voices;
  final StaffSignature? staff;
  final int? printedAccidental;
  List<int> get pitches => midi == null ? const [] : [...lowerPitches, midi!];
  final Ornament? ornament;
  final double offsetBeats;
  final double? fullBeats;
  // Keep the printed notehead when a dash extends its sounding duration.
  final ({int tonic, double beats, bool natural})? head;
  final double beats;
  final String? notation;
  final int measure;
  String get label => notation ?? (midi == null ? '0' : noteName(midi!));
}

/// Both bounds index the playable events (including rests). The end is exclusive.
typedef NoteRange = ({int start, int end});

/// A printed symbol and its exact source range. A dash can fall in the next
/// measure while still extending the same sounding event.
class ScoreMark {
  const ScoreMark(
    this.event,
    this.measure,
    this.midi,
    this.beats,
    this.spelling,
    this.start,
    this.end,
    this.lineBreak,
  );
  final int event, measure, start, end;
  final int? midi;
  final double beats;
  final String spelling;
  final bool lineBreak;
  bool get isHold => spelling.startsWith('-');
}

const _scoreChars = {
  '｜': '|',
  '♯': '#',
  '♭': 'b',
  '＿': '_',
  '′': "'",
  '’': "'",
  '，': ',',
  '：': ':',
  '－': '-',
  '—': '-',
};

/// Keep source offsets through pasted Unicode signs, escaped underlines, and
/// spaced suffixes. Selection in the editor uses UTF-16, just like String.
({String text, List<int> starts, List<int> ends}) _scoreText(
  String source,
  bool track,
) {
  final chars = <String>[], starts = <int>[], ends = <int>[];
  for (var i = 0; i < source.length; i++) {
    final start = i;
    var c = source[i];
    if (c == '\uFEFF' || c == '♮') continue;
    if (c == '\\' && i + 1 < source.length && source[i + 1] == '_') {
      c = source[++i];
    }
    chars.add(_scoreChars[c] ?? c);
    if (track) {
      starts.add(start);
      ends.add(i + 1);
    }
  }
  final normalized = chars.join();
  final gaps = RegExp(r"""(?<=[0-9_.,'])[ \t]+(?=[_.])""");
  if (!track) {
    return (text: normalized.replaceAll(gaps, ''), starts: starts, ends: ends);
  }
  final text = StringBuffer(), keptStarts = <int>[], keptEnds = <int>[];
  var copied = 0;
  void append(int to) {
    text.write(normalized.substring(copied, to));
    keptStarts.addAll(starts.getRange(copied, to));
    keptEnds.addAll(ends.getRange(copied, to));
  }

  for (final gap in gaps.allMatches(normalized)) {
    append(gap.start);
    copied = gap.end;
  }
  append(normalized.length);
  return (text: text.toString(), starts: keptStarts, ends: keptEnds);
}

enum ArcKind { slur, tie }

class ScoreArc {
  const ScoreArc(this.first, this.last, this.kind);
  final int first, last;
  final ArcKind kind;
}

class RestRun {
  const RestRun(this.first, this.count);
  final int first, count; // Event index of the first printed whole-bar rest.
}

class ScoreMeasure {
  const ScoreMeasure(this.first, this.end, this.fromBeat, this.toBeat);
  final int first, end; // Includes a note held over from the previous measure.
  final double fromBeat, toBeat;
}

class Score {
  const Score(
    this.notes, {
    this.tonic = 62,
    this.marks = const [],
    this.measures = const [],
    this.arcs = const [],
  });
  final List<ScoreMeasure> measures;
  final List<ScoreArc> arcs;
  final List<ScoreNote> notes;
  final int tonic;
  final List<ScoreMark> marks;
  bool get hasMultipleVoices =>
      notes.any((n) => n.voices != null || n.lowerPitches.isNotEmpty);
  double get beats => notes.fold(0.0, (a, n) => a + n.beats);
  NoteRange get fullRange => (start: 0, end: notes.length);
  NoteRange eventsForBars(NoteRange bars) =>
      (start: measures[bars.start].first, end: measures[bars.end - 1].end);
  NoteRange barsForEvents(NoteRange events) => (
    start: measures.indexWhere((b) => b.end > events.start),
    end: measures.lastIndexWhere((b) => b.first < events.end) + 1,
  );
  Score excerpt(NoteRange range, {NoteRange? bars}) {
    if (range == fullRange && bars == null) return this;
    final selected = notes.sublist(range.start, range.end);
    if (bars != null) {
      final onset = notes.take(range.start).fold(0.0, (v, n) => v + n.beats);
      var clock = onset;
      for (var i = 0; i < selected.length; i++) {
        final n = selected[i], end = clock + n.beats;
        selected[i] = ScoreNote(
          n.midi,
          math.min(end, measures[bars.end - 1].toBeat) -
              math.max(clock, measures[bars.start].fromBeat),
          notation: n.notation,
          head: n.head,
          ornament: n.ornament,
          lowerPitches: n.lowerPitches,
          voices: n.voices,
          staff: n.staff,
          printedAccidental: n.printedAccidental,
          offsetBeats:
              n.offsetBeats +
              math.max(0.0, measures[bars.start].fromBeat - clock),
          fullBeats: n.fullBeats ?? n.beats,
          measure: n.measure,
        );
        clock = end;
      }
    }
    return Score(
      selected,
      tonic: tonic,
      arcs: [
        for (final a in arcs)
          if (a.first < range.end - 1 && a.last > range.start)
            ScoreArc(
              math.max(0, a.first - range.start),
              math.min(selected.length - 1, a.last - range.start),
              a.kind,
            ),
      ],
    );
  }

  /// Jianpu uses a movable tonic, letter pitches use scientific pitch notation.
  static Score parse(
    String source, {
    int tonic = 62,
    bool legacyDots = false,
    bool keepMarks = false,
    bool allowUnknown = false,
    StaffSignature? staff,
    Map<int, StaffSignature> staffChanges = const {},
    Map<int, int> printedAccidentals = const {},
  }) {
    final mapped = _scoreText(source, keepMarks), text = mapped.text;
    if (text.trim().isEmpty) throw const FormatException('请先输入一段乐谱');
    final key = RegExp(
      r'^\s*1\s*=\s*([A-Ga-g])([#b]?)([1-7]?)(?=\s|\||$)',
    ).firstMatch(text);
    if (key != null) {
      tonic = _letterMidi(
        key[1]!,
        key[2]!,
        key[3]!.isEmpty ? 4 : int.parse(key[3]!),
      );
      staff ??=
          StaffSignature.forKeyName('${key[1]}${key[2]}') ??
          StaffSignature.forTonic(tonic);
    }
    final notes = <ScoreNote>[];
    final marks = <ScoreMark>[];
    final measures = <ScoreMeasure>[];
    var beat = 0.0;
    final token = RegExp(
      r"([#b]?)([0-7])|([A-Ga-g])(##|bb|[#b]?)([0-8])|([Rr?-])|(\[([^\[\]\r\n|]+)\])",
    );
    final duration = RegExp(r'^:(\d+(?:\.\d+)?)(?:/(\d+))?');
    var i = key?.end ?? 0, measure = 1;
    var newMeasure = false;
    var currentStaff = staff, currentTonic = tonic;
    final tonicOctave =
        (staff ?? StaffSignature.forTonic(tonic))._tonicDegree(tonic) ~/ 7;
    while (i < text.length) {
      if (RegExp(r'[\s|]').hasMatch(text[i])) {
        if (text[i] == '|' && notes.isNotEmpty) newMeasure = true;
        i++;
        continue;
      }
      if (newMeasure) {
        measure++;
        newMeasure = false;
      }
      final noteStart = i;
      final change = text[i] == '-' ? null : staffChanges[notes.length];
      if (change != null) {
        currentStaff = change;
        currentTonic = change.tonicAtOctave(tonicOctave);
      }
      final before = text[i] == '{'
          ? _readGraceGroup(text, i, currentTonic, legacyDots)
          : null;
      if (before != null) {
        i = before.end;
        while (i < text.length && (text[i] == ' ' || text[i] == '\t')) {
          i++;
        }
      }
      final headStart = i;
      final match = token.matchAsPrefix(text, i);
      if (match == null || (match[6] == '?' && !allowUnknown)) {
        final fragment = text
            .substring(i, math.min(text.length, i + 8))
            .split(RegExp(r'\s'))
            .first;
        throw FormatException('第 ${notes.length + 1} 个音符附近无法识别“$fragment”');
      }
      i = match.end;
      int? midi;
      List<int> chord = const [];
      StaffVoices? voices;
      if (match[2] != null && match[2] != '0') {
        midi =
            currentTonic +
            _majorScale[int.parse(match[2]!) - 1] +
            _accidental(match[1]!);
      } else if (match[3] != null) {
        midi = _letterMidi(match[3]!, match[4]!, int.parse(match[5]!));
      } else if (match[8] != null) {
        final group = match[8]!;
        if (group.contains('&')) {
          voices = StaffVoices.parse(
            group,
            tonic: currentTonic,
            legacyDots: legacyDots,
          );
          chord = voices.pitches;
        } else {
          chord = group.split('+').map(parseStaffPitch).toList()..sort();
          if (chord.length < 2 || chord.toSet().length != chord.length) {
            throw const FormatException('和音请写两个或更多不同音高，例如 [F#4+A4]');
          }
        }
        midi = chord.lastOrNull;
      }
      double length = 1;
      while (i < text.length) {
        final s = text[i];
        if (s == '_' || s == '/') {
          length /= 2;
        } else if (s == "'" || s == ',' || (s == '.' && !legacyDots)) {
          if (midi != null) {
            midi += s == ',' ? -12 : 12;
          } else if (match[6] != '?') {
            throw const FormatException('八度记号需紧跟有音高的音符');
          }
        } else if (s == '·' || (s == '.' && legacyDots)) {
          length *= 1.5;
        } else {
          break;
        }
        i++;
      }
      if (i < text.length && text[i] == ':') {
        final d = duration.firstMatch(text.substring(i));
        if (d == null) throw const FormatException('冒号后请填写拍长，例如 5:0.5');
        length = double.parse(d[1]!) / (d[2] == null ? 1 : double.parse(d[2]!));
        i += d.end;
      }
      if (!length.isFinite ||
          length <= 0 ||
          length > 128 ||
          (midi != null &&
              (midi < 21 ||
                  midi > 108 ||
                  (chord.isNotEmpty &&
                      chord.first + midi - chord.last < 21)))) {
        throw FormatException('第 ${notes.length + 1} 个音符的音高或拍长超出范围');
      }
      final headEnd = i;
      OrnamentKind? kind;
      if (i < text.length && text[i] == '~') {
        final name = RegExp(
          r'~([a-zA-Z\u4e00-\u9fff]+)',
        ).matchAsPrefix(text, i);
        kind = OrnamentKind.fromCode(name?.group(1));
        if (kind == null) {
          throw FormatException('第 ${notes.length + 1} 个音符的装饰音记号无效');
        }
        i = name!.end;
      }
      final after = text.startsWith('>{', i)
          ? _readGraceGroup(text, i + 1, currentTonic, legacyDots)
          : null;
      if (after != null) i = after.end;
      final ornament = before == null && after == null && kind == null
          ? null
          : Ornament(
              before: before?.pitches ?? const [],
              after: after?.pitches ?? const [],
              kind: kind,
            );
      if (ornament != null && midi == null) {
        throw const FormatException('装饰音需要附在有音高的主音上');
      }
      if (match[6] == '-') {
        if (notes.isEmpty) throw const FormatException('延音线前需要一个音符');
        final prev = notes.removeLast();
        notes.add(
          ScoreNote(
            prev.midi,
            prev.beats + length,
            notation: prev.notation,
            head: prev.head,
            ornament: prev.ornament,
            lowerPitches: prev.lowerPitches,
            voices: prev.voices,
            staff: prev.staff,
            printedAccidental: prev.printedAccidental,
            measure: prev.measure,
          ),
        );
      } else {
        notes.add(
          ScoreNote(
            midi,
            length,
            notation: text.substring(headStart, headEnd),
            ornament: ornament,
            voices: voices?.shiftOctaves(
              chord.isEmpty ? 0 : (midi! - chord.last) ~/ 12,
            ),
            lowerPitches: [
              for (final v in chord.take(math.max(0, chord.length - 1)))
                v + midi! - chord.last,
            ],
            staff: currentStaff,
            printedAccidental: printedAccidentals[notes.length],
            head: (
              tonic: currentTonic,
              beats: length,
              natural:
                  printedAccidentals[notes.length] == 0 ||
                  keepMarks &&
                      mapped.starts[headStart] > 0 &&
                      source[mapped.starts[headStart] - 1] == '♮',
            ),
            measure: measure,
          ),
        );
      }
      final event = notes.length - 1;
      final prior = measures.length == measure ? measures.removeLast() : null;
      measures.add(
        ScoreMeasure(
          prior?.first ?? event,
          event + 1,
          prior?.fromBeat ?? beat,
          beat + length,
        ),
      );
      beat += length;
      if (keepMarks) {
        var start = mapped.starts[noteStart];
        if (start > 0 && source[start - 1] == '♮') start--;
        final lineBreak =
            marks.isNotEmpty &&
            source.substring(marks.last.end, start).contains(RegExp(r'[\r\n]'));
        marks.add(
          ScoreMark(
            notes.length - 1,
            measure,
            midi,
            length,
            text.substring(headStart, headEnd),
            start,
            mapped.ends[i - 1],
            lineBreak,
          ),
        );
      }
    }
    if (notes.isEmpty) throw const FormatException('乐谱中还没有音符');
    return Score(notes, tonic: tonic, marks: marks, measures: measures);
  }

  static int _accidental(String s) => switch (s) {
    '##' => 2,
    '#' || '♯' => 1,
    'bb' => -2,
    'b' || '♭' => -1,
    _ => 0,
  };
  static int _letterMidi(String letter, String accidental, int octave) {
    const steps = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11};
    return 12 * (octave + 1) +
        steps[letter.toUpperCase()]! +
        _accidental(accidental);
  }
}

enum Timbre { sine, bowed, solfege }

Future<Uint8List> renderInBackground(
  Score score,
  double bpm,
  Timbre timbre, {
  double a4 = 440,
  ScoreVoice voice = ScoreVoice.both,
}) => Isolate.run(() => renderWave(score, bpm, timbre, a4: a4, voice: voice));

/// PCM16, mono. Envelopes only change amplitude; all partials are integer multiples of f0.
Uint8List renderWave(
  Score score,
  double bpm,
  Timbre timbre, {
  int sampleRate = 24000,
  double a4 = 440,
  ScoreVoice voice = ScoreVoice.both,
}) {
  if (voice != ScoreVoice.both || score.notes.any((n) => n.voices != null)) {
    Uint8List track(ScoreVoice part) => _renderNotes(
      _voiceTrack(score, part, ensemble: voice == ScoreVoice.both),
      bpm,
      timbre,
      sampleRate,
      a4,
    );
    if (voice != ScoreVoice.both) return track(voice);
    final upper = track(ScoreVoice.upper), lower = track(ScoreVoice.lower);
    final a = ByteData.sublistView(upper), b = ByteData.sublistView(lower);
    for (var i = 44; i < upper.length; i += 2) {
      final mix =
          (a.getInt16(i, Endian.little) + b.getInt16(i, Endian.little)) ~/ 2;
      a.setInt16(i, mix, Endian.little);
    }
    return upper;
  }
  return _renderNotes(score, bpm, timbre, sampleRate, a4);
}

Uint8List _renderNotes(
  Score score,
  double bpm,
  Timbre timbre,
  int sampleRate,
  double a4,
) {
  final seconds = score.beats * 60 / bpm;
  if (!seconds.isFinite || bpm <= 0 || seconds > 600) {
    throw const FormatException('每次可生成最多 10 分钟的练习音频');
  }
  final frames = (sampleRate * seconds).round();
  final bytes = pcm16Wave(frames, sampleRate);
  final data = ByteData.sublistView(bytes);
  final syllables = <(int, int), _SungSyllable>{};
  var start = 0;
  var beat = 0.0;
  final legato = List.filled(score.notes.length, false);
  for (final arc in score.arcs) {
    for (
      var i = math.max(1, arc.first + 1);
      i <= math.min(arc.last, score.notes.length - 1);
      i++
    ) {
      final prev = score.notes[i - 1].midi, next = score.notes[i].midi;
      if (prev != null &&
          next != null &&
          (arc.kind == ArcKind.slur || prev == next)) {
        legato[i] = true;
      }
    }
  }
  var phase = 0.0;
  for (var index = 0; index < score.notes.length; index++) {
    final note = score.notes[index],
        joinIn = legato[index],
        joinOut = index + 1 < legato.length && legato[index + 1];
    if (!joinIn) phase = 0;
    beat += note.beats;
    final end = math.min(frames, (beat * 60 * sampleRate / bpm).round());
    if (note.midi != null) {
      final bowed = timbre == Timbre.bowed;
      final attack = sampleRate * (bowed ? .026 : .008);
      final release = sampleRate * (bowed ? .055 : .018);
      final fullSeconds = (note.fullBeats ?? note.beats) * 60 / bpm;
      final origin = (beat - note.beats - note.offsetBeats) * 60 / bpm;
      _SungSyllable? singer(int midi) {
        if (timbre != Timbre.solfege) return null;
        final tonic = note.head?.tonic ?? score.tonic;
        final sig = note.staff ?? StaffSignature.forTonic(tonic);
        final written = sig.writtenPitches(note);
        final index = note.pitches.indexOf(midi);
        final degree = sig
            .numbered(index < 0 ? sig.written(midi) : written[index], tonic)
            .digit;
        return syllables.putIfAbsent((
          midi,
          degree,
        ), () => _SungSyllable(frequency(midi, a4), degree, sampleRate));
      }

      final lowerSingers = [for (final p in note.lowerPitches) singer(p)];
      final segments =
          note.ornament?.performance(
            note.midi!,
            note.head?.tonic ?? score.tonic,
            fullSeconds,
          ) ??
          [(midi: note.midi!, end: fullSeconds)];
      var cursor = start;
      for (final segment in segments) {
        final until = segment.end >= fullSeconds
            ? end
            : ((origin + segment.end) * sampleRate).round().clamp(start, end);
        if (until <= cursor) continue;
        final hz = frequency(segment.midi, a4);
        final step = 2 * math.pi * hz / sampleRate;
        final syllable = singer(segment.midi);
        final lowerSteps = [
          for (final pitch in note.lowerPitches)
            2 * math.pi * frequency(pitch, a4) / sampleRate,
        ];
        for (var i = cursor; i < until; i++) {
          final p = phase + (i - cursor) * step;
          final envelope = math.min(
            1.0,
            math.min(
              joinIn ? 1.0 : (i - start) / attack,
              joinOut ? 1.0 : (end - i - 1) / release,
            ),
          );
          final age = (i - start) / sampleRate + note.offsetBeats * 60 / bpm;
          var wave = syllable?.sample(p, age) ?? math.sin(p);
          if (bowed) {
            if (hz * 2 < sampleRate / 2) wave += .46 * math.sin(p * 2);
            if (hz * 3 < sampleRate / 2) wave += .31 * math.sin(p * 3);
            if (hz * 4 < sampleRate / 2) wave += .15 * math.sin(p * 4);
            if (hz * 5 < sampleRate / 2) wave += .09 * math.sin(p * 5);
            wave *= .57;
          }
          if (lowerSteps.isNotEmpty) {
            for (var k = 0; k < lowerSteps.length; k++) {
              final lower = lowerSteps[k];
              final q =
                  lower *
                  (i - start + note.offsetBeats * 60 * sampleRate / bpm);
              var voice = lowerSingers[k]?.sample(q, age) ?? math.sin(q);
              if (bowed) {
                for (var h = 2; h <= 5; h++) {
                  if (lower * h < math.pi) {
                    voice +=
                        const [0.0, 0.0, .46, .31, .15, .09][h] *
                        math.sin(h * q);
                  }
                }
                voice *= .57;
              }
              wave += voice;
            }
            wave /= lowerSteps.length + 1;
          }
          data.setInt16(
            44 + i * 2,
            (wave * envelope * 16500).round(),
            Endian.little,
          );
        }
        phase = (phase + (until - cursor) * step) % (2 * math.pi);
        cursor = until;
        if (cursor == end) break;
      }
    }
    start = end;
  }
  return bytes;
}

/// A mono PCM16 WAV with zeroed frames following its 44-byte header.
Uint8List pcm16Wave(int frames, int sampleRate) {
  final bytes = Uint8List(44 + frames * 2);
  final data = ByteData.sublistView(bytes);
  void id(int offset, String value) =>
      bytes.setRange(offset, offset + 4, value.codeUnits);
  void u32(int offset, int value) =>
      data.setUint32(offset, value, Endian.little);
  void u16(int offset, int value) =>
      data.setUint16(offset, value, Endian.little);
  id(0, 'RIFF');
  u32(4, 36 + frames * 2);
  id(8, 'WAVE');
  id(12, 'fmt ');
  u32(16, 16);
  u16(20, 1);
  u16(22, 1);
  u32(24, sampleRate);
  u32(28, 2 * sampleRate);
  u16(32, 2);
  u16(34, 16);
  id(36, 'data');
  u32(40, frames * 2);
  return bytes;
}
