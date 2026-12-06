part of 'music.dart';

enum ScoreVoice { both, upper, lower }

typedef _StaffSlot = ({List<String> notes, bool held, Ornament? ornament});

/// A printed pair of staves keeps its identity even at a rest or a crossing.
/// In `[C3&G4]` the lower staff comes first. '=' continues the preceding note.
class StaffVoices {
  const StaffVoices._(this._low, this._high);
  final _StaffSlot _low, _high;
  ({List<String> notes, bool held, Ornament? ornament}) writtenPart({
    required bool upper,
  }) => upper ? _high : _low;
  Ornament? get displayOrnament => _high.ornament ?? _low.ornament;

  factory StaffVoices.parse(
    String source, {
    int tonic = 62,
    bool legacyDots = false,
  }) {
    final sides = source.split('&');
    if (sides.length != 2) throw const FormatException('双声部需要上下两个谱表');
    _StaffSlot slot(String side) {
      final value = side.trim(), held = value.startsWith('=');
      final body = held ? value.substring(1) : value;
      final match = RegExp(
        r'^(\{[^{}]+\})?([^{}~>]+)(~[^>{}]+)?(>\{[^{}]+\})?$',
      ).firstMatch(body);
      if (match == null) throw const FormatException('声部音符格式无效');
      final head = match[2]!;
      String spell(String value) {
        final name = value.trim();
        if (RegExp(r"^[#b]?[1-7][.,']*$").hasMatch(name)) {
          final note = Score.parse(
            name,
            tonic: tonic,
            legacyDots: legacyDots,
          ).notes.single;
          return StaffSignature.forTonic(tonic).spell(note).single;
        }
        parseStaffPitch(name);
        return name;
      }

      final notes = head == '0'
          ? <String>[]
          : head.split('+').map(spell).toList();
      notes.sort((a, b) => parseStaffPitch(a).compareTo(parseStaffPitch(b)));
      final ornament = head == body
          ? null
          : Score.parse(
              '${match[1] ?? ''}${notes.lastOrNull ?? '0'}${match[3] ?? ''}${match[4] ?? ''}',
              tonic: tonic,
              legacyDots: legacyDots,
            ).notes.single.ornament;
      return (notes: notes, held: held, ornament: ornament);
    }

    return StaffVoices._(slot(sides.first), slot(sides.last));
  }

  List<int> get pitches => spellings.keys.toList()..sort();
  Map<int, String> get spellings => {
    for (final name in [..._low.notes, ..._high.notes])
      parseStaffPitch(name): name,
  };
  String get token {
    String side(_StaffSlot slot) {
      final head = slot.notes.isEmpty ? '0' : slot.notes.join('+');
      return '${slot.held ? '=' : ''}${slot.ornament?.around(head, absolute: true) ?? head}';
    }

    return '[${side(_low)}&${side(_high)}]';
  }

  StaffVoices mapPitches(String Function(String) change) {
    _StaffSlot map(_StaffSlot slot) => (
      held: slot.held,
      notes: slot.notes.map(change).toList(),
      ornament: slot.ornament,
    );
    return StaffVoices._(map(_low), map(_high));
  }

  StaffVoices shiftOctaves(int octaves) => octaves == 0
      ? this
      : mapPitches(
          (name) =>
              '${name.substring(0, name.length - 1)}${int.parse(name[name.length - 1]) + octaves}',
        );

  StaffVoices replaceTop(String pitch) {
    final top = pitches.lastOrNull;
    _StaffSlot replace(_StaffSlot slot) => (
      notes: [...slot.notes.take(math.max(0, slot.notes.length - 1)), pitch],
      held: false,
      ornament: slot.ornament,
    );
    if (top == null ||
        _high.notes.isNotEmpty && parseStaffPitch(_high.notes.last) == top) {
      return StaffVoices._(_low, replace(_high));
    }
    return StaffVoices._(replace(_low), _high);
  }
}

Score _voiceTrack(Score score, ScoreVoice part, {required bool ensemble}) {
  final upper = part == ScoreVoice.upper;
  final notes = <ScoreNote>[], indices = <int>[];
  for (final n in score.notes) {
    final voices = n.voices;
    final slot = upper ? voices?._high : voices?._low;
    final tonic = n.head?.tonic ?? score.tonic;
    final spelled =
        slot?.notes ?? (n.staff ?? StaffSignature.forTonic(tonic)).spell(n);
    var selected = spelled;
    if (ensemble && slot == null && !upper) {
      selected = spelled.take(math.max(0, spelled.length - 1)).toList();
    } else if (spelled.isNotEmpty && (!ensemble || slot == null)) {
      selected = [upper ? spelled.last : spelled.first];
    }
    final pitches = selected.map(parseStaffPitch).toList();
    final decoration =
        selected.isNotEmpty && slot != null && selected.last == slot.notes.last
        ? slot.ornament
        : null;
    final spelling = selected.length > 1
        ? '[${selected.join('+')}]'
        : selected.firstOrNull;
    final previous = notes.lastOrNull;
    if (slot?.held == true &&
        previous != null &&
        previous.notation == spelling) {
      notes[notes.length - 1] = ScoreNote(
        previous.midi,
        previous.beats + n.beats,
        head: previous.head,
        notation: spelling,
        measure: previous.measure,
        lowerPitches: previous.lowerPitches,
        ornament: previous.ornament,
        staff: previous.staff,
        offsetBeats: previous.offsetBeats,
      );
    } else {
      notes.add(
        ScoreNote(
          pitches.lastOrNull,
          n.beats,
          notation: spelling,
          head: n.head,
          lowerPitches: pitches.take(math.max(0, pitches.length - 1)).toList(),
          staff: n.staff,
          measure: n.measure,
          offsetBeats: n.offsetBeats,
          fullBeats: n.fullBeats,
          ornament:
              decoration ?? (pitches.lastOrNull == n.midi ? n.ornament : null),
        ),
      );
    }
    indices.add(notes.length - 1);
  }
  return Score(
    notes,
    tonic: score.tonic,
    arcs: [
      for (final arc in score.arcs)
        if (arc.first >= 0 &&
            arc.last < indices.length &&
            indices[arc.first] < indices[arc.last])
          ScoreArc(indices[arc.first], indices[arc.last], arc.kind),
    ],
  );
}

// A short consonant followed by a sustained, pitched vowel for do re mi fa sol la si.
// Build one harmonic wavetable per pitch and syllable, reused for the whole phrase.
class _SungSyllable {
  _SungSyllable(double hz, this.degree, int sampleRate) {
    final (f1, f2) = const [
      (500, 900),
      (470, 1900),
      (300, 2250),
      (750, 1250),
      (500, 900),
      (750, 1250),
      (300, 2250),
    ][degree - 1];
    final harmonics = math.min(28, (sampleRate / (2 * hz)).floor());
    double peak = .001;
    for (var k = 1; k <= harmonics; k++) {
      final frequency = hz * k;
      double band(int center, double width) =>
          math.exp(-math.pow((frequency - center) / width, 2));
      final weight =
          (k == 1 ? .8 : .14 / k) + band(f1, 150) + .6 * band(f2, 250);
      for (var i = 0; i < wave.length; i++) {
        wave[i] += weight * math.sin(2 * math.pi * k * i / wave.length);
      }
    }
    for (final sample in wave) {
      peak = math.max(peak, sample.abs());
    }
    for (var i = 0; i < wave.length; i++) {
      wave[i] /= peak;
    }
  }
  final int degree;
  final wave = Float64List(256);
  double sample(double phase, double age) {
    final index = phase * (256 / (2 * math.pi)), floor = index.floor();
    final vowel =
        wave[floor & 255] +
        (wave[(floor + 1) & 255] - wave[floor & 255]) * (index - floor);
    if (age >= .045) return vowel;
    final onset = age / .045;
    final consonant = switch (degree) {
      4 || 5 || 7 => .24 * math.sin(age * 18317 + 1.9 * math.sin(age * 12637)),
      3 => .68 * math.sin(phase),
      2 => .38 * vowel * math.cos(age * 175),
      6 => .45 * math.sin(phase),
      _ => .16 * math.sin(age * 13811) * math.exp(-age * 180),
    };
    return onset * vowel + (1 - onset) * consonant;
  }
}
