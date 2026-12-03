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
final _absolutePitch = RegExp(r'^([A-Ga-g])([#b♯♭♮]?)([0-8])$');

int parseStaffPitch(String spelling) {
  final m = _absolutePitch.firstMatch(spelling.trim());
  if (m == null) throw FormatException('五线谱音名无效「$spelling」');
  final pitch =
      (int.parse(m[3]!) + 1) * 12 +
      _naturalSemitones[_letters.indexOf(m[1]!.toUpperCase())] +
      switch (m[2]) {
        '#' || '♯' => 1,
        'b' || '♭' => -1,
        _ => 0,
      };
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
  String get tonicName => const [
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
  ][fifths + 7];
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
  String spellDegree(int degree, int accidental) =>
      '${_letters[degree % 7]}${accidental < 0
          ? 'b'
          : accidental > 0
          ? '#'
          : ''}${degree ~/ 7}';
  ({int degree, int accidental}) written(int midi, [String? explicit]) {
    final m = _absolutePitch.firstMatch(explicit ?? '');
    if (m != null && parseStaffPitch(m[0]!) == midi) {
      return (
        degree: 7 * int.parse(m[3]!) + _letters.indexOf(m[1]!.toUpperCase()),
        accidental: switch (m[2]) {
          'b' || '♭' => -1,
          '#' || '♯' => 1,
          _ => 0,
        },
      );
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

  List<String> spell(ScoreNote note) {
    final marks = RegExp(
      r'[A-Ga-g][#b♯♭♮]?[0-8]',
    ).allMatches(note.notation ?? '').map((m) => m[0]!).toList();
    return [
      for (final p in note.pitches)
        () {
          final w = written(
            p,
            marks.where((s) => parseStaffPitch(s) == p).firstOrNull,
          );
          return spellDegree(w.degree, w.accidental);
        }(),
    ];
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
