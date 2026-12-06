part of 'reader.dart';

// A rhythmic group proposes endpoints for verification. Its existence alone
// is never evidence of a phrase mark.
Iterable<(int, int)> _opticalTriplets(List<_StaffEvent> bar, int offset) sync* {
  bool ternary(_StaffEvent e) {
    final ticks = (e.beats * 960).round();
    if (ticks <= 0 || (ticks - e.beats * 960).abs() > .001) return false;
    return ticks % 5 == 0 && ticks % 3 != 0;
  }

  for (var i = 0; i < bar.length;) {
    final first = i++, a = bar[first];
    if (!ternary(a)) continue;
    var ticks = (a.beats * 960).round();
    while (i < bar.length && ternary(bar[i])) {
      ticks += (bar[i++].beats * 960).round();
      final n = ticks ~/ 15;
      if (ticks % 15 == 0 && (n & (n - 1)) == 0) {
        if (i - first >= 2 &&
            bar
                .getRange(first, i)
                .every((e) => e.names.length == 1 && e.names.first != '?')) {
          yield (offset + first, offset + i - 1);
        }
        break;
      }
    }
  }
}

/// Sample curved ink against the local paper at the *same staff position*.
/// Straightening the staff first lets a horizontal median remove its five
/// lines while preserving a thin bow that crosses them on a tilted photograph.
class _StaffInk {
  _StaffInk(Uint8List gray, this.width, int height, this.gap, List<num> mid)
    : center = Float64List(width),
      radius = (gap * 7).ceil() {
    for (var x = 0; x < width; x++) {
      final u = x * (mid.length - 1) / math.max(1, width - 1), j = u.floor();
      center[x] =
          (mid[j] + (u - j) * (mid[math.min(mid.length - 1, j + 1)] - mid[j])) *
          height;
    }
    final rows = radius * 2 + 1;
    ink = Int16List(rows * width);
    final strip = Uint8List(width), bins = Int32List(256);
    final half = (gap * 3.5).round().clamp(1, width);
    for (var y = 0; y < rows; y++) {
      bins.fillRange(0, 256, 0);
      for (var x = 0; x < width; x++) {
        final py = (center[x] + y - radius).clamp(0.0, height - 1.0),
            iy = py.floor();
        final a = gray[iy * width + x],
            b = gray[math.min(iy + 1, height - 1) * width + x];
        strip[x] = (a + (py - iy) * (b - a)).round();
      }
      for (var k = -half; k <= half; k++) {
        bins[strip[k.clamp(0, width - 1)]]++;
      }
      var median = 0, below = 0;
      for (var x = 0; x < width; x++) {
        while (below > half) {
          below -= bins[--median];
        }
        while (below + bins[median] <= half) {
          below += bins[median++];
        }
        ink[y * width + x] = median - strip[x];
        final out = strip[(x - half).clamp(0, width - 1)];
        final next = strip[(x + half + 1).clamp(0, width - 1)];
        bins[out]--;
        bins[next]++;
        if (out < median) below--;
        if (next < median) below++;
      }
    }
  }

  final int width, radius;
  final double gap;
  final Float64List center;
  late final Int16List ink;

  double sample(double x, double y) {
    final ix = x.floor(), iy = y.floor();
    if (ix < 0 || ix + 1 >= width || iy < 0 || iy >= 2 * radius) return 0;
    final k = iy * width + ix, dx = x - ix, dy = y - iy;
    final a = ink[k] + dx * (ink[k + 1] - ink[k]);
    final b = ink[k + width] + dx * (ink[k + width + 1] - ink[k + width]);
    return a + dy * (b - a);
  }

  ui.Offset head(ui.Rect box, int h) {
    final x = (box.center.dx * width).clamp(0.0, width - 1.0);
    final y = box.center.dy * h - center[x.round()] + radius;
    double best = double.negativeInfinity, bestX = x;
    for (var cx = (x - gap * 1.25).round(); cx <= x + gap * 1.25; cx++) {
      var value = -(cx - x).abs() * 4;
      for (final dy in [-.24, 0.0, .24]) {
        for (final dx in [-.26, 0.0, .26]) {
          value += sample(cx + dx * gap, y + dy * gap);
        }
      }
      if (value > best) {
        best = value;
        bestX = cx.toDouble();
      }
    }
    return ui.Offset(bestX, y);
  }

  double curvedInk(ui.Offset a, ui.Offset b) {
    if (b.dx - a.dx < 1.5 * gap || b.dx - a.dx > 26 * gap) return 0;
    var best = 0.0;
    for (final left in [-1.05, -.45, .15]) {
      for (final right in [-.15, .45, 1.05]) {
        final x0 = a.dx + left * gap, x1 = b.dx + right * gap;
        for (final side in [-1, 1]) {
          for (final z0 in [.22, .70, 1.20]) {
            for (final z1 in [.22, .70, 1.20]) {
              for (final arch in [.35, .70, 1.05, 1.40, 1.8, 2.2]) {
                var total = 0.0, third = 0.0, weakest = 7.0;
                for (var j = 0; j < 21; j++) {
                  final t = .09 + .82 * j / 20;
                  final x = x0 + (x1 - x0) * t;
                  final y =
                      a.dy +
                      (b.dy - a.dy) * t +
                      side *
                          gap *
                          (z0 + (z1 - z0) * t + 4 * t * (1 - t) * arch);
                  // Allow a fraction of a space for perspective and the
                  // irregular edge of a photographed, tapered stroke.
                  final ridge = math.max(
                    sample(x, y),
                    .84 *
                        math.max(
                          sample(x, y - .15 * gap),
                          sample(x, y + .15 * gap),
                        ),
                  );
                  third += (ridge / 75).clamp(0.0, 1.0);
                  if (j % 7 == 6) {
                    total += third;
                    weakest = math.min(weakest, third);
                    third = 0;
                  }
                }
                best = math.max(best, .55 * total / 21 + .45 * weakest / 7);
              }
            }
          }
        }
      }
    }
    return best;
  }

  Iterable<ScoreArc> separateJunctions(
    List<(ScoreArc, ScoreArc)> junctions,
    List<_StaffEvent> events,
    List<ui.Rect> boxes,
    Map<(int, int), double> evidence,
    int height,
  ) sync* {
    for (final (before, after) in junctions) {
      final a = before.first, shared = before.last, b = after.last;
      double check(int first, int last) {
        if (last <= first ||
            events[first].names.length != 1 ||
            events[last].names.length != 1) {
          return 0;
        }
        return curvedInk(head(boxes[first], height), head(boxes[last], height));
      }

      final left = check(a, shared), right = check(shared, b);
      evidence[(a, shared)] = (evidence[(a, shared)] ?? 0) + left;
      evidence[(shared, b)] = (evidence[(shared, b)] ?? 0) + right;
      final early = check(a, shared - 1), late = check(shared + 1, b);
      if (early >= .64 &&
          right >= .58 &&
          early - left >= .06 &&
          early + right >= left + late) {
        evidence[(a, shared - 1)] = 2 + early;
        yield ScoreArc(a, shared - 1, before.kind);
        yield after;
      } else if (late >= .64 && left >= .58 && late - right >= .06) {
        evidence[(shared + 1, b)] = 2 + late;
        yield before;
        yield ScoreArc(shared + 1, b, after.kind);
      }
    }
  }

  List<ScoreArc> readPhrases(
    List<(int, int)> groups,
    List<_StaffEvent> events,
    List<ui.Rect> boxes,
    int rowStart,
    Map<(int, int), double> evidence,
    int height,
  ) {
    final readings = <(int, int), double>{};
    for (final (a, b) in groups) {
      final hinted = events
          .getRange(math.max(rowStart, a - 1), math.min(b + 2, boxes.length))
          .any((e) => math.max(e.startSupport, e.stopSupport) >= .25);
      if (hinted) {
        readings[(a, b)] = curvedInk(
          head(boxes[a], height),
          head(boxes[b], height),
        );
      }
    }
    final result = <ScoreArc>[];
    for (var i = 0; i < groups.length; i++) {
      final (a, b) = groups[i];
      final strength = readings[(a, b)] ?? 0.0;
      // A faint complete bow in a repeated group needs independent evidence on
      // both sides; never propagate a pattern through an unmarked passage.
      final repeated =
          strength >= .37 &&
          i > 0 &&
          i + 1 < groups.length &&
          groups[i - 1].$2 + 1 == a &&
          groups[i + 1].$1 == b + 1 &&
          (readings[groups[i - 1]] ?? 0) >= .64 &&
          (readings[groups[i + 1]] ?? 0) >= .64 &&
          events
              .getRange(a, b + 1)
              .any((e) => math.max(e.startSupport, e.stopSupport) >= .5);
      if (strength < .64 && !repeated) continue;
      result.add(ScoreArc(a, b, ArcKind.slur));
      evidence[(a, b)] = 1 + strength;
    }
    return result;
  }
}
