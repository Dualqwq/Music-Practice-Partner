part of 'reader.dart';

/// A second reading confined to one glyph. The local paper and numeral
/// determine the contrast, even where a photographed page bends into shadow.
class _InkReading {
  _InkReading(
    this.octave,
    this.beams,
    this.dot,
    this.sign,
    this.tallRule,
    this.topInk,
    this.digit,
    this.shapeScore,
  );
  final int octave, beams;
  final bool dot, tallRule, topInk;
  final String? sign;
  final String digit;
  final double shapeScore;
}

class _GlyphPatch {
  _GlyphPatch(
    this.gray,
    this.imageWidth,
    this.imageHeight,
    this.box,
    this.unit,
  ) {
    final cx = box.center.dx, cy = box.center.dy;
    left = math.max(0, (cx - 2 * unit).floor());
    top = math.max(0, (cy - 2.2 * unit).floor());
    width = math.min(imageWidth, (cx + 2 * unit).ceil()) - left;
    height = math.min(imageHeight, (cy + 2.2 * unit).ceil()) - top;
    final paper = List.filled(256, 0), body = List.filled(256, 0);
    var n = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final v = gray[(top + y) * imageWidth + left + x];
        paper[v]++;
        if (x + left >= box.left &&
            x + left < box.right &&
            y + top >= box.top &&
            y + top < box.bottom) {
          body[v]++;
          n++;
        }
      }
    }
    int percentile(List<int> hist, int target) {
      var seen = 0;
      for (var v = 0; v < 255; v++) {
        seen += hist[v];
        if (seen >= target) return v;
      }
      return 255;
    }

    background = percentile(paper, (width * height * .80).ceil());
    foreground = percentile(body, math.max(1, (n * .12).ceil()));
  }
  final Uint8List gray;
  final int imageWidth, imageHeight;
  final ui.Rect box;
  final double unit;
  late final int left, top, width, height, foreground, background;

  _InkReading? read(double fraction, List<_Stencil> numerals) {
    if (background - foreground < 12) return null;
    final cutoff = background - (background - foreground) * fraction;
    final mask = Uint8List(width * height), inside = Uint8List(mask.length);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (gray[(top + y) * imageWidth + left + x] >= cutoff) continue;
        final pos = y * width + x;
        mask[pos] = 1;
        if (x + left >= box.left &&
            x + left < box.right &&
            y + top >= box.top &&
            y + top < box.bottom) {
          inside[pos] = 1;
        }
      }
    }
    final bodies = _components(
      inside,
      width,
      height,
    ).where((c) => c.h > unit * .52);
    if (bodies.isEmpty) return null;
    final body = bodies.reduce((a, b) => a.area >= b.area ? a : b);
    _classify(body, inside, width, numerals);
    var above = 0, below = 0, dotted = false, tallRule = false;
    String? sign;
    for (final p in _components(mask, width, height)) {
      if ((p.cx - body.cx).abs() < unit * .23 &&
          p.h >= unit * 1.56 &&
          p.w <= unit * .55 &&
          p.y <= body.y + 2 &&
          p.bottom >= body.bottom - 1) {
        tallRule = true;
      }
      if (p.cx > body.x - .58 * unit &&
          p.cx < body.x + 1 &&
          p.right <= body.x + 2 &&
          p.y < body.y - .12 * unit &&
          p.bottom > body.y + .11 * unit &&
          p.bottom < body.cy + .15 * unit &&
          p.h > .50 * unit &&
          p.h < 1.18 * unit &&
          p.w > .12 * unit &&
          p.w < .57 * unit) {
        sign = _accidentalShape(p, mask, width);
      }
      if (p.w < .065 * unit ||
          p.w > .35 * unit ||
          p.h < .065 * unit ||
          p.h > .33 * unit ||
          p.area < math.max(3, unit * unit * .010) ||
          p.w / p.h < .45 ||
          p.w / p.h > 2.05 ||
          p.area < .43 * p.w * p.h) {
        continue;
      }
      if ((p.cx - body.cx).abs() < unit * .24) {
        if (p.bottom < body.y && body.y - p.bottom < .55 * unit) above++;
        if (p.y > body.bottom && p.y - body.bottom < .91 * unit) below++;
      }
      if (p.x > body.right &&
          p.x - body.right < unit * .66 &&
          (p.cy - body.cy).abs() < unit * .23) {
        dotted = true;
      }
    }
    bool black(int x, int y) =>
        x >= 0 && x < width && y >= 0 && y < height && mask[y * width + x] != 0;
    final counts = <int>[];
    for (final offset in [-.105, 0.0, .105]) {
      var last = false, count = 0;
      for (var y = body.bottom + 1; y <= body.bottom + .70 * unit; y++) {
        final center = (body.cx + offset * unit).round();
        final on =
            black(center, y) &&
            [-.29, -.14, .14, .29].every((d) {
              final x = (center + d * unit).round();
              return black(x, y - 1) || black(x, y) || black(x, y + 1);
            });
        if (on && !last) count++;
        last = on;
      }
      counts.add(count);
    }
    counts.sort();
    var cap = 0;
    for (var y = (body.y - unit * .50).ceil(); y < body.y - 1; y++) {
      for (
        var x = (body.cx - unit * .15).ceil();
        x <= body.cx + unit * .15;
        x++
      ) {
        if (black(x, y)) cap++;
      }
    }
    return _InkReading(
      above.clamp(0, 2) - below.clamp(0, 2),
      counts[1],
      dotted,
      sign,
      tallRule,
      cap >= math.max(4, unit * unit * .018),
      body.glyph,
      body.score,
    );
  }
}

class _CheckedMark {
  _CheckedMark(
    this.token,
    this.tail,
    this.box,
    this.pixels,
    this.unit,
    this.prior,
  );
  String token, tail;
  final ui.Rect box, pixels;
  final double unit;
  final String? prior;
  String? reason, alternative;
  final scans = <_InkReading>[];
  String get degree => RegExp(r'[0-7?]').firstMatch(token)?.group(0) ?? '?';
  String get prefix =>
      token.startsWith('#') || token.startsWith('b') ? token[0] : '';
  int get octave =>
      '.'.allMatches(token.split(':').first).length -
      ','.allMatches(token).length;
  int get beams => '_'.allMatches(token).length;
  bool get dotted => token.contains('·');
  bool get plain => !token.contains(':') && degree != '?';
  double get beats {
    try {
      return Score.parse('$token $tail').beats;
    } on FormatException {
      return 0;
    }
  }

  String write({int? atOctave, int? under, bool? dot, String? accidental}) {
    final oct = atOctave ?? octave;
    return '${accidental ?? prefix}$degree${'.' * math.max(0, oct)}${',' * math.max(0, -oct)}${'_' * (under ?? beams)}${(dot ?? dotted) ? '·' : ''}';
  }
}

T? _vote<T>(Iterable<T> values, {int needed = 2}) {
  final counts = <T, int>{};
  for (final v in values) {
    counts[v] = (counts[v] ?? 0) + 1;
  }
  if (counts.isEmpty) return null;
  final top = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
  return top.value >= needed &&
          counts.values.where((n) => n == top.value).length == 1
      ? top.key
      : null;
}

void _verifyMarks(_CheckedMark n) {
  if (n.degree == '?') {
    n.reason = '这处字形还无法辨认';
    return;
  }
  if (!n.plain || n.scans.isEmpty) {
    if (n.plain && n.prior != null) n.reason = '局部墨迹过淡，请辨认此音';
    return;
  }
  final scans = n.scans, old = n.octave;
  if (n.degree != '0') {
    final oct = _vote(scans.map((s) => s.octave));
    final clear = oct != null && scans.every((s) => s.octave == oct);
    // A low dot may touch a beam. Its absence from a list of isolated dots
    // cannot by itself disprove the connected-dot detector.
    if (oct != null &&
        oct != old &&
        (oct != 0 ||
            (clear && (n.beams == 0 || n.prior?.contains('音程') == true)))) {
      n.token = n.write(atOctave: oct);
    } else if (old == 0 &&
        n.pixels.height > 1.14 * n.unit &&
        scans.last.octave != 0 &&
        scans.any((s) => s.octave != 0)) {
      n.reason = '八度点贴近数字，局部读法不同';
      n.alternative = n.write(atOctave: scans.last.octave);
    }
    final signVotes = scans.map((s) => s.sign).whereType<String>().toList();
    final sign = _vote(signVotes);
    if (sign != null && sign != n.prefix) {
      n.alternative = n.write(accidental: sign);
      n.reason = '数字左侧有变音记号，请核准';
    } else if (sign == null && signVotes.any((s) => s != n.prefix)) {
      n.alternative = n.write(
        accidental: signVotes.firstWhere((s) => s != n.prefix),
      );
      n.reason = '变音记号的笔画较浅，请核准';
    }
  }
  final otherDigit = _vote(
    scans.where((s) => s.shapeScore >= .61).map((s) => s.digit),
  );
  if (otherDigit != null && otherDigit != n.degree) {
    n.alternative ??= n.token.replaceFirst(n.degree, otherDigit);
    n.reason ??= '分离数字与周围笔画后，字形有两种读法';
  }
  if (n.prior != null &&
      (n.prior!.contains('字形') || n.prior!.contains('两种')) &&
      scans.where((s) => s.digit == n.degree && s.shapeScore >= .49).length <
          2) {
    n.reason ??= '两次定位的字形缺少一致证据，请核对数字';
  }
}

int _countDashes(
  Uint8List gray,
  int w,
  int h,
  _CheckedMark note,
  _CheckedMark rule,
) {
  final u = note.unit,
      from = note.pixels.right.round(),
      to = rule.pixels.left.floor() - 2;
  if (to <= from) return 0;
  final patch = _GlyphPatch(gray, w, h, note.pixels, u);
  final cut = patch.background - (patch.background - patch.foreground) * .48;
  var count = 0, length = 0;
  for (var x = from; x <= to; x++) {
    final mid =
        note.pixels.center.dy +
        (rule.pixels.center.dy - note.pixels.center.dy) *
            (x - from) /
            (to - from);
    var on = false;
    for (
      var y = math.max(0, (mid - .34 * u).round());
      y <= math.min(h - 1, (mid + .34 * u).round());
      y++
    ) {
      if (gray[y * w + x] < cut) {
        on = true;
        break;
      }
    }
    if (on) length++;
    if (!on || x == to) {
      if (length >= .38 * u && length <= 1.65 * u) count++;
      length = 0;
    }
  }
  return count;
}

void _checkBar(
  List<_CheckedMark> notes,
  double meter,
  Uint8List gray,
  int w,
  int h,
) {
  if (notes.isEmpty) return;
  // Two closely spaced long vertical strokes at a bar end are a double
  // barline. Count the real horizontal dashes before extending the last note.
  if (notes.length >= 3) {
    final a = notes[notes.length - 2],
        b = notes.last,
        prev = notes[notes.length - 3];
    if (a.pixels.width < a.unit * .34 &&
        b.pixels.width < b.unit * .34 &&
        (a.pixels.center.dx - b.pixels.center.dx).abs() < a.unit * .59 &&
        a.scans.any((s) => s.tallRule) &&
        b.scans.any((s) => s.tallRule)) {
      final dashes = _countDashes(gray, w, h, prev, a);
      if (dashes > 0 &&
          prev.degree != '?' &&
          ((notes.take(notes.length - 3).fold(0.0, (v, n) => v + n.beats) +
                          Score.parse(prev.token).beats +
                          dashes) -
                      meter)
                  .abs() <
              .001) {
        prev.tail = List.filled(dashes, '-').join(' ');
        notes.removeRange(notes.length - 2, notes.length);
      } else {
        for (final n in [prev, a, b]) {
          n.reason = '两道竖笔可能是终止线，请核对前一音的延音';
        }
      }
    }
  }
  final gap = meter - notes.fold(0.0, (v, n) => v + n.beats);
  if (gap.abs() < .001 || meter <= 0) return;
  final fixes = <(_CheckedMark, String, int)>[];
  for (final n in notes) {
    if (!n.plain || n.scans.length < 2) continue;
    final beams = _vote(n.scans.map((s) => s.beams)),
        dot = _vote(n.scans.map((s) => s.dot));
    final variants = <String>{};
    if (beams != null && beams <= 3 && (beams - n.beams).abs() == 1) {
      variants.add(n.write(under: beams));
    }
    if (dot != null && dot != n.dotted) variants.add(n.write(dot: dot));
    for (final candidate in variants) {
      if ((Score.parse('$candidate ${n.tail}').beats - n.beats - gap).abs() <
          .001) {
        final bb = '_'.allMatches(candidate).length,
            dd = candidate.contains('·');
        final votes = n.scans
            .where(
              (s) =>
                  (bb == n.beams || s.beams == bb) &&
                  (dd == n.dotted || s.dot == dd),
            )
            .length;
        fixes.add((n, candidate, votes));
      }
    }
  }
  if (fixes.isNotEmpty) {
    fixes.sort((a, b) => b.$3.compareTo(a.$3));
    if (fixes.length == 1 || fixes[0].$3 > fixes[1].$3) {
      final (n, s, _) = fixes.first;
      n.token = s;
      return;
    }
    for (final (n, s, _) in fixes) {
      n.reason = '减时线或附点有两种读法，请核对本小节';
      n.alternative = s;
    }
  } else {
    // Anchor a possible missing onset in a run of equal short notes at the
    // insertion point, rather than enqueueing every note of the measure.
    final at = notes.indexWhere(
      (n) =>
          n.scans.any((s) => s.beams != n.beams) &&
          n.beats <= 1 &&
          (n.beats - gap.abs()).abs() < .001,
    );
    final anchor = notes[at < 0 ? 0 : at];
    anchor.reason ??= '本小节拍数与常见拍长不符，请从这里核对漏音或时值';
  }
}

ScoreDraft _verifyPhotograph(
  ScoreDraft draft,
  Uint8List gray,
  int w,
  int h,
  List<_Stencil> numerals,
) {
  final rows = _barReads(draft), rects = draft.noteBounds;
  if (rects.length != scoreTokens(draft.text).length || rects.isEmpty) {
    return draft;
  }
  final pixels = [
    for (final b in rects)
      ui.Rect.fromLTRB(
        (b.left * w).roundToDouble(),
        (b.top * h).roundToDouble(),
        (b.right * w).roundToDouble(),
        (b.bottom * h).roundToDouble(),
      ),
  ];
  final metres = <double, int>{};
  for (final row in rows) {
    for (final b in row) {
      if (b.beats >= 1.5 &&
          b.beats <= 12 &&
          b.beats * 2 == (b.beats * 2).roundToDouble()) {
        metres[b.beats] = (metres[b.beats] ?? 0) + 1;
      }
    }
  }
  final common = metres.entries.isEmpty
      ? null
      : metres.entries.reduce((a, b) => a.value >= b.value ? a : b);
  final barCount = rows.fold(0, (sum, row) => sum + row.length);
  // A page with changing metre or few complete measures cannot provide a
  // rhythmic reference on its own. Keep its observed durations in that case.
  final meter =
      common != null && common.value >= 2 && common.value > barCount / 2
      ? common.key
      : 0.0;
  final all = <_CheckedMark>[], texts = <String>[];
  for (final row in rows) {
    final bars = <String>[];
    for (final bar in row) {
      final symbols = scoreTokens(bar.text), marks = <_CheckedMark>[];
      for (var i = 0; i < symbols.length; i++) {
        final j = bar.offset + i, p = pixels[j], m = symbols[i];
        final near = [
          for (
            var k = math.max(0, j - 6);
            k < math.min(pixels.length, j + 7);
            k++
          )
            if ((pixels[k].center.dy - p.center.dy).abs() < h * .022)
              pixels[k].height,
        ]..sort();
        final unit = (near.isEmpty ? p.height : near[near.length ~/ 2]).clamp(
          6.0,
          112.0,
        );
        final n = _CheckedMark(
          m.group(0)!,
          bar.text
              .substring(
                m.end,
                i + 1 < symbols.length ? symbols[i + 1].start : bar.text.length,
              )
              .trim(),
          rects[j],
          p,
          unit,
          draft.review[j],
        );
        if (n.plain) {
          final patch = _GlyphPatch(gray, w, h, p, unit);
          for (final f in [.42, .56, .68]) {
            final scan = patch.read(f, numerals);
            if (scan != null) n.scans.add(scan);
          }
        }
        _verifyMarks(n);
        marks.add(n);
      }
      _checkBar(marks, meter, gray, w, h);
      bars.add(
        marks
            .map((n) => n.tail.isEmpty ? n.token : '${n.token} ${n.tail}')
            .join(' '),
      );
      all.addAll(marks);
    }
    texts.add('${bars.join(' | ')} |');
  }
  final restSigns = <ui.Rect>{};
  for (final n in all) {
    if (n.token == '0:4' && n.prior != null && restSigns.add(n.box)) {
      n.reason ??= '这里的合并休止只需核对一次，请确认原图标注的小节数';
    }
  }
  for (var i = 0; i + 1 < all.length; i++) {
    final n = all[i], next = all[i + 1];
    if (n.tail.isNotEmpty &&
        n.degree == next.degree &&
        next.octave == n.octave + 1 &&
        n.scans.any((s) => s.topInk) &&
        n.reason == null) {
      n.reason = '疑似八度点与连线相接，请核对长音';
      n.alternative = n.write(atOctave: n.octave + 1);
    }
  }
  return ScoreDraft(
    texts.join('\n'),
    draft.message,
    [for (final n in all) n.box],
    draft.aspectRatio,
    {
      for (var i = 0; i < all.length; i++)
        if (all[i].reason != null) i: all[i].reason!,
    },
    draft.tonic,
    {
      for (var i = 0; i < all.length; i++)
        if (all[i].alternative != null) i: all[i].alternative!,
    },
    true,
  );
}
