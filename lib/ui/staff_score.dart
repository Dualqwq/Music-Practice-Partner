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
    sign == 0
        ? 0xe261
        : sign > 0
        ? 0xe262
        : 0xe260,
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
({double top, double bottom}) _staffExtent(List<JianpuGlyph> notes, int lanes) {
  var above = 37.0, below = 35.0;
  for (final n in notes) {
    for (final p in n.positions) {
      above = math.max(above, -_staffY(p) + 26);
      below = math.max(below, _staffY(p) + 22);
    }
  }
  return (top: above + 7 * lanes, bottom: below);
}

({double base, int flags, int dots, bool triplet}) _staffDuration(
  double beats,
) {
  for (final tuplet in [false, true]) {
    for (var exponent = -2; exponent <= 6; exponent++) {
      final base = math.pow(2.0, -exponent).toDouble();
      for (var dots = 0; dots <= 3; dots++) {
        final exact = base * (2 - 1 / (1 << dots)) * (tuplet ? 2 / 3 : 1);
        if ((beats - exact).abs() < .000001) {
          return (
            base: base,
            flags: math.max(0, exponent),
            dots: dots,
            triplet: tuplet,
          );
        }
      }
    }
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
      style: TextStyle(fontFamily: 'Bravura', fontSize: size, color: color),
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
      .75,
      ink.withValues(alpha: .65),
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
  if (!mini) {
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
  final stems =
      <
        ({
          int i,
          double x,
          double start,
          double end,
          bool up,
          int flags,
          bool triplet,
          Color color,
        })
      >[];
  final duration = [for (final p in row) _staffDuration(p.glyph.mark.beats)];
  for (var i = 0; i < row.length; i++) {
    final p = row[i],
        g = p.glyph,
        d = duration[i],
        x = p.x,
        c = selected(g.mark) ? sea : ink;
    double dotBaseline = mid - _staffGap / 2;
    if (g.digit == '?') {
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
      final up = (low + high) / 2 < 4, whole = d.base >= 4;
      final head = whole
          ? 0xe0a2
          : d.base >= 2
          ? 0xe0a3
          : 0xe0a4;
      final halfWidth = whole ? 6.4 : 4.7;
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
            switch (alt) {
              -2 => 0xe264,
              -1 => 0xe260,
              1 => 0xe262,
              2 => 0xe263,
              _ => 0xe261,
            },
            x - 13 - 6.0 * signColumn,
            y,
            c,
            size: 28,
          );
          signColumn++;
        }
      }
      dotBaseline = mid + _staffY(high) - (high.isEven ? _staffGap / 2 : 0);
      if (!whole) {
        final sx = x + (up ? halfWidth : -halfWidth);
        final root = mid + _staffY(up ? low : high);
        final tip = mid + _staffY(up ? high : low) + (up ? -1 : 1) * _staffStem;
        stems.add((
          i: i,
          x: sx,
          start: root,
          end: tip,
          up: up,
          flags: d.flags,
          triplet: d.triplet,
          color: c,
        ));
      }
    }
    for (var j = 0; j < d.dots; j++) {
      canvas.drawCircle(
        Offset(x + 9 + j * 4.2, dotBaseline),
        1.45,
        Paint()..color = c,
      );
    }
    if (g.ornament?.kind case final k?) {
      final code = switch (k) {
        OrnamentKind.trill => 0xe566,
        OrnamentKind.turn => 0xe567,
        OrnamentKind.mordent => 0xe56c,
        OrnamentKind.lowerMordent => 0xe56d,
      };
      _musicSymbol(canvas, code, x, mid - 27, c, size: 24, center: true);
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
  for (var i = 0; i < stems.length;) {
    final first = stems[i];
    var end = i + 1;
    while (first.flags > 0 && end < stems.length) {
      final prev = stems[end - 1],
          next = stems[end],
          a = row[first.i].glyph,
          b = row[next.i].glyph;
      if (next.i != prev.i + 1 ||
          next.flags == 0 ||
          a.mark.measure != b.mark.measure ||
          (a.beat + 1e-7).floor() != (b.beat + 1e-7).floor()) {
        break;
      }
      end++;
    }
    final group = stems.sublist(i, end);
    if (group.length == 1) {
      stroke(first.x, first.start, first.x, first.end, 1.1, first.color);
      if (first.flags > 0) {
        _musicSymbol(
          canvas,
          0xe240 + 2 * (first.flags - 1).clamp(0, 5) + (first.up ? 0 : 1),
          first.x,
          first.end,
          first.color,
        );
      }
    } else {
      final up = group.where((s) => s.up).length * 2 >= group.length;
      final endpoints = [
        for (final s in group)
          mid +
              _staffY(
                up
                    ? row[s.i].glyph.positions.last
                    : row[s.i].glyph.positions.first,
              ) +
              (up ? -24 : 24),
      ];
      final tilt = (endpoints.last - endpoints.first).clamp(-5.0, 5.0);
      final extent = up
          ? endpoints.reduce(math.min)
          : endpoints.reduce(math.max);
      final dir = up ? 1.0 : -1.0;
      double sx(int j) => row[group[j].i].x + dir * 4.7;
      double tip(int j) => extent + tilt * (j / (group.length - 1) - .5);
      for (var j = 0; j < group.length; j++) {
        final s = group[j], g = row[s.i].glyph;
        stroke(
          sx(j),
          mid + _staffY(up ? g.positions.first : g.positions.last),
          sx(j),
          tip(j),
          1.1,
          s.color,
        );
        for (var beam = 0; beam < s.flags; beam++) {
          final dy = dir * beam * 4.0;
          if (j + 1 < group.length && group[j + 1].flags > beam) {
            stroke(
              sx(j),
              tip(j) + dy,
              sx(j + 1),
              tip(j + 1) + dy,
              2.8,
              s.color,
            );
          } else if (j == 0 || group[j - 1].flags <= beam) {
            stroke(
              sx(j),
              tip(j) + dy,
              sx(j) + (j == group.length - 1 ? -5 : 5),
              tip(j) + dy,
              2.8,
              s.color,
            );
          }
        }
      }
    }
    if (group.any((s) => s.triplet)) {
      final x = (row[group.first.i].x + row[group.last.i].x) / 2;
      _musicSymbol(
        canvas,
        0xe883,
        x,
        math.min(mid - 22, group.map((s) => s.end).reduce(math.min) - 5),
        ink,
        size: 25,
        center: true,
      );
    }
    i = end;
  }
  // A duration split by a new bar is still one sounding event. Engrave a
  // short incoming tie even when the previous head belongs to another row.
  for (var i = 0; i < row.length; i++) {
    final g = row[i].glyph;
    if (!g.mark.isHold || g.positions.isEmpty) continue;
    final end = row[i].x - 4;
    final start = i == 0 ? math.max(left + 2, end - 17) : row[i - 1].x + 4;
    final y = mid + _staffY(g.positions.first) + 6;
    canvas.drawPath(
      Path()
        ..moveTo(start, y)
        ..quadraticBezierTo((start + end) / 2, y + 8, end, y),
      Paint()
        ..color = ink
        ..strokeWidth = 1.1
        ..style = PaintingStyle.stroke,
    );
  }
  for (final entry in line.arcs) {
    final a = entry.arc;
    final notes = row
        .where(
          (p) => p.glyph.mark.event >= a.first && p.glyph.mark.event <= a.last,
        )
        .toList();
    if (notes.isEmpty) continue;
    final x = a.first < row.first.glyph.mark.event
        ? notes.first.bounds.left - 3
        : notes.first.x;
    final z = a.last > row.last.glyph.mark.event ? right : notes.last.x;
    final y = 12.0 + entry.lane * 6;
    if (z - x < 4) continue;
    canvas.drawPath(
      Path()
        ..moveTo(x, y + 6)
        ..quadraticBezierTo((x + z) / 2, y - 5, z, y + 6),
      Paint()
        ..color = ink
        ..strokeWidth = 1.1
        ..style = PaintingStyle.stroke,
    );
  }
}
