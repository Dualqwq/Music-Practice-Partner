part of 'music.dart';

enum OrnamentKind {
  trill('tr', '颤音'),
  mordent('mord', '上波音'),
  lowerMordent('lower', '下波音'),
  turn('turn', '回音');

  const OrnamentKind(this.code, this.label);
  final String code, label;
  static OrnamentKind? fromCode(String? value) =>
      values.where((k) => k.code == value || k.label == value).firstOrNull;
}

typedef GracePitch = ({int midi, String spelling});
const _majorScale = [0, 2, 4, 5, 7, 9, 11];

({List<GracePitch> pitches, int end}) _readGraceGroup(
  String text,
  int open,
  int tonic,
  bool legacyDots,
) {
  final close = text.indexOf('}', open + 1);
  if (close < 0) throw const FormatException('倚音组缺少右花括号');
  final group = text.substring(open + 1, close);
  final token = RegExp(
    r"([#b]?)([1-7])([.,']*)|([A-Ga-g])(##|bb|[#b]?)([0-8])([.,']*)",
  );
  final pitches = <GracePitch>[];
  for (var i = 0; i < group.length;) {
    if (RegExp(r'[ \t]').hasMatch(group[i])) {
      i++;
      continue;
    }
    final m = token.matchAsPrefix(group, i);
    if (m == null) throw const FormatException('花括号内请填写倚音音高，例如 {2 #4}5');
    var midi = m[2] == null
        ? Score._letterMidi(m[4]!, m[5]!, int.parse(m[6]!))
        : tonic + _majorScale[int.parse(m[2]!) - 1] + Score._accidental(m[1]!);
    for (final s in (m[3] ?? m[7]!).split('')) {
      if (s == '.' && legacyDots) {
        throw const FormatException('附点模式下请用单引号标记倚音的高八度');
      }
      midi += s == ',' ? -12 : 12;
    }
    if (midi < 21 || midi > 108) throw const FormatException('倚音的音高超出范围');
    pitches.add((midi: midi, spelling: m[0]!));
    i = m.end;
  }
  if (pitches.isEmpty) throw const FormatException('倚音组至少需要一个音');
  return (pitches: pitches, end: close + 1);
}

class Ornament {
  const Ornament({this.before = const [], this.after = const [], this.kind});
  final List<GracePitch> before, after;
  final OrnamentKind? kind;

  String around(String head, {bool absolute = false}) {
    String group(List<GracePitch> notes) => notes
        .map(
          (p) => absolute ? noteName(p.midi).replaceAll('♯', '#') : p.spelling,
        )
        .join(' ');
    return '${before.isEmpty ? '' : '{${group(before)}}'}$head'
        '${kind == null ? '' : '~${kind!.code}'}${after.isEmpty ? '' : '>{${group(after)}}'}';
  }

  bool soundsLike(Ornament? other) {
    bool samePitches(List<GracePitch> a, List<GracePitch> b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i].midi != b[i].midi) return false;
      }
      return true;
    }

    return other != null &&
        kind == other.kind &&
        samePitches(before, other.before) &&
        samePitches(after, other.after);
  }

  /// Sounding segments use absolute seconds within the original written event.
  /// Both grace groups borrow from the host, leaving the next downbeat in place.
  Iterable<({int midi, double end})> performance(
    int main,
    int tonic,
    double seconds,
  ) sync* {
    final lead = math.min(seconds * .24, before.length * .075);
    final tail = math.min(seconds * .24, after.length * .075);
    for (var i = 0; i < before.length; i++) {
      yield (midi: before[i].midi, end: lead * (i + 1) / before.length);
    }
    final bodyEnd = seconds - tail;
    final body = bodyEnd - lead;
    int neighbor(int direction) {
      var pitch = main + direction;
      while (!_majorScale.contains((pitch - tonic) % 12)) {
        pitch += direction;
      }
      return pitch;
    }

    if (kind == OrnamentKind.trill) {
      final count = 2 * math.max(1, (body * 7).floor()) + 1;
      final upper = neighbor(1);
      for (var i = 0; i < count; i++) {
        yield (
          midi: i.isEven ? main : upper,
          end: lead + body * (i + 1) / count,
        );
      }
    } else {
      final pattern = switch (kind) {
        OrnamentKind.mordent => [main, neighbor(1)],
        OrnamentKind.lowerMordent => [main, neighbor(-1)],
        OrnamentKind.turn => [neighbor(1), main, neighbor(-1)],
        _ => const <int>[],
      };
      final step = math.min(.07, body * .55 / math.max(pattern.length, 1));
      for (var i = 0; i < pattern.length; i++) {
        yield (midi: pattern[i], end: lead + step * (i + 1));
      }
      yield (midi: main, end: bodyEnd);
    }
    for (var i = 0; i < after.length; i++) {
      yield (midi: after[i].midi, end: bodyEnd + tail * (i + 1) / after.length);
    }
  }
}
