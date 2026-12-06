part of 'jianpu_score.dart';

void _paintCountedRest(
  Canvas canvas,
  PlacedGlyph p,
  double y,
  Color color, {
  required bool staff,
}) {
  final half = math.min(25.0, p.bounds.width / 3.5);
  final paint = Paint()
    ..color = color
    ..strokeWidth = 3.7;
  canvas.drawLine(Offset(p.x - half, y), Offset(p.x + half, y), paint);
  paint.strokeWidth = 1.15;
  for (final x in [p.x - half, p.x + half]) {
    canvas.drawLine(Offset(x, y - 6), Offset(x, y + 6), paint);
  }
  final label = TextPainter(
    text: TextSpan(
      text: '${p.glyph.restCount}',
      style: TextStyle(fontFamily: 'Edwin', fontSize: 17, color: color),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  label.paint(
    canvas,
    Offset(
      p.x - label.width / 2,
      y -
          (staff ? 19 : 8) -
          label.computeDistanceToActualBaseline(TextBaseline.alphabetic),
    ),
  );
  label.dispose();
}

Map<int, int> _tupletMembership(List<ScoreMark> marks) {
  final result = <int, int>{};
  for (var i = 0; i < marks.length;) {
    final first = i++, m = marks[first];
    if (!_staffDuration(m.beats).triplet) continue;
    var ticks = (m.beats * 1536).round();
    while (i < marks.length &&
        marks[i].measure == m.measure &&
        _staffDuration(marks[i].beats).triplet) {
      ticks += (marks[i++].beats * 1536).round();
      // The group occupies a binary duration in quarter-note units.
      if (ticks % 3 == 0) {
        final n = ticks ~/ 3;
        if ((n & (n - 1)) == 0) {
          for (var j = first; j < i; j++) {
            result[j] = first;
          }
          break;
        }
      }
    }
  }
  return result;
}

class _Stem {
  const _Stem(this.note, this.root, this.tip, this.up, this.flags);
  final PlacedGlyph note;
  final Offset root, tip;
  final bool up;
  final int flags;
}

class EngravedTuplet {
  const EngravedTuplet(
    this.first,
    this.last,
    this.center,
    this.bracket,
    this.above,
    this.width,
  );
  final int first, last;
  final Offset center;
  final bool bracket, above;
  final double width;
  Rect get bounds =>
      Rect.fromCenter(center: center, width: bracket ? width : 9, height: 11);
}

class EngravedCurve {
  const EngravedCurve(
    this.arc,
    this.start,
    this.end,
    this.lift,
    this.thickness,
    this.openStart,
    this.openEnd, {
    this.flatCap = false,
  });
  final ScoreArc arc;
  final Offset start, end;
  // Signed displacement from the straight chord at the middle of the arch.
  final double lift, thickness;
  final bool openStart, openEnd;
  final bool flatCap;
  double ordinate(double x) {
    final t = ((x - start.dx) / (end.dx - start.dx)).clamp(0.0, 1.0);
    final fraction = flatCap
        ? math.min(
            1.0,
            math.min(t, 1 - t) *
                (end.dx - start.dx) /
                math.min(7, (end.dx - start.dx) / 3),
          )
        : 4 * t * (1 - t);
    return start.dy + (end.dy - start.dy) * t + fraction * lift;
  }

  Path get path {
    if (flatCap) {
      final span = end.dx - start.dx, tip = math.min(7.0, span / 3);
      Offset at(double t, double dy) =>
          Offset.lerp(start, end, t)! + Offset(0, dy);
      final l = at(tip / span, lift), r = at(1 - tip / span, lift);
      final a = openStart ? start + Offset(0, lift) : start;
      final b = openEnd ? end + Offset(0, lift) : end;
      final inner = thickness * (lift < 0 ? 1 : -1);
      return Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(a.dx + 1, l.dy, l.dx, l.dy)
        ..lineTo(r.dx, r.dy)
        ..quadraticBezierTo(b.dx - 1, r.dy, b.dx, b.dy)
        ..quadraticBezierTo(b.dx - 2, r.dy + inner, r.dx, r.dy + inner)
        ..lineTo(l.dx, l.dy + inner)
        ..quadraticBezierTo(a.dx + 2, l.dy + inner, a.dx, a.dy)
        ..close();
    }
    final step = (end - start) / 3;
    final bend = Offset(0, lift * 4 / 3);
    final belly = Offset(0, thickness * (lift < 0 ? 1 : -1) * 4 / 3);
    final c1 = start + step + bend, c2 = end - step + bend;
    return Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy)
      ..cubicTo(
        c2.dx,
        c2.dy + belly.dy,
        c1.dx,
        c1.dy + belly.dy,
        start.dx,
        start.dy,
      )
      ..close();
  }
}

/// All positions are local to the same system, in logical pixels. The editor
/// uses the very same curve tips as the page renderer for its drag handles.
class LineEngraving {
  LineEngraving(this.line) {
    if (line.notes.isEmpty) return;
    if (row.any((p) => p.glyph.restCount > 1)) {
      _bounds(line.y - (staff ? 32 : 21), line.y + 7);
    }
    final groups = _tupletRanges();
    if (staff) _placeStems(groups);
    for (final (first, last) in groups) {
      _placeTuplet(first, last);
    }
    for (final item in line.arcs) {
      final a = item.arc;
      final first = row.indexWhere((p) => p.glyph.mark.event >= a.first);
      final last = row.lastIndexWhere(
        (p) =>
            p.glyph.mark.event <= a.last &&
            !(p.glyph.mark.event == a.last && p.glyph.mark.isHold),
      );
      if (first >= 0 && last >= first) {
        _placeCurve(
          a,
          first,
          last,
          row[first].glyph.mark.event != a.first ||
              row[first].glyph.mark.isHold,
          row[last].glyph.mark.event < a.last,
        );
      }
    }
    if (staff) {
      for (var i = 0; i < row.length; i++) {
        final note = row[i].glyph;
        if (!note.mark.isHold || note.positions.isEmpty) continue;
        final prev = math.max(0, i - 1);
        _placeCurve(
          ScoreArc(row[prev].glyph.mark.event, note.mark.event, ArcKind.tie),
          prev,
          i,
          i == 0,
          false,
          implicit: true,
        );
      }
    }
  }

  final JianpuLine line;
  List<PlacedGlyph> get row => line.notes;
  bool get staff => row.first.glyph.staff != null;
  final stems = <PlacedGlyph, _Stem>{};
  final beams = <List<_Stem>>[];
  final tuplets = <EngravedTuplet>[];
  final curves = <EngravedCurve>[];
  double top = double.infinity, bottom = double.negativeInfinity;

  void _bounds(double a, double b) {
    top = math.min(top, a);
    bottom = math.max(bottom, b);
  }

  List<(int, int)> _tupletRanges() {
    final result = <(int, int)>[];
    for (var i = 0; i < row.length;) {
      final first = i++, id = row[first].glyph.tupletStart;
      if (id == null) continue;
      while (i < row.length && row[i].glyph.tupletStart == id) {
        i++;
      }
      if (i - first >= 2) result.add((first, i - 1));
    }
    return result;
  }

  bool _stemsUp(int first, int last) {
    final positions = [
      for (var i = first; i <= last; i++) ...row[i].glyph.positions,
    ];
    if (positions.isEmpty) return true;
    final outer = positions.reduce(math.min) + positions.reduce(math.max) - 8;
    if (outer != 0) return outer < 0;
    final balance = positions.fold(0, (s, n) => s + n - 4);
    if (balance != 0) return balance < 0;
    return positions.first < 4;
  }

  void _placeStems(List<(int, int)> tuplets) {
    final divisions = <int, int>{
      for (final (first, last) in tuplets)
        for (var i = first; i <= last; i++) i: first,
    };
    // Plain eighths can share a beam over two quarter beats in simple
    // duple/quadruple meter. Sixteenths retain individual beat boundaries.
    int pair(JianpuGlyph g) => ((g.beat + 1e-8) / 2).floor();
    final subdivided = {
      for (final p in row)
        if (_staffDuration(p.glyph.mark.beats).flags > 1 ||
            p.glyph.tupletStart != null)
          (p.glyph.mark.measure, pair(p.glyph)),
    };
    bool samePulse(JianpuGlyph a, JianpuGlyph b) {
      if (a.beamGroup == b.beamGroup) return true;
      final meter = a.keySignature;
      return meter.denominator == 4 &&
          (meter.numerator == 2 || meter.numerator == 4) &&
          a.mark.beats == .5 &&
          b.mark.beats == .5 &&
          pair(a) == pair(b) &&
          !subdivided.contains((a.mark.measure, pair(a)));
    }

    for (var i = 0; i < row.length;) {
      final first = i++, a = row[first].glyph;
      final duration = _staffDuration(a.mark.beats);
      if (a.positions.isEmpty || duration.base >= 4) continue;
      if (duration.flags > 0) {
        while (i < row.length) {
          final g = row[i].glyph;
          if (g.positions.isEmpty ||
              a.mark.measure != g.mark.measure ||
              divisions[i] != divisions[first] ||
              (divisions[first] == null && !samePulse(a, g)) ||
              _staffDuration(g.mark.beats).flags == 0) {
            break;
          }
          i++;
        }
      }
      final last = i - 1, up = _stemsUp(first, last), dir = up ? -1.0 : 1.0;
      double natural(int j) {
        final g = row[j].glyph, flags = _staffDuration(g.mark.beats).flags;
        return line.staffY(up ? g.positions.last : g.positions.first) +
            dir * (_staffStem + math.max(0, flags - 2) * 4.5);
      }

      final width = row[last].x - row[first].x;
      final slope = width == 0
          ? 0.0
          : (natural(last) - natural(first)).clamp(-5.0, 5.0) / width;
      final base = [
        for (var j = first; j <= last; j++)
          natural(j) - (row[j].x - row[first].x) * slope,
      ].reduce(up ? math.min : math.max);
      final group = <_Stem>[];
      for (var j = first; j <= last; j++) {
        final p = row[j], g = p.glyph;
        final x = p.x - dir * 4.85;
        final stem = _Stem(
          p,
          Offset(x, line.staffY(up ? g.positions.first : g.positions.last)),
          Offset(x, base + (p.x - row[first].x) * slope),
          up,
          _staffDuration(g.mark.beats).flags,
        );
        group.add(stem);
        stems[p] = stem;
        _bounds(stem.tip.dy - 2, stem.tip.dy + 2);
      }
      beams.add(group);
    }
  }

  double _numberTop(PlacedGlyph p) =>
      line.y -
      10 -
      p.glyph.roof -
      (p.glyph.octave > 0 || p.glyph.upperVoices.isNotEmpty ? 3 : 0);

  void _placeTuplet(int first, int last) {
    final notes = row.sublist(first, last + 1);
    final xs = (row[first].x + row[last].x) / 2;
    var above = true, bracket = true;
    double y;
    if (staff) {
      final group = beams
          .where(
            (g) =>
                g.first.note == row[first] &&
                g.last.note == row[last] &&
                g.length == notes.length,
          )
          .firstOrNull;
      bracket = group == null || group.length < 2 || group.first.flags == 0;
      above = group?.first.up ?? _stemsUp(first, last);
      if (!bracket) {
        y = (group.first.tip.dy + group.last.tip.dy) / 2 + (above ? -8.0 : 8.0);
      } else {
        y =
            notes
                .map((p) => _edge(p, above, includeStem: true))
                .reduce(above ? math.min : math.max) +
            (above ? -9.0 : 9.0);
      }
    } else {
      y = notes.map(_numberTop).reduce(math.min) - 8;
    }
    final mark = EngravedTuplet(
      first,
      last,
      Offset(xs, y),
      bracket,
      above,
      row[last].x - row[first].x + 5,
    );
    tuplets.add(mark);
    _bounds(mark.bounds.top, mark.bounds.bottom);
  }

  double _edge(PlacedGlyph note, bool above, {bool includeStem = false}) {
    if (!staff) return _numberTop(note);
    final g = note.glyph;
    var edge = g.positions.isEmpty
        ? line.y + (above ? -7 : 7)
        : line.staffY(above ? g.positions.last : g.positions.first) +
              (above ? -4.1 : 4.1);
    if (above && g.ornament?.kind != null) edge = math.min(edge, line.y - 34);
    final s = stems[note];
    if (includeStem && s != null) {
      if (s.up == above) {
        edge = above
            ? math.min(edge, s.tip.dy - 2)
            : math.max(edge, s.tip.dy + 2);
      }
    }
    return edge;
  }

  void _placeCurve(
    ScoreArc a,
    int first,
    int last,
    bool openStart,
    bool openEnd, {
    bool implicit = false,
  }) {
    final notes = row.sublist(first, last + 1);
    final upStems = notes.where((n) => stems[n]?.up == true).length;
    final downStems = notes.where((n) => stems[n]?.up == false).length;
    var above =
        line.curveSides[a] ??
        (!staff ||
            (upStems == downStems
                ? !_stemsUp(first, last)
                : downStems > upStems));
    final aNote = row[first], bNote = row[last];
    final inset = staff ? 2.4 : 1.2;
    final x0 = openStart
        ? (implicit ? aNote.x - 16 : aNote.bounds.left - 1)
        : aNote.x + inset;
    final x1 = openEnd ? bNote.bounds.right - 3 : bNote.x - inset;
    final width = x1 - x0;
    if (width < 3) return;
    if (upStems > 0 &&
        downStems > 0 &&
        line.curveSides[a] == null &&
        last - first > 1) {
      double clearance(bool side) {
        final dir = side ? -1.0 : 1.0;
        final left = _edge(aNote, side) + dir * 3,
            right = _edge(bNote, side) + dir * 3;
        var rise = 0.0;
        for (var i = first + 1; i < last; i++) {
          final t = (row[i].x - x0) / width;
          if (t <= .08 || t >= .92) continue;
          final edge = _edge(row[i], side, includeStem: true) + dir * 3;
          rise = math.max(
            rise,
            dir * (edge - left - (right - left) * t) / (4 * t * (1 - t)),
          );
        }
        return rise;
      }

      final usual = clearance(above);
      if (usual > 2.5 * _staffGap && clearance(!above) + _staffGap < usual) {
        above = !above;
      }
    }
    final sign = above ? -1.0 : 1.0;
    double endpoint(PlacedGlyph p) {
      final pos = p.glyph.positions;
      final gap = !staff
          ? 2.8
          : pos.isNotEmpty && (above ? pos.last : pos.first).isEven
          ? 2.0
          : 3.6;
      return _edge(p, above) + sign * gap;
    }

    var y0 = endpoint(aNote), y1 = endpoint(bNote);
    final tie = a.kind == ArcKind.tie;
    var lift = tie
        ? (.075 * width).clamp(2.5, 7.0)
        : ((staff ? .13 : .16) * width).clamp(3.2, staff ? 11.0 : 12.0);
    if (openStart) y0 += sign * lift * .65;
    if (openEnd) y1 += sign * lift * .65;
    if (openStart || openEnd) lift *= .72;
    void clear(double x, double edge) {
      final t = (x - x0) / width;
      if (t <= .08 || t >= .92) return;
      final target = sign * (edge - (y0 + (y1 - y0) * t));
      lift = math.max(lift, target / (4 * t * (1 - t)));
    }

    for (var j = first + 1; j < last; j++) {
      clear(row[j].x, _edge(row[j], above, includeStem: true) + sign * 3);
    }
    // The number and its bracket are physical obstacles, including when a
    // numbered-notation slur and a complete tuplet have the same endpoints.
    for (final t in tuplets) {
      if (t.last < first || t.first > last || t.above != above) continue;
      final outer = (above ? t.bounds.top : t.bounds.bottom) + sign * 2.2;
      if (t.bracket) {
        if (t.bounds.left < x0 + 4 && t.bounds.right > x0) {
          y0 = above ? math.min(y0, outer) : math.max(y0, outer);
        }
        if (t.bounds.right > x1 - 4 && t.bounds.left < x1) {
          y1 = above ? math.min(y1, outer) : math.max(y1, outer);
        }
      }
      for (final x in [t.bounds.left + 1, t.center.dx, t.bounds.right - 1]) {
        clear(x, outer);
      }
    }
    for (final inner in curves) {
      if ((inner.lift < 0) != above ||
          inner.end.dx <= x0 ||
          inner.start.dx >= x1) {
        continue;
      }
      for (var k = 0; k <= 4; k++) {
        final x = inner.start.dx + (inner.end.dx - inner.start.dx) * k / 4;
        clear(x, inner.ordinate(x) + sign * 3.3);
      }
    }
    final curve = EngravedCurve(
      a,
      Offset(x0, y0),
      Offset(x1, y1),
      sign * lift,
      tie ? 1.2 : 1.65,
      openStart,
      openEnd,
      flatCap: tie && !staff,
    );
    curves.add(curve);
    final b = curve.path.getBounds();
    _bounds(b.top, b.bottom);
  }

  void paint(Canvas canvas) {
    final pen = Paint()..color = ink;
    for (final t in tuplets) {
      final x = t.center.dx, y = t.center.dy;
      if (t.bracket) {
        final left = x - t.width / 2, right = x + t.width / 2;
        final end = y + (t.above ? 3.2 : -3.2);
        final bracket = Path()
          ..moveTo(left, end)
          ..lineTo(left, y)
          ..lineTo(x - 6, y)
          ..moveTo(x + 6, y)
          ..lineTo(right, y)
          ..lineTo(right, end);
        canvas.drawPath(
          bracket,
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = .8,
        );
      }
      _musicSymbol(canvas, 0xe883, x, y + 4.0, ink, size: 23, center: true);
    }
    for (final curve in curves) {
      canvas.drawPath(curve.path, pen);
    }
  }
}
