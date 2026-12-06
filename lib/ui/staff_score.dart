part of 'jianpu_score.dart';

/// Dialog routes capture inherited themes, including the endpoint note picker.
class NotationScope extends InheritedTheme {
  const NotationScope({super.key, required this.mode, required super.child});
  final ScoreDisplay mode;
  static bool isStaff(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NotationScope>()?.mode ==
      ScoreDisplay.staff;
  @override
  bool updateShouldNotify(NotationScope oldWidget) => mode != oldWidget.mode;
  @override
  Widget wrap(BuildContext context, Widget child) =>
      NotationScope(mode: mode, child: child);
}

const _staffGap = 8.0;
const _staffStem = 3.1 * _staffGap;

int _accidentalSymbol(int alteration) => switch (alteration) {
  -2 => 0xe264,
  -1 => 0xe260,
  1 => 0xe262,
  2 => 0xe263,
  _ => 0xe261,
};

int _ornamentSymbol(OrnamentKind kind) => switch (kind) {
  OrnamentKind.trill => 0xe566,
  OrnamentKind.turn => 0xe567,
  OrnamentKind.mordent => 0xe56c,
  OrnamentKind.lowerMordent => 0xe56d,
};

class StaffAccidentalIcon extends StatelessWidget {
  const StaffAccidentalIcon(this.sign, {super.key});
  final int sign;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size(15, 24), painter: _AccidentalPainter(sign));
}

class _AccidentalPainter extends CustomPainter {
  const _AccidentalPainter(this.sign);
  final int sign;
  @override
  void paint(Canvas canvas, Size size) => _musicSymbol(
    canvas,
    _accidentalSymbol(sign),
    size.width / 2,
    size.height / 2,
    ink,
    size: 26,
    center: true,
  );
  @override
  bool shouldRepaint(_AccidentalPainter old) => old.sign != sign;
}

double _staffY(int position) => (4 - position) * _staffGap / 2;
({double top, double bottom}) _staffExtent(
  List<JianpuGlyph> notes, {
  bool compact = false,
}) {
  var above = compact ? 27.0 : 37.0, below = compact ? 27.0 : 35.0;
  for (final n in notes) {
    for (final grace in [...?n.ornament?.before, ...?n.ornament?.after]) {
      final pitch = n.keySignature.writtenFromSource(
        grace.midi,
        n.tonic,
        grace.spelling,
      );
      final dy = _staffY(pitch.degree - n.keySignature.bottomDegree);
      above = math.max(above, 24 - dy);
      below = math.max(below, dy + 6);
    }
    for (final p in n.positions) {
      above = math.max(above, -_staffY(p) + (compact ? 9 : 26));
      below = math.max(below, _staffY(p) + (compact ? 9 : 22));
    }
  }
  return (top: above, bottom: below);
}

typedef _WrittenDuration = ({double base, int flags, int dots, bool triplet});

// 1,536 subdivisions represent all the supported binary, dotted and triplet
// durations exactly. Prefer an ordinary written duration for an ambiguous value.
final _durationTable = () {
  final values = <int, _WrittenDuration>{};
  for (final triplet in [false, true]) {
    for (var exponent = -2; exponent <= 6; exponent++) {
      final base = math.pow(2.0, -exponent).toDouble();
      for (var dots = 0; dots <= 3; dots++) {
        final beats = base * (2 - 1 / (1 << dots)) * (triplet ? 2 / 3 : 1);
        values.putIfAbsent(
          (beats * 1536).round(),
          () => (
            base: base,
            flags: math.max(0, exponent),
            dots: dots,
            triplet: triplet,
          ),
        );
      }
    }
  }
  return values;
}();

_WrittenDuration _staffDuration(double beats) {
  final ticks = (beats * 1536).round();
  if ((beats - ticks / 1536).abs() < .000001) {
    final found = _durationTable[ticks];
    if (found != null) return found;
  }
  return (base: beats, flags: 0, dots: 0, triplet: false);
}

void _musicSymbol(
  Canvas canvas,
  int char,
  double x,
  double baseline,
  Color color, {
  double size = 4 * _staffGap,
  bool center = false,
}) {
  final p = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(char),
      style: TextStyle(
        fontFamily: 'Leland',
        fontFamilyFallback: const ['Bravura'],
        fontSize: size,
        color: color,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  p.paint(
    canvas,
    Offset(
      center ? x - p.width / 2 : x,
      baseline - p.computeDistanceToActualBaseline(TextBaseline.alphabetic),
    ),
  );
  p.dispose();
}

void _paintStaff(
  Canvas canvas,
  Size size,
  JianpuLine line,
  bool Function(ScoreMark) selected,
  bool showMeter,
) {
  final row = line.notes, sig = row.first.glyph.staff!, mid = line.y;
  final mini = row.length == 1 && row.first.bounds.left == 0;
  final left = mini ? 1.0 : 6.0;
  final right = !mini && row.last.glyph.barAfter
      ? math.min(size.width - 6, row.last.bounds.right - 3)
      : size.width - (mini ? 1 : 6);
  void stroke(
    double x,
    double y,
    double xx,
    double yy,
    double width,
    Color color,
  ) => canvas.drawLine(
    Offset(x, y),
    Offset(xx, yy),
    Paint()
      ..strokeWidth = width
      ..color = color,
  );
  for (var n = -2; n <= 2; n++) {
    stroke(
      left,
      mid + n * _staffGap,
      right,
      mid + n * _staffGap,
      .88,
      ink.withValues(alpha: .88),
    );
  }
  final clefX = left + 2;
  _musicSymbol(
    canvas,
    sig.clef == StaffClef.treble ? 0xe050 : 0xe062,
    clefX,
    mid + (sig.clef == StaffClef.treble ? 1 : -1) * _staffGap,
    ink,
  );
  var xKey = clefX + 23.0;
  final keySteps = sig.fifths >= 0
      ? const [8, 5, 9, 6, 3, 7, 4]
      : const [4, 7, 3, 6, 2, 5, 1];
  for (var i = 0; i < sig.fifths.abs(); i++) {
    final position = keySteps[i] - (sig.clef == StaffClef.bass ? 2 : 0);
    _musicSymbol(
      canvas,
      sig.fifths > 0 ? 0xe262 : 0xe260,
      xKey,
      mid + _staffY(position),
      ink,
      size: 28,
    );
    xKey += 7;
  }
  if (!mini && showMeter) {
    void meter(int value, double y) {
      final text = value.toString();
      var x = xKey + 3;
      for (final d in text.codeUnits) {
        _musicSymbol(canvas, 0xe080 + d - 48, x, y, ink, size: 28);
        x += 8;
      }
    }

    meter(sig.numerator, mid - _staffGap);
    meter(sig.denominator, mid + _staffGap);
  }
  final engraving = line.engraving;
  final duration = [for (final p in row) _staffDuration(p.glyph.mark.beats)];
  for (var i = 0; i < row.length; i++) {
    final p = row[i],
        g = p.glyph,
        d = duration[i],
        x = p.x,
        c = selected(g.mark) ? sea : ink;
    double dotBaseline = mid - _staffGap / 2;
    if (g.restCount > 1) {
      _paintCountedRest(canvas, p, mid, c, staff: true);
    } else if (g.digit == '?') {
      final question = TextPainter(
        text: TextSpan(
          text: '?',
          style: TextStyle(fontSize: 22, color: c, backgroundColor: card),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      question.paint(
        canvas,
        Offset(x - question.width / 2, mid - question.height / 2),
      );
      question.dispose();
    } else if (g.positions.isEmpty) {
      final glyph = d.base >= 4
          ? 0xe4e3
          : d.base >= 2
          ? 0xe4e4
          : d.flags == 0
          ? 0xe4e5
          : 0xe4e5 + d.flags.clamp(1, 6);
      _musicSymbol(
        canvas,
        glyph,
        x,
        d.base >= 4 ? mid - _staffGap : mid,
        c,
        center: true,
      );
    } else {
      final low = g.positions.first, high = g.positions.last;
      final up = engraving.stems[p]?.up ?? ((low + high) / 2 < 4),
          whole = d.base >= 4;
      final head = whole
          ? 0xe0a2
          : d.base >= 2
          ? 0xe0a3
          : 0xe0a4;
      final halfWidth = whole ? 5.97 : 5.20;
      for (var pos = -2; pos >= low; pos -= 2) {
        stroke(x - 8, mid + _staffY(pos), x + 8, mid + _staffY(pos), 1, c);
      }
      for (var pos = 10; pos <= high; pos += 2) {
        stroke(x - 8, mid + _staffY(pos), x + 8, mid + _staffY(pos), 1, c);
      }
      var displaced = false, signColumn = 0;
      for (var j = 0; j < g.positions.length; j++) {
        final pos = g.positions[j], y = mid + _staffY(pos);
        displaced = j > 0 && pos - g.positions[j - 1] == 1 && !displaced;
        _musicSymbol(
          canvas,
          head,
          x + (displaced ? (up ? 1 : -1) * halfWidth * 1.8 : 0),
          y,
          c,
          center: true,
        );
        final alt = g.accidentals[j];
        if (alt != null) {
          _musicSymbol(
            canvas,
            _accidentalSymbol(alt),
            x - 13 - 6.0 * signColumn,
            y,
            c,
            size: 28,
          );
          signColumn++;
        }
      }
      dotBaseline = mid + _staffY(high) - (high.isEven ? _staffGap / 2 : 0);
    }
    for (var j = 0; j < d.dots; j++) {
      canvas.drawCircle(
        Offset(x + 9 + j * 4.2, dotBaseline),
        1.45,
        Paint()..color = c,
      );
    }
    void graceNotes(List<GracePitch> graces, double firstX) {
      for (var j = 0; j < graces.length; j++) {
        final note = graces[j];
        final pitch = sig.writtenFromSource(note.midi, g.tonic, note.spelling);
        final pos = pitch.degree - sig.bottomDegree;
        final gx = firstX + g.graceStep * j, gy = mid + _staffY(pos);
        for (var ledger = -2; ledger >= pos; ledger -= 2) {
          stroke(
            gx - 5,
            mid + _staffY(ledger),
            gx + 5,
            mid + _staffY(ledger),
            .8,
            c,
          );
        }
        for (var ledger = 10; ledger <= pos; ledger += 2) {
          stroke(
            gx - 5,
            mid + _staffY(ledger),
            gx + 5,
            mid + _staffY(ledger),
            .8,
            c,
          );
        }
        if (pitch.accidental != sig.alteration(pitch.degree)) {
          _musicSymbol(
            canvas,
            _accidentalSymbol(pitch.accidental),
            gx - 9,
            gy,
            c,
            size: 20,
          );
        }
        _musicSymbol(canvas, 0xe0a4, gx, gy, c, size: 21, center: true);
        stroke(gx + 3, gy, gx + 3, gy - 17, .9, c);
        _musicSymbol(canvas, 0xe240, gx + 3, gy - 17, c, size: 20);
        stroke(gx, gy - 7, gx + 7, gy - 13, .9, c);
      }
    }

    if (g.ornament case final ornament?) {
      graceNotes(ornament.before, p.bounds.left + 9);
      graceNotes(ornament.after, x + 18);
    }
    if (g.ornament?.kind case final k?) {
      _musicSymbol(
        canvas,
        _ornamentSymbol(k),
        x,
        mid - 27,
        c,
        size: 24,
        center: true,
      );
    }
    if (g.barAfter) {
      stroke(
        p.bounds.right - 3,
        mid - 2 * _staffGap,
        p.bounds.right - 3,
        mid + 2 * _staffGap,
        1.2,
        ink,
      );
    }
  }
  for (final group in engraving.beams) {
    for (var i = 0; i < group.length; i++) {
      final s = group[i], c = selected(s.note.glyph.mark) ? sea : ink;
      stroke(s.root.dx, s.root.dy, s.tip.dx, s.tip.dy, .8, c);
      if (group.length == 1) {
        if (s.flags > 0) {
          _musicSymbol(
            canvas,
            0xe240 + 2 * (s.flags - 1).clamp(0, 5) + (s.up ? 0 : 1),
            s.tip.dx - (s.up ? .4 : -.4),
            s.tip.dy,
            c,
          );
        }
        continue;
      }
      final dir = s.up ? 1.0 : -1.0;
      for (var b = 0; b < s.flags; b++) {
        final dy = dir * (b * 5.5 + 1.5), a = s.tip + Offset(0, dy);
        Offset end;
        if (i + 1 < group.length && group[i + 1].flags > b) {
          end = group[i + 1].tip + Offset(0, dy);
        } else if (i == 0 || group[i - 1].flags <= b) {
          final other = i == group.length - 1 ? group[i - 1] : group[i + 1];
          end =
              a +
              (other.tip - s.tip) *
                  math.min(.45, 6 / (other.tip.dx - s.tip.dx).abs());
        } else {
          continue;
        }
        stroke(a.dx - .36, a.dy, end.dx + .36, end.dy, 3.9, c);
      }
    }
  }
  engraving.paint(canvas);
}
