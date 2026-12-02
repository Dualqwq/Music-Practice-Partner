part of 'reader.dart';

class _Stencil {
  _Stencil(List r)
    : glyph = r[0].toString(),
      aspect = (r[1] as num).toDouble(),
      bits = Uint8List.fromList(
        (r[2] as String).codeUnits.map((n) => n - 48).toList(),
      );
  final String glyph;
  final double aspect;
  final Uint8List bits;
  late final int area = bits.fold(0, (a, b) => a + b);
}

void _classify(_Box b, Uint8List ink, int w, List<_Stencil> templates) {
  final sample = Uint8List(384);
  var area = 0;
  for (var k = 0; k < 384; k++) {
    final px = b.x + ((k % 16 + .5) * b.w / 16).floor(),
        py = b.y + ((k ~/ 16 + .5) * b.h / 24).floor();
    area += sample[k] = ink[py * w + px];
  }
  for (final ref in templates) {
    final penalty = .085 * math.log(b.w / b.h / ref.aspect).abs();
    var common = 0;
    for (var i = 0; i < 384; i++) {
      common += ref.bits[i] & sample[i];
    }
    final score = common / math.max(1, area + ref.area - common) - penalty;
    if (score > b.score) {
      b.score = score;
      b.glyph = ref.glyph;
    }
  }
}

// Count enclosed regions in the original count glyph. This distinguishes a
// bold, blurred 3 from an 8 after both acquire similar normalized stencils.
int _digitHoles(_Box b, Uint8List ink, int stride) {
  final w = b.w + 2, h = b.h + 2;
  final occupied = Uint8List(w * h);
  for (var y = 0; y < b.h; y++) {
    for (var x = 0; x < b.w; x++) {
      occupied[(y + 1) * w + x + 1] = ink[(b.y + y) * stride + b.x + x];
    }
  }
  var holes = 0;
  for (var i = 0; i < occupied.length; i++) {
    if (occupied[i] != 0) continue;
    final queue = [i];
    occupied[i] = 1;
    for (var head = 0; head < queue.length; head++) {
      final p = queue[head], x = p % w;
      for (final n in [
        if (x > 0) p - 1,
        if (x + 1 < w) p + 1,
        if (p >= w) p - w,
        if (p + w < occupied.length) p + w,
      ]) {
        if (occupied[n] == 0) {
          occupied[n] = 1;
          queue.add(n);
        }
      }
    }
    if (i != 0 && queue.length >= math.max(2, b.w * b.h * .0075)) holes++;
  }
  return holes;
}

bool _isBar(_Box b, double u) =>
    b.h > 1.32 * u &&
    b.h < 2.85 * u &&
    b.w <= b.h * .18 &&
    b.area > b.h * .75 &&
    b.area / (b.w * b.h) > .24;
bool _isDash(_Box b, double u) =>
    b.w > u * .38 && b.w < u * 1.65 && b.h <= u * .32 && b.w > b.h * 2.6;

class _MusicRow {
  _MusicRow(this.intercept, this.slope, this.bars);
  final double intercept, slope;
  final List<_Box> bars;
  late List<double> centers;
  late double unit;
  double at(double x, int w) {
    final p = (x / w * centers.length - .5).clamp(0.0, centers.length - 1.0);
    final i = p.floor(), j = math.min(i + 1, centers.length - 1);
    return centers[i] + (p - i) * (centers[j] - centers[i]);
  }
}

List<_MusicRow> _findRows(List<_Box> boxes, double u, int w, int h) {
  final bars = boxes
      .where((b) => b.x > w * .025 && b.right < w * .995 && _isBar(b, u))
      .toList();
  final result = <_MusicRow>[];
  while (bars.length >= 3) {
    List<_Box> best = [];
    double bestScore = 0, intercept = 0, slope = 0;
    for (var i = 0; i < bars.length; i++) {
      final a = bars[i];
      for (var j = i + 1; j < bars.length; j++) {
        final b = bars[j];
        if ((a.cx - b.cx).abs() < w * .23) continue;
        final s = (a.cy - b.cy) / (a.cx - b.cx);
        if (s.abs() > .19) continue;
        final c = a.cy - s * (a.cx - w / 2);
        final members =
            bars
                .where((p) => (p.cy - c - s * (p.cx - w / 2)).abs() < u * .66)
                .toList()
              ..sort((a, b) => a.x - b.x);
        if (members.length < 3 ||
            members.last.cx - members.first.cx < w * .30) {
          continue;
        }
        var strength = 0.0;
        var last = -w.toDouble();
        for (final p in members) {
          if (p.cx - last > u * .65) {
            strength += 1 - (p.cy - c - s * (p.cx - w / 2)).abs() / (2 * u);
          }
          last = p.cx;
        }
        if (strength > bestScore) {
          bestScore = strength;
          best = members;
          intercept = c;
          slope = s;
        }
      }
    }
    if (bestScore < 2.5) break;
    result.add(_MusicRow(intercept, slope, best));
    bars.removeWhere(
      (p) => (p.cy - intercept - slope * (p.cx - w / 2)).abs() < u * 1.6,
    );
  }
  return result..sort((a, b) => a.intercept.compareTo(b.intercept));
}

void _trace(
  _MusicRow row,
  List<_Box> digits,
  List<_Box> shapes,
  int w,
  double u,
  bool extensionLayout,
) {
  double baseline(double x) => row.intercept + row.slope * (x - w / 2);
  final near = digits
      .where((b) => (b.cy - baseline(b.cx)).abs() < u * 3.9 && b.score > .47)
      .toList();
  final heights =
      near
          .where((b) => (b.cy - baseline(b.cx)).abs() < .65 * u)
          .map((b) => b.h)
          .toList()
        ..sort();
  row.unit = heights.length >= 3 ? heights[heights.length ~/ 2].toDouble() : u;
  final sparse = extensionLayout && heights.length < w / u * .32;
  const columns = 18;
  final spread = (u * 4).ceil(), size = 2 * spread + 1;
  final back = List.generate(columns, (_) => Int16List(size));
  var previous = Float64List(size);
  final dashes = shapes
      .where((p) => _isDash(p, u) && (p.cy - baseline(p.cx)).abs() < 4 * u)
      .toList();
  final clues = <(_Box, double)>[
    for (final b in near) (b, b.score * 2.6),
    for (final b in dashes)
      (
        b,
        sparse &&
                b.w > u * .55 &&
                b.area / (b.w * b.h) > .48 &&
                dashes.any((other) {
                  final dx = (b.cx - other.cx).abs();
                  return dx > u * .63 &&
                      dx < u * 1.70 &&
                      (b.cy - other.cy).abs() < u * .24 &&
                      other.w / b.w > .65 &&
                      other.w / b.w < 1.55;
                })
            ? 5.0
            : .95,
      ),
    for (final b in row.bars) (b, 2.2),
  ];
  for (var i = 0; i < columns; i++) {
    final x = (i + .5) * w / columns;
    final cur = Float64List(size);
    for (var k = 0; k < size; k++) {
      final offset = k - spread;
      var strength = -.010 * offset.abs();
      for (final (b, weight) in clues) {
        final dx = (b.cx - x).abs() / (w / columns);
        if (dx > 1.0) continue;
        final dy = (b.cy - baseline(b.cx) - offset).abs() / (u * .40);
        if (dy < 1) strength += weight * (1 - dx * .66) * (1 - dy);
      }
      if (i != 0) {
        var best = -double.infinity, bestIndex = k;
        final reach = (u * (sparse ? .95 : .63)).round();
        for (
          var p = math.max(0, k - reach);
          p <= math.min(size - 1, k + reach);
          p++
        ) {
          final diff = (p - k).abs();
          final v =
              previous[p] -
              (sparse ? .040 : .065) * diff -
              (sparse ? .002 : .006) * diff * diff;
          if (v > best) {
            best = v;
            bestIndex = p;
          }
        }
        back[i][k] = bestIndex;
        strength += best;
      }
      cur[k] = strength;
    }
    previous = cur;
  }
  var k = previous.indexOf(previous.reduce(math.max));
  row.centers = List.filled(columns, 0);
  for (var i = columns - 1; i >= 0; i--) {
    row.centers[i] = baseline((i + .5) * w / columns) + k - spread;
    k = back[i][k];
  }
}

ScoreDraft? _photoDraft(
  Uint8List gray,
  int w,
  int h,
  List refs, {
  bool extensionLayout = false,
}) {
  if (w < 500 || h < 400) return null;
  final stride = w + 1,
      sum = Int32List(stride * (h + 1)),
      sq = Float64List(stride * (h + 1));
  for (var y = 0; y < h; y++) {
    var a = 0, b = 0;
    for (var x = 0; x < w; x++) {
      final v = gray[y * w + x];
      a += v;
      b += v * v;
      final i = (y + 1) * stride + x + 1;
      sum[i] = sum[i - stride] + a;
      sq[i] = sq[i - stride] + b;
    }
  }
  final ink = Uint8List(w * h),
      detail = Uint8List(w * h),
      radius = math.max(12, w ~/ 58);
  final contrast = Float32List(w * h);
  final cell = math.max(10, w ~/ 79),
      columns = (w + cell - 1) ~/ cell,
      blocks = Float32List(columns * ((h + cell - 1) ~/ cell));
  for (var y = 0; y < h; y++) {
    final t = math.max(0, y - radius), d = math.min(h, y + radius + 1);
    for (var x = 0; x < w; x++) {
      final l = math.max(0, x - radius),
          r = math.min(w, x + radius + 1),
          n = (r - l) * (d - t);
      final a = t * stride + l,
          b = t * stride + r,
          c = d * stride + l,
          e = d * stride + r;
      final mean = (sum[e] + sum[a] - sum[b] - sum[c]) / n;
      final dev = math.sqrt(
        math.max(0, (sq[e] + sq[a] - sq[b] - sq[c]) / n - mean * mean),
      );
      final delta = mean - gray[y * w + x];
      contrast[y * w + x] = delta;
      final at = (y ~/ cell) * columns + x ~/ cell;
      blocks[at] = math.max(blocks[at], delta);
      if (delta > math.max(1.4, dev * .30)) ink[y * w + x] = 1;
    }
  }
  for (var y = 0; y < h; y++) {
    final by = (y + .5) / cell - .5, iy = by.floor(), fy = by - iy;
    for (var x = 0; x < w; x++) {
      if (ink[y * w + x] == 0) continue;
      final bx = (x + .5) / cell - .5, ix = bx.floor(), fx = bx - ix;
      double peak(int dx, int dy) =>
          blocks[(iy + dy).clamp(0, blocks.length ~/ columns - 1) * columns +
              (ix + dx).clamp(0, columns - 1)];
      final dark =
          (1 - fy) * ((1 - fx) * peak(0, 0) + fx * peak(1, 0)) +
          fy * ((1 - fx) * peak(0, 1) + fx * peak(1, 1));
      if (contrast[y * w + x] >= dark * .47) detail[y * w + x] = 1;
      if (contrast[y * w + x] < dark * .27) ink[y * w + x] = 0;
    }
  }
  final shapes = _components(ink, w, h);
  final templates = refs
      .where((r) => r.length < 4 || (r[3] != 'clean' && r[3] != 'rest-count'))
      .map((r) => _Stencil(r as List))
      .toList();
  final numerals = templates
      .where((r) => int.tryParse(r.glyph) != null)
      .toList();
  final countTemplates = [
    ...numerals,
    for (final ref in refs)
      if (ref.length > 3 && ref[3] == 'rest-count') _Stencil(ref as List),
  ];
  final digits = <_Box>[];
  final maxHeight = math.min(120, w ~/ 20), votes = Float64List(maxHeight + 10);
  for (final b in shapes) {
    if (b.h < math.max(7, w ~/ 160) ||
        b.h > maxHeight ||
        b.w < 2 ||
        b.w / b.h < .115 ||
        b.w / b.h > 1.22 ||
        b.area < 10 ||
        b.area / (b.w * b.h) > .95) {
      continue;
    }
    _classify(b, ink, w, numerals);
    if (b.score < .41) continue;
    digits.add(b);
    final weight =
        b.score * b.score * math.pow(math.min(1, b.h / (w * .015)), 2);
    for (var i = -3; i <= 3; i++) {
      votes[b.h + i] += weight * (4 - i.abs());
    }
  }
  final u = votes.indexOf(votes.reduce(math.max)).toDouble();
  if (u < 7) return null;
  final rows = _findRows(shapes, u, w, h);
  if (rows.length < 2) return null;
  final nearSize = digits
      .where((b) => b.h >= u * .65 && b.h < u * 1.45)
      .toList();
  final details = _components(detail, w, h);
  final allBounds = <ui.Rect>[], review = <int, String>{}, lines = <String>[];
  String? key =
      _photoKey(shapes, ink, w, h, u, rows.first.intercept, templates) ??
      _photoKey(details, detail, w, h, u, rows.first.intercept, templates);
  for (final row in rows) {
    _trace(row, nearSize, shapes, w, u, extensionLayout);
  }
  final leftMargin = _margin(rows, nearSize, w, u, true);
  final rightMargin = _margin(rows, nearSize, w, u, false);
  for (final row in rows) {
    final unit = row.unit;
    final centers = List<int>.generate(
      w,
      (x) => row.at(x.toDouble(), w).round().clamp(1, h - 2),
    );
    final left = math.max(w * .018, leftMargin(row) - u * 1.3),
        right = math.min(w * .991, rightMargin(row) + u * 1.60);
    final horizontal = shapes
        .where(
          (b) =>
              b.w > 3.0 * unit &&
              b.w > b.h * 3.3 &&
              b.h > unit * .43 &&
              b.h < unit * 1.75 &&
              (b.cy - row.at(b.cx, w)).abs() < unit * .46 &&
              b.area > b.w * unit * .115,
        )
        .toList();
    final rests = <(_Box, int)>[];
    for (final bar in horizontal) {
      final numeralsAbove = <_Box>[];
      for (final shape in shapes) {
        if (shape.h < unit * .48 ||
            shape.h > unit * 1.35 ||
            shape.w < unit * .12 ||
            shape.w > unit * 1.2 ||
            (shape.cx - bar.cx).abs() > unit * 1.65 ||
            bar.cy - shape.cy < unit * .60 ||
            bar.cy - shape.cy > unit * 2.3) {
          continue;
        }
        final digit = _Box(shape.x, shape.y)
          ..right = shape.right
          ..bottom = shape.bottom
          ..area = shape.area;
        _classify(digit, ink, w, countTemplates);
        if ((digit.glyph == '8' || digit.glyph == '9') &&
            _digitHoles(digit, ink, w) < (digit.glyph == '8' ? 2 : 1)) {
          digit.score = 0;
          _classify(digit, ink, w, numerals);
        }
        if (digit.score > .43) numeralsAbove.add(digit);
      }
      if (numeralsAbove.isEmpty) continue;
      final center = numeralsAbove.reduce(
        (a, b) => (a.cx - bar.cx).abs() < (b.cx - bar.cx).abs() ? a : b,
      );
      final label =
          numeralsAbove
              .where((d) => (d.cy - center.cy).abs() < unit * .22)
              .toList()
            ..sort((a, b) => a.x.compareTo(b.x));
      var first = label.indexOf(center), last = first;
      while (first > 0 &&
          label[first].x - label[first - 1].right < unit * .50) {
        first--;
      }
      while (last + 1 < label.length &&
          label[last + 1].x - label[last].right < unit * .50) {
        last++;
      }
      if (last - first > 2) continue;
      final value = int.tryParse(
        label.getRange(first, last + 1).map((d) => d.glyph).join(),
      );
      if (value != null && value > 0) rests.add((bar, value));
    }
    final anchors = <(_Box, String, bool)>[];
    final support = shapes
        .where(
          (b) =>
              b.cx >= left &&
              b.cx < right &&
              (b.cy - row.at(b.cx, w)).abs() < unit * .65,
        )
        .toList();
    for (final b in support) {
      if (_isBar(b, unit) || (_isBar(b, u) && row.bars.contains(b))) {
        anchors.add((b, '|', false));
      }
    }
    // A barline under a tie frequently forms a single connected component with
    // the tie. Scan the vertical stroke independently of component boundaries.
    for (var xx = left.ceil(); xx < right.floor(); xx++) {
      final yc = centers[xx], hh = (.82 * unit).round();
      var hits = 0;
      for (var yy = yc - hh; yy <= yc + hh; yy++) {
        if (yy >= 0 &&
            yy < h &&
            (ink[yy * w + xx] != 0 ||
                ink[yy * w + xx - 1] != 0 ||
                ink[yy * w + xx + 1] != 0)) {
          hits++;
        }
      }
      if (hits < 1.85 * hh ||
          anchors.any((a) => (a.$1.cx - xx).abs() < unit * .25)) {
        continue;
      }
      final stub = _Box(xx - 1, yc - hh)
        ..right = xx + 1
        ..bottom = yc + hh;
      anchors.add((stub, '|', false));
    }
    for (final (bar, count) in rests) {
      anchors.add((bar, 'rest$count', false));
    }
    for (final b in nearSize) {
      if (b.cx < left ||
          b.cx > right ||
          b.h < unit * .72 ||
          b.h > unit * 1.21 ||
          b.score < .50 ||
          (b.cy - row.at(b.cx, w)).abs() > unit * .32) {
        continue;
      }
      if (rests.any((r) => b.cx >= r.$1.x && b.cx <= r.$1.right) ||
          anchors.any(
            (r) => r.$2 == '|' && (r.$1.cx - b.cx).abs() < unit * .31,
          )) {
        continue;
      }
      anchors.add((b, b.glyph, b.score < .58));
    }
    final dashes = extensionLayout
        ? shapes
              .where(
                (b) =>
                    _isDash(b, unit) &&
                    b.w > unit * .52 &&
                    b.cx > left &&
                    b.cx < right &&
                    (b.cy - row.at(b.cx, w)).abs() < unit * 1.95 &&
                    !rests.any((r) => b.cx >= r.$1.x && b.cx <= r.$1.right) &&
                    !anchors.any(
                      (a) =>
                          int.tryParse(a.$2) != null &&
                          (a.$1.cx - b.cx).abs() < unit * .60 &&
                          (a.$1.cy - b.cy).abs() < unit,
                    ),
              )
              .toList()
        : <_Box>[];
    if (extensionLayout) {
      // An angled extension can disappear into paper texture in the low-contrast
      // mask. Retain its independent high-contrast core for the local baseline.
      for (final b in details) {
        if (b.cx <= left ||
            b.cx >= right ||
            b.w < unit * .51 ||
            b.w > unit * 1.35 ||
            b.h > unit * .42 ||
            b.w < b.h * 2.1 ||
            b.area < b.w * b.h * .42 ||
            (b.cy - row.at(b.cx, w)).abs() > unit * 2.2 ||
            rests.any((r) => b.cx >= r.$1.x && b.cx <= r.$1.right) ||
            anchors.any(
              (a) =>
                  int.tryParse(a.$2) != null &&
                  (a.$1.cx - b.cx).abs() < unit * .60 &&
                  (a.$1.cy - b.cy).abs() < unit,
            ) ||
            dashes.any(
              (d) =>
                  (d.cx - b.cx).abs() < unit * .30 &&
                  (d.cy - b.cy).abs() < unit * .24,
            )) {
          continue;
        }
        dashes.add(b);
      }
    }
    dashes.sort((a, b) => a.x - b.x);
    final held = <_Box>[];
    for (var i = 0; i < dashes.length; i++) {
      final first = dashes[i], chain = [first];
      for (var j = i + 1; j < dashes.length; j++) {
        final next = dashes[j], prev = chain.last, dx = next.cx - prev.cx;
        if (dx > unit * 1.72) break;
        if (dx < unit * .67 ||
            (prev.cy - next.cy).abs() > unit * .28 ||
            next.w / prev.w < .65 ||
            next.w / prev.w > 1.55) {
          continue;
        }
        chain.add(next);
      }
      if (chain.length < 2 || held.contains(first)) continue;
      // Printed extension strokes sit on the same local baseline as the note.
      // Use them as optical anchors where slurs join the barline or lighting fades.
      if ((row.at(first.cx, w) - first.cy).abs() > unit * .75 &&
          chain.length < 3) {
        continue;
      }
      for (final d in chain) {
        held.add(d);
        anchors.removeWhere(
          (a) => a.$2 != '|' && a.$1.cx >= d.x && a.$1.cx <= d.right,
        );
        anchors.add((d, '-', false));
      }
      final step = chain[1].cx - first.cx,
          expected = first.cx - step,
          cy = first.cy + (first.cy - chain[1].cy);
      if (chain.length >= 3) {
        final last = chain.last;
        final slope = (last.cy - first.cy) / (last.cx - first.cx);
        double localY(double xx) => first.cy + (xx - first.cx) * slope;
        for (
          var xx = math.max(left.ceil(), (expected - unit * 1.5).floor());
          xx <= math.min(right.floor(), last.right);
          xx++
        ) {
          centers[xx] = localY(xx.toDouble()).round().clamp(1, h - 2);
        }
        anchors.removeWhere(
          (a) =>
              a.$2 != '|' &&
              a.$1.cx >= expected - unit * 1.4 &&
              a.$1.cx <= last.cx + unit * .5 &&
              (a.$1.cy - localY(a.$1.cx)).abs() > unit * .64,
        );
        // Look for the bar at its printed height, including a barline that is
        // joined to a slur. Page curvature can displace it from the row estimate.
        for (
          var xx = last.right + 2;
          xx < math.min(right, last.cx + step * 1.65);
          xx++
        ) {
          final yy = localY(xx.toDouble()).round(), half = (unit * .74).round();
          var hits = 0;
          for (
            var y = math.max(0, yy - half);
            y <= math.min(h - 1, yy + half);
            y++
          ) {
            if (ink[y * w + xx] != 0 ||
                ink[y * w + xx - 1] != 0 ||
                ink[y * w + xx + 1] != 0) {
              hits++;
            }
          }
          if (hits >= 1.91 * half &&
              !anchors.any((a) => (a.$1.cx - xx).abs() < unit * .29)) {
            final line = _Box(xx - 1, yy - half)
              ..right = xx + 1
              ..bottom = yy + half;
            anchors.add((line, '|', false));
            break;
          }
        }
      }
      final existing = anchors.where(
        (a) =>
            int.tryParse(a.$2) != null &&
            (a.$1.cx - expected).abs() < unit * .56 &&
            (a.$1.cy - cy).abs() < unit * .65,
      );
      if (existing.isNotEmpty) continue;
      final possible = <_Box>[];
      for (final mask in [detail, ink]) {
        final x0 = math.max(0, (expected - .53 * unit).round()),
            x1 = math.min(w - 1, first.x - 1);
        final y0 = math.max(0, (cy - .47 * unit).round()),
            y1 = math.min(h - 1, (cy + .49 * unit).round());
        var xx = x0;
        while (xx <= x1) {
          final glyph = _Box(xx, h);
          while (xx <= x1) {
            var hit = false;
            for (var yy = y0; yy <= y1; yy++) {
              if (mask[yy * w + xx] != 0) {
                hit = true;
                glyph.area++;
                glyph.y = math.min(glyph.y, yy);
                glyph.bottom = math.max(glyph.bottom, yy);
              }
            }
            if (!hit) break;
            glyph.right = xx++;
          }
          xx++;
          if (glyph.w < unit * .12 ||
              glyph.w > unit * .87 ||
              glyph.h < unit * .52 ||
              glyph.h < glyph.w) {
            continue;
          }
          _classify(glyph, mask, w, numerals);
          possible.add(glyph);
        }
      }
      if (possible.isNotEmpty) {
        final b = possible.reduce((a, b) => a.score > b.score ? a : b);
        if (b.score > .39) anchors.add((b, b.glyph, true));
      }
    }
    for (final b in dashes) {
      if (!held.contains(b) &&
          (b.cy - row.at(b.cx, w)).abs() < unit * .22 &&
          !anchors.any((a) => (a.$1.cx - b.cx).abs() < unit * .36)) {
        anchors.add((b, '-', false));
      }
    }
    // Recover the clean numeral body even when a slur or an octave dot touches it.
    final active = Uint8List(w);
    final half = (unit * .38).round();
    for (var x = left.ceil(); x < right.floor(); x++) {
      for (
        var y = math.max(0, centers[x] - half);
        y <= math.min(h - 1, centers[x] + half);
        y++
      ) {
        if (ink[y * w + x] != 0) {
          active[x] = 1;
          break;
        }
      }
    }
    var x = left.ceil();
    while (x < right.floor()) {
      if (active[x] == 0) {
        x++;
        continue;
      }
      final begin = x;
      while (x < w && active[x] != 0) {
        x++;
      }
      final end = x - 1, cx = (begin + end) / 2;
      if (rests.any(
            (r) => cx >= r.$1.x - unit * .12 && cx <= r.$1.right + unit * .12,
          ) ||
          anchors.any(
            (r) => r.$2 == '|'
                ? (r.$1.cx - cx).abs() < unit * .27
                : cx >= r.$1.x - unit * .13 && cx <= r.$1.right + unit * .13,
          )) {
        continue;
      }
      final native =
          support
              .where(
                (p) =>
                    p.cx >= begin - unit * .12 &&
                    p.cx <= end + unit * .12 &&
                    p.w <= end - begin + 1 + unit * .4 &&
                    p.h >= unit * .59 &&
                    p.h < unit * 1.35 &&
                    (p.cy - centers[cx.round()]).abs() < unit * .31 &&
                    p.glyph.isNotEmpty,
              )
              .toList()
            ..sort((a, b) => b.score.compareTo(a.score));
      _Box glyph;
      if (native.isNotEmpty && native.first.score > .47) {
        glyph = native.first;
      } else {
        glyph = _Box(begin, h)..right = end;
        for (var xx = begin; xx <= end; xx++) {
          for (
            var y = math.max(0, centers[xx] - (unit * .52).round());
            y <= math.min(h - 1, centers[xx] + (unit * .52).round());
            y++
          ) {
            if (ink[y * w + xx] == 0) continue;
            glyph.y = math.min(glyph.y, y);
            glyph.bottom = math.max(glyph.bottom, y);
            glyph.area++;
          }
        }
        if (glyph.h <= 0) continue;
        if (glyph.h < unit * .39 &&
            glyph.w >= unit * .36 &&
            glyph.w > 2.5 * glyph.h) {
          anchors.add((glyph, '-', false));
          continue;
        }
        if (glyph.h < unit * .57 ||
            glyph.w < unit * .17 ||
            glyph.w > unit * .99) {
          continue;
        }
        _classify(glyph, ink, w, numerals);
      }
      if (glyph.score < .42 || glyph.w / glyph.h < .15) continue;
      anchors.add((glyph, glyph.glyph, glyph.score < .52));
    }
    anchors.sort((a, b) => a.$1.cx.compareTo(b.$1.cx));
    final printedEdge = rightMargin(row);
    final finalBar = anchors.lastIndexWhere(
      (a) => a.$2 == '|' && (a.$1.cx - printedEdge).abs() < unit,
    );
    if (finalBar >= 0 &&
        finalBar == anchors.length - 2 &&
        anchors.last.$1.cx > printedEdge + unit * .75) {
      anchors.removeLast();
    }
    final tokens = <String>[], accidentals = <String, String>{};
    void append(_Box b, String token, bool uncertain) {
      if (uncertain) review[allBounds.length] = '字形或谱号需要核对';
      tokens.add(token);
      allBounds.add(
        ui.Rect.fromLTRB(
          b.x / w,
          b.y / h,
          (b.right + 1) / w,
          (b.bottom + 1) / h,
        ),
      );
    }

    for (var i = 0; i < anchors.length; i++) {
      final (original, originalMark, uncertain) = anchors[i];
      var b = original, mark = originalMark;
      var disagreement = false;
      if (mark == '|') {
        if (tokens.isNotEmpty && tokens.last != '|') tokens.add('|');
        accidentals.clear();
        continue;
      }
      if (mark == '-') {
        if (tokens.isNotEmpty && tokens.last != '|') tokens.add('-');
        continue;
      }
      if (mark.startsWith('rest')) {
        for (var n = 0; n < int.parse(mark.substring(4)); n++) {
          if (tokens.isNotEmpty && tokens.last != '|') tokens.add('|');
          append(b, '0:4', true);
        }
        tokens.add('|');
        continue;
      }
      // A low octave dot or a tie can touch a printed numeral. At higher contrast
      // a separate body often survives at its original position.
      final bodies = details
          .where(
            (p) =>
                p.w >= unit * .15 &&
                p.w < unit * .95 &&
                p.h > unit * .66 &&
                p.h < unit * 1.16 &&
                (p.cx - b.cx).abs() < unit * .14 &&
                (p.cy - b.cy).abs() < unit * .26,
          )
          .toList();
      if (bodies.isNotEmpty) {
        final candidate = bodies.reduce((a, b) => a.area > b.area ? a : b);
        if (candidate.glyph.isEmpty) _classify(candidate, detail, w, numerals);
        disagreement = candidate.glyph != mark && candidate.score > .43;
        if (candidate.score > b.score + .025 ||
            ((b.h - candidate.h) > unit * .12 &&
                candidate.score > b.score - .045)) {
          b = candidate;
          mark = candidate.glyph;
        }
      }
      var under = 0, above = 0, below = 0, dotted = false;
      // Count separate horizontal ink runs under the centre of the printed digit,
      // including beams which slope with the page or intersect an adjacent dot.
      for (final dx in [-.17, 0.0, .17]) {
        final xx = (b.cx + dx * b.w).round().clamp(1, w - 2);
        var previous = false, runs = 0;
        for (
          var yy = b.bottom + 1;
          yy < h && yy <= b.bottom + .69 * unit;
          yy++
        ) {
          final on =
              ink[yy * w + xx] != 0 &&
              [xx - unit * .20, xx + unit * .20].every((xp) {
                final x2 = xp.round().clamp(0, w - 1);
                for (
                  var y = math.max(0, yy - 1);
                  y <= math.min(h - 1, yy + 1);
                  y++
                ) {
                  if (ink[y * w + x2] != 0) return true;
                }
                return false;
              });
          if (on && !previous) runs++;
          previous = on;
        }
        under = math.max(under, runs);
      }
      for (final m in details) {
        if (m.w > unit * .34 ||
            m.h > unit * .32 ||
            m.area < 2 ||
            m.w / m.h < .48 ||
            m.w / m.h > 2.1) {
          continue;
        }
        if ((m.cx - b.cx).abs() < unit * .25) {
          if (m.bottom < b.y &&
              b.y - m.bottom < unit * .49 &&
              m.h < unit * .28) {
            above++;
          }
          if (m.y > b.bottom && m.y - b.bottom < unit * .88) below++;
        } else if (m.x > b.right &&
            m.x - b.right < unit * .76 &&
            (m.cy - b.cy).abs() < unit * .25 &&
            m.area > unit * .12) {
          dotted = true;
        }
      }
      if (under > 0 && below == 0 && _underDot(b, detail, w, h, unit)) {
        below = 1;
      }
      var sign = '';
      final leftGap = i == 0 ? 0.0 : anchors[i - 1].$1.right.toDouble();
      final marks = shapes
          .where(
            (m) =>
                m.right <= b.x + 2 &&
                m.cx > leftGap &&
                b.x - m.right < unit * .50 &&
                m.h > unit * .55 &&
                m.h < unit * 1.21 &&
                m.y < b.y - unit * .12 &&
                m.bottom > b.y + unit * .12 &&
                m.cy < b.cy - unit * .18 &&
                m.w < unit * .55 &&
                m.w > unit * .13,
          )
          .toList();
      final degreeOctave = '$mark/${above.clamp(0, 2) - below.clamp(0, 2)}';
      if (marks.isNotEmpty && mark != '0') {
        final sym = _accidentalShape(marks.last, ink, w);
        if (sym != null) accidentals[degreeOctave] = sym;
      }
      sign = accidentals[degreeOctave] ?? '';
      final token =
          (mark == '0'
              ? '0'
              : '$sign$mark${'.' * above.clamp(0, 2)}${',' * below.clamp(0, 2)}') +
          '_' * under.clamp(0, 3) +
          (dotted ? '·' : '');
      append(b, token, uncertain || marks.isNotEmpty || disagreement);
      var sideInk = 0, overInk = 0;
      for (
        var yy = math.max(0, b.y - (unit * .42).round());
        yy <= b.y + (unit * .18).round() && yy < h;
        yy++
      ) {
        for (
          var xx = math.max(0, b.x - (unit * .50).round());
          xx < b.x - 1;
          xx++
        ) {
          sideInk += detail[yy * w + xx];
        }
        if (yy < b.y - 1) {
          for (
            var xx = math.max(0, (b.cx - .18 * unit).round());
            xx < math.min(w, (b.cx + .18 * unit).round());
            xx++
          ) {
            overInk += detail[yy * w + xx];
          }
        }
      }
      final id = allBounds.length - 1;
      if ((mark == '1' || mark == '7') &&
          (original.h > unit * 1.12 || b.h > unit * 1.12 || b.w / b.h < .24)) {
        review[id] = '数字笔画与八度点或小节线相近，请核对';
      }
      if (sideInk > unit * unit * .047) review[id] = '请核对数字左侧的升降或还原记号';
      if ((above + below > 0 && under == 0) ||
          above + below > 1 ||
          (overInk > unit * unit * .014 && mark == '1')) {
        review[id] = '请核对八度点与上方弓法记号';
      }
    }
    if (tokens.isNotEmpty) lines.add(tokens.join(' '));
  }
  if (allBounds.length < 8) return null;
  return ScoreDraft(
    lines.join('\n'),
    '实拍简谱 · ${rows.length} 行',
    allBounds,
    w / h,
    review,
    key,
  );
}

double Function(_MusicRow) _margin(
  List<_MusicRow> rows,
  List<_Box> digits,
  int w,
  double u,
  bool left,
) {
  final points = <(double, double)>[];
  for (final row in rows) {
    final good = digits
        .where(
          (b) =>
              b.score > .58 &&
              b.h >= row.unit * .76 &&
              b.h < row.unit * 1.24 &&
              (b.cy - row.at(b.cx, w)).abs() < u * .32,
        )
        .toList();
    if (good.length < 4) continue;
    if (!left) good.addAll(row.bars);
    final xs =
        good.map((b) => left ? b.x.toDouble() : b.right.toDouble()).toList()
          ..sort();
    points.add((row.intercept, left ? xs.first : xs.last));
  }
  if (points.length < 4) return (_) => left ? 0.0 : w.toDouble();
  var best = 0.0, c = 0.0, slope = 0.0;
  for (final a in points) {
    for (final b in points) {
      final s = identical(a, b) ? 0.0 : (a.$2 - b.$2) / (a.$1 - b.$1);
      if (!s.isFinite || s.abs() > .19) continue;
      final intercept = a.$2 - s * a.$1;
      final support = points.fold(
        0.0,
        (v, p) =>
            v +
            math.max(0.0, 1 - (p.$2 - intercept - s * p.$1).abs() / (u * 1.8)),
      );
      if (support > best) {
        best = support;
        c = intercept;
        slope = s;
      }
    }
  }
  if (best < 3) return (_) => left ? 0.0 : w.toDouble();
  return (row) => c + slope * row.intercept;
}

bool _underDot(_Box b, Uint8List ink, int w, int h, double u) {
  final x = b.cx.round(), base = b.bottom;
  final flank = (u * .23).round(), radius = (u * .13).round();
  int depth(int xx) {
    var result = 0;
    for (var y = math.max(0, base + 1); y < h && y <= base + u * .57; y++) {
      if (ink[y * w + xx.clamp(0, w - 1)] != 0) result = y - base;
    }
    return result;
  }

  final l = depth(x - flank), r = depth(x + flank);
  final normal = math.max(l, r);
  if (normal == 0) return false;
  var raised = 0;
  for (var xx = x - radius; xx <= x + radius; xx++) {
    final diff = depth(xx) - normal;
    if (diff >= math.max(2, u * .075) && diff < u * .42) raised++;
  }
  return raised >= math.max(2, u * .095);
}

class _BarRead {
  _BarRead(this.text, this.draft, this.offset, this.count);
  final String text;
  final ScoreDraft draft;
  final int offset, count;
  late final double beats = () {
    try {
      return Score.parse(text).beats;
    } on FormatException {
      return 0.0;
    }
  }();
}

List<List<_BarRead>> _barReads(ScoreDraft draft) {
  var offset = 0;
  return [
    for (final line in draft.text.split('\n'))
      [
        for (final raw in line.split('|'))
          if (raw.trim().isNotEmpty)
            () {
              final text = raw.trim(),
                  n = scoreTokens(text).length,
                  bar = _BarRead(text, draft, offset, n);
              offset += n;
              return bar;
            }(),
      ],
  ];
}

ScoreDraft _chooseLayout(
  ScoreDraft primary,
  ScoreDraft extended, {
  bool beforePixelCheck = false,
}) {
  final lines = _barReads(primary), other = _barReads(extended);
  final votes = <double, int>{};
  for (final row in [...lines, ...other]) {
    for (final bar in row) {
      final v = bar.beats;
      if (v >= 1.5 && v <= 12 && v * 2 == (v * 2).roundToDouble()) {
        votes[v] = (votes[v] ?? 0) + 1;
      }
    }
  }
  if (votes.isEmpty || lines.length != other.length) return primary;
  final meter = votes.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  double quality(_BarRead b) =>
      b.beats == meter ? 3 : -1 - math.min(4, (b.beats - meter).abs());
  final texts = <String>[],
      bounds = <ui.Rect>[],
      review = <int, String>{},
      alternatives = <int, String>{};
  final primaryTokens = scoreTokens(primary.text),
      extendedTokens = scoreTokens(extended.text);
  final tonic = primary.tonic == null
      ? 62
      : Score.parse('1=${primary.tonic} 1').tonic;
  List<ScoreNote?> sounding(List<List<_BarRead>> rows) => [
    for (final row in rows)
      for (final bar in row)
        ...() {
          try {
            return Score.parse(bar.text, tonic: tonic).notes;
          } on FormatException {
            return List<ScoreNote?>.filled(bar.count, null);
          }
        }(),
  ];
  final firstSound = sounding(lines), secondSound = sounding(other);
  for (var r = 0; r < lines.length; r++) {
    final a = lines[r], b = other[r];
    final candidate = a.length == b.length
        ? [
            for (var i = 0; i < a.length; i++)
              quality(b[i]) > quality(a[i]) ? b[i] : a[i],
          ]
        : a.fold<double>(0, (s, v) => s + quality(v)) >=
              b.fold<double>(0, (s, v) => s + quality(v))
        ? a
        : b;
    final result = <String>[];
    for (final bar in candidate) {
      if (bar.count == 0) continue;
      var text = bar.text;
      int? rhythmReview;
      // Dots can touch an oblique underline and make one beam look like two.
      // Apply a meter-based suggestion only if exactly one dotted glyph with a
      // beam can account for the entire discrepancy; keep it in the review queue.
      final deficit = meter - bar.beats;
      if (deficit > 0 && deficit < 1 && bar.text.contains('·')) {
        final symbols = scoreTokens(bar.text);
        for (var i = 0; i < symbols.length; i++) {
          final s = symbols[i].group(0)!;
          if (!s.contains('?') &&
              s.endsWith('_·') &&
              (Score.parse(s).beats - deficit).abs() < .001) {
            if (rhythmReview != null) {
              rhythmReview = null;
              break;
            }
            rhythmReview = i;
          }
        }
        if (rhythmReview != null) {
          final token = symbols[rhythmReview];
          text = text.replaceRange(token.end - 2, token.end - 1, '');
        }
      }
      result.add(text);
      final comparison = identical(bar.draft, primary) ? extended : primary;
      final comparable = identical(comparison, primary)
          ? primaryTokens
          : extendedTokens;
      final originalTokens = scoreTokens(bar.text);
      List<ScoreNote> melody = [];
      try {
        melody = Score.parse(bar.text).notes;
      } on FormatException {
        /* pending literal ? */
      }
      for (var i = 0; i < bar.count; i++) {
        final sourceIndex = bar.offset + i,
            box = bar.draft.noteBounds[sourceIndex],
            target = bounds.length;
        String? reason = bar.draft.review[sourceIndex];
        if (beforePixelCheck && i > 0 && i + 1 < melody.length) {
          final before = melody[i - 1].midi,
              note = melody[i].midi,
              after = melody[i + 1].midi;
          if (before != null &&
              note != null &&
              after != null &&
              (before - note) * (after - note) > 0 &&
              (before - note).abs() >= 9 &&
              (after - note).abs() >= 9) {
            reason ??= '这个音与前后音均跨越较大音程，请核对八度';
          }
        }
        if (beforePixelCheck && (bar.beats - meter).abs() > .01) {
          reason = '本小节读到 ${bar.beats} 拍，常见拍长为 $meter 拍，请核对时值和漏音';
        }
        var best = -1, bestDistance = 1.0;
        for (var j = 0; j < comparison.noteBounds.length; j++) {
          final p = comparison.noteBounds[j].center - box.center,
              dist = p.dx * p.dx + p.dy * p.dy * 3;
          if (dist < bestDistance) {
            best = j;
            bestDistance = dist;
          }
        }
        final mine = identical(bar.draft, primary) ? firstSound : secondSound;
        final theirs = identical(bar.draft, primary) ? secondSound : firstSound;
        final me = sourceIndex < mine.length ? mine[sourceIndex] : null;
        final them = best >= 0 && best < theirs.length ? theirs[best] : null;
        final agrees = me != null && them != null
            ? me.midi == them.midi && (me.beats - them.beats).abs() < .000001
            : best >= 0 &&
                  best < comparable.length &&
                  comparable[best].group(0) == originalTokens[i].group(0);
        if (best < 0 ||
            best >= comparable.length ||
            bestDistance > .00008 ||
            !agrees) {
          reason ??= '两种谱面读法在这里有分歧';
        }
        final priorChoice = bar.draft.alternatives[sourceIndex];
        if (priorChoice != null) alternatives[target] = priorChoice;
        if (!agrees &&
            best >= 0 &&
            best < comparable.length &&
            bestDistance <= .00008) {
          final choice = comparable[best].group(0)!;
          if (choice != originalTokens[i].group(0)) {
            alternatives[target] = choice;
          }
        }
        if (reason != null) review[target] = reason;
        if (i == rhythmReview) review[target] = '已按全小节拍数推定附点音的减时线，请与原图核对';
        bounds.add(box);
      }
    }
    texts.add('${result.join(' | ')} |');
  }
  for (final other in [primary, extended]) {
    for (final ghost in other.noteBounds) {
      var best = -1, dist = double.infinity;
      for (var j = 0; j < bounds.length; j++) {
        final p = bounds[j].center - ghost.center,
            d = p.dx * p.dx + p.dy * p.dy * 3;
        if (d < dist) {
          best = j;
          dist = d;
        }
      }
      if (best >= 0 && dist > .00010 && dist < .022) {
        review.putIfAbsent(best, () => '两种读法的音符数不同，请在此音前后检查漏音');
      }
    }
  }
  return ScoreDraft(
    texts.join('\n'),
    primary.message,
    bounds,
    primary.aspectRatio,
    review,
    primary.tonic ?? extended.tonic,
    alternatives,
  );
}

String? _accidentalShape(_Box b, Uint8List ink, int w) {
  int steps(int row) {
    var n = 0, prev = false;
    for (var x = b.x; x <= b.right; x++) {
      final on = ink[row * w + x] != 0;
      if (on && !prev) n++;
      prev = on;
    }
    return n;
  }

  final upper = steps(b.y + (b.h * .23).round()),
      lower = steps(b.y + (b.h * .77).round());
  final cap = [
    for (var x = b.x; x <= b.right; x++)
      if (ink[(b.y + 1) * w + x] != 0) x,
  ];
  final foot = [
    for (var x = b.x; x <= b.right; x++)
      if (ink[(b.bottom - 1) * w + x] != 0) x,
  ];
  if (cap.isNotEmpty &&
      foot.isNotEmpty &&
      foot.last - cap.first > b.w * .53 &&
      cap.last - cap.first < b.w * .45 &&
      foot.last - foot.first < b.w * .45) {
    return '';
  }
  if (upper == 1 && lower >= 2 && b.w / b.h > .46) {
    final topThird = b.y + (b.h * .34).round();
    final xs = [
      for (var y = b.y; y < topThird; y++)
        for (var x = b.x; x <= b.right; x++)
          if (ink[y * w + x] != 0) x,
    ];
    if (xs.isNotEmpty &&
        xs.reduce(math.max) - xs.reduce(math.min) < b.w * .39) {
      return 'b';
    }
  }
  return '#';
}

String? _photoKey(
  List<_Box> shapes,
  Uint8List ink,
  int w,
  int h,
  double unit,
  double firstRow,
  List<_Stencil> templates,
) {
  // Look for the two parallel strokes of the equals sign in a printed "1=G".
  final strokes = shapes
      .where(
        (b) =>
            b.cy < firstRow - unit * 1.5 &&
            b.x < w * .60 &&
            b.w > unit * .20 &&
            b.w < unit * .86 &&
            b.h < unit * .19,
      )
      .toList();
  for (final top in strokes) {
    if (!strokes.any(
      (b) =>
          b.y > top.bottom &&
          b.y - top.bottom < unit * .27 &&
          (b.cx - top.cx).abs() < unit * .14 &&
          (b.w - top.w).abs() < unit * .2,
    )) {
      continue;
    }
    final prev = shapes.where(
      (b) =>
          b.right < top.x + 2 &&
          top.x - b.right < unit * .44 &&
          b.h > unit * .44 &&
          b.h < unit * 1.2 &&
          (b.cy - top.cy).abs() < unit * .3 &&
          b.w / b.h < .62,
    );
    if (prev.isEmpty) continue;
    final next = shapes
        .where(
          (b) =>
              b.x >= top.right - 1 &&
              b.x - top.right < unit * .42 &&
              b.h > unit * .45 &&
              b.h < unit * 1.30 &&
              (b.cy - top.cy).abs() < unit * .4,
        )
        .toList();
    if (next.isEmpty) continue;
    final b = next.first;
    final glyph = _Box(b.x, b.y)
      ..right = b.right
      ..bottom = b.bottom;
    final letters = templates
        .where((r) => RegExp(r'^[A-G]$').hasMatch(r.glyph))
        .toList();
    _classify(glyph, ink, w, letters);
    if (glyph.score > .38) return glyph.glyph;
  }
  return null;
}
