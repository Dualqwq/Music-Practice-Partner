part of 'music.dart';

enum StaffClef { treble, bass }

enum ScoreDisplay { numbered, staff }

String staffBeatText(double beats) {
  for (var d = 1; d <= 192; d++) {
    final n = (beats * d).round();
    if ((beats * d - n).abs() < 1e-8) return d == 1 ? '$n' : '$n/$d';
  }
  return beats.toString();
}

const _naturalSemitones = [0, 2, 4, 5, 7, 9, 11];
const _letters = 'CDEFGAB';
final _pitchLetters = RegExp(r'([A-Ga-g])(##|bb|[#b♯♭♮]?)([0-8])');
final _numberedHead = RegExp(r'^([#b]?)([1-7])');
typedef WrittenPitch = ({int degree, int accidental});

int parseStaffPitch(String spelling) {
  final word = spelling.trim();
  final m = _pitchLetters.matchAsPrefix(word);
  if (m == null || m.end != word.length) {
    throw FormatException('五线谱音名无效「$spelling」');
  }
  final pitch = Score._letterMidi(m[1]!, m[2]!, int.parse(m[3]!));
  if (pitch < 21 || pitch > 108) throw const FormatException('五线谱音高超出范围');
  return pitch;
}

class StaffSignature {
  const StaffSignature({
    this.clef = StaffClef.treble,
    this.fifths = 0,
    this.numerator = 4,
    this.denominator = 4,
  });
  final StaffClef clef;
  final int fifths, numerator, denominator;
  StaffSignature change({int? fifths, int? numerator, int? denominator}) =>
      StaffSignature(
        clef: clef,
        fifths: fifths ?? this.fifths,
        numerator: numerator ?? this.numerator,
        denominator: denominator ?? this.denominator,
      );
  @override
  bool operator ==(Object other) =>
      other is StaffSignature &&
      other.clef == clef &&
      other.fifths == fifths &&
      other.numerator == numerator &&
      other.denominator == denominator;
  @override
  int get hashCode => Object.hash(clef, fifths, numerator, denominator);
  int get tonicClass => (7 * fifths) % 12;
  static const _keys = [
    'Cb',
    'Gb',
    'Db',
    'Ab',
    'Eb',
    'Bb',
    'F',
    'C',
    'G',
    'D',
    'A',
    'E',
    'B',
    'F#',
    'C#',
  ];
  String get tonicName => _keys[fifths + 7];
  int get bottomDegree =>
      clef == StaffClef.treble ? 30 : 18; // E4 or G2 (C0 = 0).
  int alteration(int degree) {
    final letter = _letters[degree % 7];
    if (fifths > 0 && 'FCGDAEB'.substring(0, fifths).contains(letter)) return 1;
    if (fifths < 0 && 'BEADGCF'.substring(0, -fifths).contains(letter)) {
      return -1;
    }
    return 0;
  }

  static StaffSignature forTonic(int midi) => StaffSignature(
    fifths: const [0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5][midi % 12],
  );

  static StaffSignature? forKeyName(String? name) {
    if (name == null || name.isEmpty) return null;
    final key =
        name[0].toUpperCase() +
        name
            .substring(1)
            .replaceAll('♯', '#')
            .replaceAll('♭', 'b')
            .replaceFirst(RegExp(r'[0-8]$'), '');
    final index = _keys.indexOf(key);
    return index < 0 ? null : StaffSignature(fifths: index - 7);
  }

  String spellDegree(int degree, int accidental) =>
      '${_letters[degree % 7]}${(accidental < 0 ? 'b' : '#') * accidental.abs()}${degree ~/ 7}';

  // Locate movable 1 on the staff, including C-flat across the B/C boundary.
  int _tonicDegree(int tonic) {
    final letter = _letters.indexOf(tonicName[0]);
    final anchor = tonic - tonic % 12 + tonicClass;
    final octave =
        (anchor - _naturalSemitones[letter] - alteration(letter)) ~/ 12 - 1;
    return 7 * octave + letter;
  }

  String tonicWithOctave(int tonic) => '$tonicName${_tonicDegree(tonic) ~/ 7}';

  int tonicAtOctave(int octave) =>
      Score._letterMidi(tonicName[0], tonicName.substring(1), octave);

  WrittenPitch written(int midi, [String? explicit]) {
    final m = _pitchLetters.matchAsPrefix(explicit ?? '');
    if (m != null) {
      final letter = _letters.indexOf(m[1]!.toUpperCase());
      final accidental = Score._accidental(m[2]!);
      final naturalC = midi - _naturalSemitones[letter] - accidental;
      if (naturalC % 12 == 0) {
        return (
          degree: 7 * (naturalC ~/ 12 - 1) + letter,
          accidental: accidental,
        );
      }
    }
    final oct = midi ~/ 12 - 1;
    var best = 100;
    var result = (degree: 0, accidental: 0);
    for (var d = 7 * oct - 1; d < 7 * oct + 8; d++) {
      final alt = midi - (12 * (d ~/ 7 + 1) + _naturalSemitones[d % 7]);
      if (alt.abs() > 1) continue;
      final cost =
          (alt == alteration(d) ? 0 : 4) +
          alt.abs() +
          (alt == (fifths < 0 ? 1 : -1) ? 1 : 0);
      if (cost < best) {
        best = cost;
        result = (degree: d, accidental: alt);
      }
    }
    return result;
  }

  WrittenPitch writtenFromSource(int midi, int tonic, String spelling) {
    final m = _numberedHead.matchAsPrefix(spelling);
    if (m != null && tonic % 12 == tonicClass) {
      final step = int.parse(m[2]!) - 1, alt = Score._accidental(m[1]!);
      final delta = midi - (tonic + _majorScale[step] + alt);
      if (delta % 12 == 0) {
        final degree = _tonicDegree(tonic) + step + 7 * (delta ~/ 12);
        return (degree: degree, accidental: alteration(degree) + alt);
      }
    }
    return written(midi, spelling);
  }

  List<WrittenPitch> writtenPitches(ScoreNote note) {
    final pitches = note.pitches;
    if (pitches.isEmpty) return const [];
    if (note.voices case final voices?) {
      final names = voices.spellings;
      return [for (final pitch in pitches) written(pitch, names[pitch])];
    }
    final tonic = note.head?.tonic ?? 60 + tonicClass;
    if (pitches.length == 1) {
      return [writtenFromSource(pitches.single, tonic, note.label)];
    }
    // Chord voices are stored in ascending order; the author may enter them in any order.
    final marks = _pitchLetters.allMatches(note.label).toList();
    int pitchOf(RegExpMatch m) =>
        Score._letterMidi(m[1]!, m[2]!, int.parse(m[3]!));
    marks.sort((a, b) => pitchOf(a).compareTo(pitchOf(b)));
    return [
      for (var i = 0; i < pitches.length; i++)
        written(pitches[i], marks.elementAtOrNull(i)?[0]),
    ];
  }

  List<String> spell(ScoreNote note) => [
    for (final w in writtenPitches(note)) spellDegree(w.degree, w.accidental),
  ];

  ({int digit, int octave, int alteration}) numbered(
    WrittenPitch pitch,
    int tonic,
  ) {
    final steps = pitch.degree - _tonicDegree(tonic), index = steps % 7;
    return (
      digit: index + 1,
      octave: (steps - index) ~/ 7,
      alteration: pitch.accidental - alteration(pitch.degree),
    );
  }

  Map<String, dynamic> toJson() => {
    'clef': clef.name,
    'fifths': fifths,
    'time': [numerator, denominator],
  };
  static StaffSignature fromJson(Map data) {
    final clef = StaffClef.values
        .where((v) => v.name == data['clef'])
        .firstOrNull;
    final f = data['fifths'], t = data['time'];
    if (clef == null ||
        f is! int ||
        f.abs() > 7 ||
        t is! List ||
        t.length != 2 ||
        t[0] is! int ||
        t[0] < 1 ||
        t[0] > 32 ||
        ![1, 2, 4, 8, 16, 32].contains(t[1])) {
      throw const FormatException('五线谱谱号、调号或拍号无效');
    }
    return StaffSignature(
      clef: clef,
      fifths: f,
      numerator: t[0],
      denominator: t[1],
    );
  }
}
