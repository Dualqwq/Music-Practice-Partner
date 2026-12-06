part of 'reader.dart';

// Bows, hairpins and ties may have a stroke only one pixel wide in a phone
// photograph. Measure contrast against the surrounding paper, then analyze a
// straightened strip at 24 samples per printed digit height.
const double _arcUnit = 24;
const int _arcStripHeight = 54;

class _ArcAnchor {
  const _ArcAnchor(this.event, this.x, this.top, this.width, this.height);
  final int event;
  final double x, top, width, height;
}

double _arcQuantile(List<num> values, double p, [int start = 0, int? end]) {
  final sorted = values.sublist(start, end)..sort();
  final t = (sorted.length - 1) * p, i = t.floor();
  if (i + 1 == sorted.length) return sorted[i].toDouble();
  return sorted[i] + (t - i) * (sorted[i + 1] - sorted[i]);
}

/// Only the source region around the current printed row needs integral images.
class _ArcPaper {
  _ArcPaper(this.gray, this.width, this.top, this.bottom, this.radius)
    : sum = Float64List((width + 1) * (bottom - top + 1)),
      squares = Float64List((width + 1) * (bottom - top + 1)) {
    final stride = width + 1;
    for (var y = top; y < bottom; y++) {
      var light = 0, power = 0;
      final prev = (y - top) * stride;
      for (var x = 0; x < width; x++) {
        final sample = gray[y * width + x];
        light += sample;
        power += sample * sample;
        sum[prev + stride + x + 1] = sum[prev + x + 1] + light;
        squares[prev + stride + x + 1] = squares[prev + x + 1] + power;
      }
    }
  }
  final Uint8List gray;
  final int width, top, bottom, radius;
  final Float64List sum, squares;

  double _contrast(int x, int y) {
    final left = math.max(0, x - radius),
        right = math.min(width, x + radius + 1);
    final a = math.max(top, y - radius), b = math.min(bottom, y + radius + 1);
    final lo = (a - top) * (width + 1), hi = (b - top) * (width + 1);
    final area = (b - a) * (right - left);
    final mean =
        (sum[hi + right] - sum[hi + left] - sum[lo + right] + sum[lo + left]) /
        area;
    final power =
        (squares[hi + right] -
            squares[hi + left] -
            squares[lo + right] +
            squares[lo + left]) /
        area;
    final deviation = math.sqrt(math.max(0, power - mean * mean));
    return (mean - gray[y * width + x]) / math.max(2.5, deviation);
  }

  double sample(double x, double y) {
    x = x.clamp(0.0, width - 1.0);
    y = y.clamp(top.toDouble(), bottom - 1.0);
    final x0 = x.floor(), y0 = y.floor();
    final x1 = math.min(width - 1, x0 + 1), y1 = math.min(bottom - 1, y0 + 1);
    final dx = x - x0, dy = y - y0;
    final upper = _contrast(x0, y0) * (1 - dx) + _contrast(x1, y0) * dx;
    final lower = _contrast(x0, y1) * (1 - dx) + _contrast(x1, y1) * dx;
    return upper * (1 - dy) + lower * dy;
  }
}

List<ScoreArc> _detectPhotoArcs(
  Uint8List gray,
  int w,
  int h,
  ScoreDraft draft,
) {
  final tokens = scoreTokens(draft.text);
  if (tokens.length != draft.noteBounds.length ||
      tokens.length < 2 ||
      w < 2 ||
      h < 2 ||
      gray.length != w * h) {
    return [];
  }
  final anchors = <_ArcAnchor>[];
  for (var i = 0; i < draft.noteBounds.length; i++) {
    final rect = draft.noteBounds[i];
    if (!rect.isFinite || rect.isEmpty) continue;
    final left = rect.left.clamp(0.0, 1.0), right = rect.right.clamp(0.0, 1.0);
    final top = rect.top.clamp(0.0, 1.0), bottom = rect.bottom.clamp(0.0, 1.0);
    if (right <= left || bottom <= top) continue;
    anchors.add(
      _ArcAnchor(
        i,
        (left + right) * .5 * w,
        top * h,
        (right - left) * w,
        (bottom - top) * h,
      ),
    );
  }
  if (anchors.length < 2) return [];
  final height = _arcQuantile(anchors.map((a) => a.height).toList(), .5);
  if (height < 3) return [];
  final pitch = <int?>[], degrees = <String>[];
  final cache = <String, int?>{};
  final plain = RegExp(r'^([#b♯♭]?[1-7]|[A-Ga-g][#b♯♭]?)');
  for (final match in tokens) {
    final spelling = match[0]!;
    pitch.add(
      cache.putIfAbsent(spelling, () {
        try {
          final notes = Score.parse(spelling, tonic: 60).notes;
          return notes.length == 1 ? notes.first.midi : null;
        } on FormatException {
          return null;
        }
      }),
    );
    degrees.add(plain.firstMatch(spelling)?[1] ?? '');
  }
  final arcs = <ScoreArc>[];
  var row = <_ArcAnchor>[];
  for (final a in anchors) {
    if (row.isNotEmpty) {
      final prev = row.last;
      final left = a.x - a.width / 2, prevLeft = prev.x - prev.width / 2;
      final baselineJump = (a.top + a.height / 2 - prev.top - prev.height / 2)
          .abs();
      if (left + height < prevLeft || baselineJump > 2 * height) {
        _inspectArcRow(gray, w, h, row, height, pitch, degrees, arcs);
        row = [];
      }
    }
    row.add(a);
  }
  _inspectArcRow(gray, w, h, row, height, pitch, degrees, arcs);
  arcs.sort(
    (a, b) => a.first == b.first
        ? a.last.compareTo(b.last)
        : a.first.compareTo(b.first),
  );
  return _distinctPrintedArcs(arcs);
}

void _inspectArcRow(
  Uint8List gray,
  int w,
  int h,
  List<_ArcAnchor> row,
  double pageHeight,
  List<int?> pitches,
  List<String> degrees,
  List<ScoreArc> arcs,
) {
  if (row.length < 2) return;
  final unit = _arcQuantile(row.map((n) => n.height).toList(), .5);
  if (unit < 3) return;
  final notes = <_ArcAnchor>[];
  for (final n in row) {
    // Wide identical boxes belong to expanded whole-bar rests.
    if (n.width < 2 * unit && (notes.isEmpty || n.x > notes.last.x)) {
      notes.add(n);
    }
  }
  if (notes.length < 2) return;
  final step = unit / _arcUnit;
  final left = (notes.first.x - 2 * unit).round();
  final right = (notes.last.x + 2 * unit).round();
  final columns = ((right - left) / step).ceil();
  if (columns < 2 || columns > 20000) return;
  final radius = math.max(1, (pageHeight * 1.25).round());
  final tops = notes.map((a) => a.top);
  final top = (tops.reduce(math.min) - step * _arcStripHeight - radius - 2)
      .floor()
      .clamp(0, h - 1);
  final bottom = (tops.reduce(math.max) + radius + 3).ceil().clamp(top + 1, h);
  final paper = _ArcPaper(gray, w, top, bottom, radius);
  final mask = Uint8List(columns * _arcStripHeight);
  final centers = [for (final n in notes) (n.x - left) / step];
  var next = 1;
  for (var x = 0; x < columns; x++) {
    final px = left + step * x;
    while (next < notes.length - 1 && px > notes[next].x) {
      next++;
    }
    final a = notes[next - 1], b = notes[next];
    final fraction = ((px - a.x) / (b.x - a.x)).clamp(0.0, 1.0);
    final base = a.top + (b.top - a.top) * fraction;
    for (var y = 0; y < _arcStripHeight; y++) {
      final py = base + (y - _arcStripHeight) * step;
      if (paper.sample(px, py) > .60) mask[y * columns + x] = 1;
    }
  }
  // Close one- or two-sample horizontal gaps in a pale continuous stroke.
  for (var y = 0; y < _arcStripHeight; y++) {
    var previous = -4;
    for (var x = 0; x < columns; x++) {
      final i = y * columns + x;
      if (mask[i] == 0) continue;
      if (x - previous <= 3) {
        for (var gap = previous + 1; gap < x; gap++) {
          mask[y * columns + gap] = 1;
        }
      }
      previous = x;
    }
  }
  final seen = Uint8List.fromList(mask);
  final queue = Int32List(mask.length);
  final pairs = <(int, int)>{};
  for (var i = 0; i < mask.length; i++) {
    if (seen[i] == 0) continue;
    seen[i] = 0;
    var count = 1, x0 = columns, x1 = -1, y0 = _arcStripHeight, y1 = -1;
    queue[0] = i;
    for (var j = 0; j < count; j++) {
      final p = queue[j], y = p ~/ columns, x = p % columns;
      x0 = math.min(x, x0);
      x1 = math.max(x, x1);
      y0 = math.min(y, y0);
      y1 = math.max(y, y1);
      for (
        var yy = math.max(0, y - 1);
        yy <= math.min(_arcStripHeight - 1, y + 1);
        yy++
      ) {
        for (
          var xx = math.max(0, x - 1);
          xx <= math.min(columns - 1, x + 1);
          xx++
        ) {
          final pos = yy * columns + xx;
          if (seen[pos] == 0) continue;
          seen[pos] = 0;
          queue[count++] = pos;
        }
      }
    }
    final width = x1 - x0 + 1, clearance = _arcStripHeight - 1 - y1;
    if (width < .7 * _arcUnit ||
        width > 35 * _arcUnit ||
        y1 - y0 + 1 >= 1.4 * _arcUnit ||
        clearance >= .9 * _arcUnit) {
      continue;
    }
    int nearest(int x) {
      var best = 0;
      for (var k = 1; k < centers.length; k++) {
        if ((centers[k] - x).abs() < (centers[best] - x).abs()) best = k;
      }
      return best;
    }

    final li = nearest(x0), ri = nearest(x1);
    if (li >= ri ||
        (x0 - centers[li]).abs() >= .55 * _arcUnit ||
        (x1 - centers[ri]).abs() >= .55 * _arcUnit) {
      continue;
    }
    final first = notes[li].event, last = notes[ri].event;
    final startPitch = pitches[first], endPitch = pitches[last];
    if (startPitch == null ||
        endPitch == null ||
        pairs.contains((first, last))) {
      continue;
    }
    final upper = List<int>.filled(width, _arcStripHeight);
    final lower = List<int>.filled(width, -1);
    final thickness = List<int>.filled(width, 0),
        runs = List<int>.filled(width, 0);
    for (var j = 0; j < count; j++) {
      final pos = queue[j], x = pos % columns - x0, y = pos ~/ columns;
      upper[x] = math.min(y, upper[x]);
      lower[x] = math.max(y, lower[x]);
      thickness[x]++;
      if (y == 0 || mask[pos - columns] == 0) runs[x]++;
    }
    final profile = _arcProfile(upper, lower, thickness, runs, clearance);
    if (!profile.curved) continue;
    // A flat cap with two downturned ends independently supports a tie when
    // a faint octave dot on one of two adjacent equal degrees went unread.
    final adjacent = last == first + 1;
    final tied =
        adjacent &&
        (startPitch == endPitch ||
            (profile.flatCap &&
                degrees[first].isNotEmpty &&
                degrees[first] == degrees[last] &&
                (startPitch - endPitch).abs() % 12 == 0));
    pairs.add((first, last));
    arcs.add(ScoreArc(first, last, tied ? ArcKind.tie : ArcKind.slur));
  }
}

({bool curved, bool flatCap}) _arcProfile(
  List<int> upper,
  List<int> lower,
  List<int> thickness,
  List<int> runs,
  int clearance,
) {
  final width = upper.length;
  final stroke = _arcQuantile(thickness, .5);
  if (stroke >= .27 * _arcUnit) return (curved: false, flatCap: false);
  var changes = 0;
  for (var i = 1; i < width; i++) {
    changes += (upper[i] - upper[i - 1]).abs();
  }
  if (changes / (width - 1) >= .85) return (curved: false, flatCap: false);
  final deepEnd = thickness.skip((.8 * width).floor()).reduce(math.max);
  final split = runs.where((n) => n > 1).length / width;
  // An isolated arrowhead fattens at the tip. A slur can share its endpoint
  // with a shorter glide: their two separate strokes survive in the interior.
  if (clearance > 1.3 && deepEnd >= math.max(8.5, stroke * 2) && split < .125) {
    return (curved: false, flatCap: false);
  }
  double middle(List<num> a, double begin, double end) {
    final start = (width * begin).floor();
    return _arcQuantile(
      a,
      .5,
      start,
      math.max(start + 1, (width * end).floor()),
    );
  }

  double flatness(List<int> path) {
    final marks = [
      for (final t in const [.24, .37, .50, .63, .76])
        middle(path, t - .045, t + .045),
    ];
    var deviation = 0.0;
    for (var i = 1; i < 4; i++) {
      final expected = (marks.first * (4 - i) + marks.last * i) / 4;
      deviation = math.max(deviation, (marks[i] - expected).abs());
    }
    return deviation;
  }

  final mid = middle(upper, .35, .65), lowMid = middle(lower, .35, .65);
  final edge = math.max(1, (.045 * width).ceil());
  final a = _arcQuantile(upper, .5, 0, edge),
      b = _arcQuantile(upper, .5, width - edge);
  final lift = [
    for (var x = 0; x < width; x++) a + (b - a) * x / (width - 1) - upper[x],
  ];
  final rounded = math.min(a, b) - mid >= 1 && middle(lift, .25, .75) >= 1.8;
  final below =
      math.min(
        _arcQuantile(lower, .5, 0, edge),
        _arcQuantile(lower, .5, width - edge),
      ) -
      lowMid;
  final reach = math.max(
    2,
    math.min((.22 * width).ceil(), (.62 * _arcUnit).round()),
  );
  final hooks =
      math.min(
        _arcQuantile(lower, .87, 0, reach),
        _arcQuantile(lower, .87, width - reach),
      ) -
      lowMid;
  final plateau = math.min(flatness(upper), flatness(lower));
  return (
    curved: rounded || below >= 2.5 || (hooks >= 3.5 && plateau <= 2),
    flatCap: hooks >= 3.5 && plateau <= 1.25,
  );
}
