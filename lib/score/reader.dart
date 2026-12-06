import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import '../audio/music.dart';
import '../audio/device.dart' show AudioDevice;
part 'staff_reader.dart';
part 'staff_curves.dart';
part 'photograph.dart';
part 'verified_photo.dart';
part 'photo_marks.dart';
part 'voice_reader.dart';

/// Character positions in the displayed source, including unreadable glyphs.
List<RegExpMatch> scoreTokens(String text) {
  final header = RegExp(r'^\s*1\s*=\s*[A-Ga-g][#b♯♭]?[1-7]?').firstMatch(text);
  return RegExp(
    r"""(?:\{[^{}|\r\n]*\}[ \t]*)?(?:\[[^\[\]\r\n|]+\]|[#b♯♭♮]?[0-7]|[A-Ga-g](?:##|bb|[#b♯♭♮]?)[0-8]|[Rr?])(?:\\?_|[/.,'′’·＿，])*(?::\d+(?:\.\d+)?(?:/\d+)?)?(?:~(?:tr|mord|lower|turn|颤音|上波音|下波音|回音))?(?:>\{[^{}|\r\n]*\})?""",
  ).allMatches(text, header?.end ?? 0).toList();
}

class ScoreDraft {
  const ScoreDraft(
    this.text,
    this.message, [
    this.noteBounds = const [],
    this.aspectRatio = 1,
    this.review = const {},
    this.tonic,
    this.alternatives = const {},
    this.pixelChecked = false,
    this.arcs = const [],
    this.rests = const [],
    this.staff,
  ]);
  final String text, message;

  /// Noteheads or numbered glyphs, in playback order and normalized to the image.
  final List<ui.Rect> noteBounds;
  final double aspectRatio;

  /// Zero-based indices into noteBounds, including rests.
  final Map<int, String> review;
  final String? tonic;
  final Map<int, String> alternatives;
  final bool pixelChecked;
  final List<ScoreArc> arcs;
  final List<RestRun> rests;
  final StaffSignature? staff;

  ScoreDraft withMarks(
    List<ScoreArc> links,
    List<RestRun> runs, {
    Map<int, String>? flags,
  }) => ScoreDraft(
    text,
    message,
    noteBounds,
    aspectRatio,
    flags ?? review,
    tonic,
    alternatives,
    pixelChecked,
    _distinctPrintedArcs(links),
    runs,
    staff,
  );
}

/// Apply to machine readings only. A user's explicitly written or edited
/// phrases remain part of the score exactly as entered.
List<ScoreArc> _distinctPrintedArcs(
  Iterable<ScoreArc> input, {
  Map<(int, int), double> evidence = const {},
}) {
  final candidates = input
      .where((a) => a.first >= 0 && a.last > a.first)
      .toList();
  double weight(ScoreArc a) =>
      (evidence[(a.first, a.last)] ?? 0) + (a.kind == ArcKind.tie ? .01 : 0);
  candidates.sort((a, b) {
    final priority = weight(b).compareTo(weight(a));
    if (priority != 0) return priority;
    final length = (a.last - a.first).compareTo(b.last - b.first);
    return length != 0 ? length : a.first.compareTo(b.first);
  });
  final starts = <int>{}, ends = <int>{}, seen = <(int, int)>{};
  final accepted = <ScoreArc>[];
  for (final a in candidates) {
    if (ends.contains(a.first) ||
        starts.contains(a.last) ||
        !seen.add((a.first, a.last))) {
      continue;
    }
    accepted.add(a);
    starts.add(a.first);
    ends.add(a.last);
  }
  return accepted..sort(
    (a, b) => a.first == b.first
        ? a.last.compareTo(b.last)
        : a.first.compareTo(b.first),
  );
}

/// A counted H-shaped rest supplies one optical box for several full measures.
/// Adjacent H signs retain independent counts even when the silence is uninterrupted.
List<RestRun> _printedRests(ScoreDraft draft) {
  final tokens = scoreTokens(draft.text), boxes = draft.noteBounds;
  final result = <RestRun>[];
  for (var i = 0; i < math.min(tokens.length, boxes.length);) {
    if (!tokens[i].group(0)!.startsWith('0:')) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < tokens.length &&
        j < boxes.length &&
        boxes[j] == boxes[i] &&
        tokens[j].group(0) == tokens[i].group(0) &&
        draft.text
            .substring(tokens[j - 1].end, tokens[j].start)
            .contains(RegExp('[|｜]'))) {
      j++;
    }
    if (j - i >= 2) result.add(RestRun(i, j - i));
    i = j;
  }
  return result;
}

ScoreDraft _completePrintedMarks(
  Uint8List gray,
  int width,
  int height,
  ScoreDraft input,
) {
  final rests = _printedRests(input);
  var draft = input;
  // The count on an H rest is measured in bars; its duration follows the
  // prevailing meter of the surrounding written measures.
  if (rests.isNotEmpty) {
    final hidden = {
      for (final r in rests)
        for (var i = r.first; i < r.first + r.count; i++) i,
    };
    final votes = <double, int>{};
    for (final row in _barReads(input)) {
      for (final bar in row) {
        if (bar.count > 0 &&
            !hidden.contains(bar.offset) &&
            bar.beats >= 1 &&
            bar.beats <= 16) {
          votes.update(bar.beats, (v) => v + 1, ifAbsent: () => 1);
        }
      }
    }
    if (votes.isNotEmpty) {
      final best = votes.entries.reduce((a, b) => a.value >= b.value ? a : b);
      if (best.value >= 2 &&
          best.key != 4 &&
          best.value * 2 > votes.values.fold(0, (a, b) => a + b)) {
        final tokens = scoreTokens(input.text);
        var text = input.text;
        final duration = best.key == best.key.roundToDouble()
            ? best.key.toInt().toString()
            : best.key.toString();
        for (final i in hidden.toList()..sort((a, b) => b.compareTo(a))) {
          text = text.replaceRange(
            tokens[i].start,
            tokens[i].end,
            '0:$duration',
          );
        }
        draft = ScoreDraft(
          text,
          input.message,
          input.noteBounds,
          input.aspectRatio,
          input.review,
          input.tonic,
          input.alternatives,
          input.pixelChecked,
        );
      }
    }
  }
  final arcs = _detectPhotoArcs(gray, width, height, draft),
      flags = {...draft.review};
  if (arcs.any((a) => a.kind == ArcKind.tie)) {
    try {
      final notes = Score.parse(draft.text, allowUnknown: true).notes;
      for (final a in arcs) {
        if (a.kind == ArcKind.tie &&
            a.last < notes.length &&
            notes[a.first].midi != notes[a.last].midi) {
          final suspect = flags.containsKey(a.first) ? a.first : a.last;
          flags.putIfAbsent(suspect, () => '延音线两端音高不同，请核准八度点与变音记号');
        }
      }
    } on FormatException {
      /* Other unreadable notes remain editable. */
    }
  }
  return draft.withMarks(arcs, rests, flags: flags);
}

Future<ScoreDraft> readCloudPrintedMarks(
  ui.Image page,
  ScoreDraft draft,
) async {
  final width = page.width, height = page.height;
  final data = await page.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return draft;
  final rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  return Isolate.run(() {
    final gray = Uint8List(width * height);
    for (var i = 0; i < gray.length; i++) {
      final p = i * 4;
      gray[i] =
          (255 -
                  rgba[p + 3] +
                  .299 * rgba[p] +
                  .587 * rgba[p + 1] +
                  .114 * rgba[p + 2])
              .round()
              .clamp(0, 255);
    }
    return _completePrintedMarks(gray, width, height, draft);
  });
}

Future<ScoreDraft> readScoreImage(String path) async {
  final pixels = await _readScorePixels(path);
  final templates = await rootBundle.loadString('assets/digits.json');
  final models = await AudioDevice.modelDirectory(
    const ['staff-encoder', 'staff-decoder'],
    const [52861122, 47356003],
  );
  return Isolate.run(
    () => recognize(
      pixels.rgba.materialize().asUint8List(),
      pixels.width,
      pixels.height,
      templates,
      staffModels: models,
    ),
  );
}

// Release the Flutter image and codec before loading models or analyzing the page.
Future<({TransferableTypedData rgba, int width, int height})> _readScorePixels(
  String path,
) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(path);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final scale = math.min(
        1.0,
        2200 / math.max(descriptor.width, descriptor.height),
      );
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final im = frame.image;
          final pixels = await im.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (pixels == null) throw const FormatException('无法读取这张图片');
          final data = pixels.buffer.asUint8List(
            pixels.offsetInBytes,
            pixels.lengthInBytes,
          );
          return (
            rgba: TransferableTypedData.fromList([data]),
            width: im.width,
            height: im.height,
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

ScoreDraft reconcileScoreReads(ScoreDraft cloud, ScoreDraft local) =>
    _chooseLayout(cloud, local);

class _Box {
  _Box(this.x, this.y);
  int x, y, right = 0, bottom = 0, area = 0;
  int get w => right - x + 1;
  int get h => bottom - y + 1;
  double get cx => (x + right) / 2;
  double get cy => (y + bottom) / 2;
  String glyph = '';
  double score = 0;
}

List<_Box> _components(Uint8List ink, int width, int height) {
  final seen = Uint8List.fromList(ink);
  final queue = Int32List(width * height);
  final regions = <_Box>[];
  for (var i = 0; i < seen.length; i++) {
    if (seen[i] == 0) continue;
    var start = 0, end = 1;
    queue[0] = i;
    seen[i] = 0;
    final b = _Box(i % width, i ~/ width);
    while (start < end) {
      final p = queue[start++], px = p % width, py = p ~/ width;
      b.area++;
      b.x = math.min(b.x, px);
      b.right = math.max(b.right, px);
      b.y = math.min(b.y, py);
      b.bottom = math.max(b.bottom, py);
      for (var dy = -1; dy <= 1; dy++) {
        final yy = py + dy;
        if (yy < 0 || yy >= height) continue;
        for (var dx = -1; dx <= 1; dx++) {
          final xx = px + dx;
          if (xx < 0 || xx >= width) continue;
          final at = yy * width + xx;
          if (seen[at] != 0) {
            seen[at] = 0;
            queue[end++] = at;
          }
        }
      }
    }
    if (b.area >= 2) regions.add(b);
  }
  return regions;
}

ScoreDraft recognize(
  Uint8List rgba,
  int w,
  int h,
  String templates, {
  String? staffModels,
}) {
  final gray = Uint8List(w * h), summed = Int32List((w + 1) * (h + 1));
  for (var y = 0; y < h; y++) {
    var row = 0;
    for (var x = 0; x < w; x++) {
      final k = y * w + x, i = 4 * k, alpha = rgba[i + 3] / 255;
      // rawRgba is premultiplied; composite transparency against a white page.
      gray[k] =
          (255 * (1 - alpha) +
                  .299 * rgba[i] +
                  .587 * rgba[i + 1] +
                  .114 * rgba[i + 2])
              .round()
              .clamp(0, 255);
      row += gray[k];
      summed[(y + 1) * (w + 1) + x + 1] = summed[y * (w + 1) + x + 1] + row;
    }
  }
  if (staffModels != null) {
    final staff = _readPrintedStaff(gray, w, h, staffModels);
    if (staff != null) return staff;
  }
  final ink = Uint8List(w * h), radius = math.max(12, math.min(w, h) ~/ 18);
  for (var y = 0; y < h; y++) {
    final top = math.max(0, y - radius), bottom = math.min(h, y + radius + 1);
    for (var x = 0; x < w; x++) {
      final l = math.max(0, x - radius), r = math.min(w, x + radius + 1);
      final sum =
          summed[bottom * (w + 1) + r] -
          summed[top * (w + 1) + r] -
          summed[bottom * (w + 1) + l] +
          summed[top * (w + 1) + l];
      if (gray[y * w + x] < sum / ((bottom - top) * (r - l)) * .89 - 5) {
        ink[y * w + x] = 1;
      }
    }
  }
  final staff = _staffDraft(ink, gray, w, h);
  if (staff != null) return staff;
  final atlas = (jsonDecode(templates) as List).cast<List>();
  final photo = _photoDraft(gray, w, h, atlas);
  if (photo != null) {
    final layout = _chooseLayout(
      photo,
      _photoDraft(gray, w, h, atlas, extensionLayout: true) ?? photo,
      beforePixelCheck: true,
    );
    final digits = [
      for (final ref in atlas)
        if (ref[0] is int &&
            ref[0] < 8 &&
            (ref.length < 4 || ref[3] != 'clean'))
          _Stencil(ref),
    ];
    final marked = _completePrintedMarks(
      gray,
      w,
      h,
      _verifyPhotograph(layout, gray, w, h, digits),
    );
    return _pairPrintedRows(marked, gray, w, h);
  }
  final shapes = _components(ink, w, h);
  final refs = atlas.where((r) => r[0] is int && r[0] < 8).toList();
  final candidates = <_Box>[];
  for (final b in shapes) {
    if (b.h < 7 ||
        b.w < 2 ||
        b.w / b.h < .115 ||
        b.w / b.h > 1.2 ||
        b.area < 12 ||
        b.area / (b.w * b.h) > .91) {
      continue;
    }
    final sample = List<int>.generate(384, (i) {
      final px = b.x + ((i % 16 + .5) * b.w / 16).floor(),
          py = b.y + ((i ~/ 16 + .5) * b.h / 24).floor();
      return ink[py * w + px];
    });
    for (final ref in refs) {
      final map = ref[2] as String;
      var intersection = 0, union = 0;
      for (var i = 0; i < 384; i++) {
        final bit = map.codeUnitAt(i) - 48;
        intersection += bit & sample[i];
        union += bit | sample[i];
      }
      final shape = intersection / math.max(1, union);
      final score = shape - .12 * math.log(b.w / b.h / (ref[1] as num)).abs();
      if (score > b.score) {
        b.score = score;
        b.glyph = ref[0].toString();
      }
    }
    // Sans-serif 1 often has no foot: a narrow, straight lower stem and a
    // short flag to its left at the top. Bars have no flag, 7 has a sloped stem.
    final column = List.generate(16, (x) {
      var count = 0;
      for (var y = 10; y < 22; y++) {
        count += sample[y * 16 + x];
      }
      return count;
    });
    final stem = column.indexWhere((count) => count >= 11);
    if (b.w / b.h < .57 &&
        stem >= 6 &&
        column.take(stem - 2).every((count) => count <= 2) &&
        List.generate(
              9,
              (y) => sample.sublist(y * 16, y * 16 + stem - 2).contains(1),
            ).where((hit) => hit).length >=
            2) {
      b.glyph = '1';
      b.score = math.max(b.score, .70);
    }
    if (b.score > .42) candidates.add(b);
  }
  candidates.sort((a, b) => a.cy.compareTo(b.cy));
  final rows = <List<_Box>>[];
  for (final b in candidates) {
    List<_Box>? match;
    for (final group in rows.reversed) {
      final ref = group.first;
      if ((ref.cy - b.cy).abs() < .49 * ref.h &&
          b.h / ref.h > .59 &&
          b.h / ref.h < 1.65) {
        match = group;
        break;
      }
    }
    if (match == null) {
      rows.add([b]);
    } else {
      match.add(b);
    }
  }
  final lines = <String>[];
  final noteBounds = <ui.Rect>[];
  var doubtful = 0;
  final review = <int, String>{};
  for (final group in rows) {
    if (group.where((b) => b.score >= .53).length <
        (rows.length == 1 ? 1 : 2)) {
      continue;
    }
    group.sort((a, b) => a.x.compareTo(b.x));
    final heights = group.map((b) => b.h).toList()..sort();
    final unit = heights[heights.length ~/ 2].toDouble();
    final mid = group.map((b) => b.cy).reduce((a, b) => a + b) / group.length;
    final barsAndDashes = shapes.where(
      (b) =>
          !group.contains(b) &&
          (b.cy - mid).abs() < .47 * unit &&
          ((b.h >= unit * .76 && b.h >= b.w * 4) ||
              (b.w >= unit * .38 && b.h < unit * .23 && b.w > b.h * 2.4)),
    );
    final ordered = [...group, ...barsAndDashes]
      ..sort((a, b) => a.x.compareTo(b.x));
    final tokens = <String>[];
    for (final b in ordered) {
      if (!group.contains(b)) {
        final mark = b.h > b.w ? '|' : '-';
        if (tokens.isNotEmpty && !(mark == '|' && tokens.last == '|')) {
          tokens.add(mark);
        }
        continue;
      }
      var token = b.glyph;
      if (b.score < .65) review[noteBounds.length] = '数字轮廓不清晰';
      if (b.score < .53) {
        token = '?';
        doubtful++;
      } else if (b.score < .65) {
        doubtful++;
      }
      var under = 0, upper = 0, lower = 0, dotted = false;
      for (final mark in shapes) {
        if (identical(mark, b)) continue;
        final vertical = mark.cy - b.cy;
        if (mark.w > unit * .38 &&
            mark.h < unit * .20 &&
            mark.w > mark.h * 2.4 &&
            mark.x <= b.cx &&
            mark.right >= b.cx &&
            vertical > unit * .44 &&
            vertical < unit * 1.05) {
          under++;
          continue;
        }
        if (mark.h > unit * .33 ||
            mark.w > unit * .34 ||
            mark.area < 2 ||
            mark.w / mark.h < .45 ||
            mark.w / mark.h > 2.0) {
          continue;
        }
        if ((mark.cx - b.cx).abs() < math.max(.23 * unit, b.w * .47)) {
          if (mark.bottom < b.y && b.y - mark.bottom < unit * .75) upper++;
          if (mark.y > b.bottom && mark.y - b.bottom < unit * .87) lower++;
        } else if (mark.x > b.right &&
            mark.x - b.right < .42 * unit &&
            vertical.abs() < .26 * unit) {
          dotted = true;
        }
      }
      if (token != '0' && token != '?') {
        token += ("'" * upper.clamp(0, 2)) + (',' * lower.clamp(0, 2));
      }
      token += '/' * under.clamp(0, 3);
      if (dotted) token += '·';
      tokens.add(token);
      noteBounds.add(
        ui.Rect.fromLTRB(
          b.x / w,
          b.y / h,
          (b.right + 1) / w,
          (b.bottom + 1) / h,
        ),
      );
    }
    if (tokens.isNotEmpty) lines.add(tokens.join(' '));
  }
  if (lines.isEmpty) {
    throw const FormatException('没有找到清晰的音符行。请裁出正对的印刷谱行，或在下方手动输入');
  }
  final message = doubtful > 0 ? '有 $doubtful 个字形需要核对。' : '请核对调号、八度点和时值线。';
  final marked = _completePrintedMarks(
    gray,
    w,
    h,
    ScoreDraft(lines.join('\n'), '简谱草稿 · $message', noteBounds, w / h, review),
  );
  return _pairPrintedRows(marked, gray, w, h);
}

// A five-line staff gives an explicit spatial pitch scale. This reader targets
// horizontal treble exercises, with an editable rhythm estimate.
ScoreDraft? _staffDraft(Uint8List ink, Uint8List gray, int w, int h) {
  final bands = <int>[];
  for (var y = 0; y < h; y++) {
    var covered = 0;
    for (var x = 0; x < w; x++) {
      covered += ink[y * w + x];
    }
    if (covered < w * .53) continue;
    if (bands.isNotEmpty && y - bands.last <= 2) {
      bands[bands.length - 1] = y;
    } else {
      bands.add(y);
    }
  }
  final lines = <String>[];
  final noteBounds = <ui.Rect>[];
  final rows = <_PrintedRow>[];
  for (var j = 0; j + 4 < bands.length; j++) {
    final gap = (bands[j + 4] - bands[j]) / 4;
    if (gap < 3 ||
        List.generate(
          4,
          (i) => bands[j + i + 1] - bands[j + i],
        ).any((d) => (d - gap).abs() > gap * .24)) {
      continue;
    }
    final top = bands[j], bottom = bands[j + 4];
    j += 4;
    final y0 = math.max(0, (top - 3 * gap).floor()),
        y1 = math.min(h - 1, (bottom + 3 * gap).ceil());
    final heads = Uint8List(w * (y1 - y0 + 1));
    for (var y = y0; y <= y1; y++) {
      if (bands.any((p) => (p - y).abs() <= math.max(1, gap * .13))) continue;
      var x = 0;
      while (x < w) {
        if (ink[y * w + x] == 0) {
          x++;
          continue;
        }
        final left = x;
        while (x < w && ink[y * w + x] != 0) {
          x++;
        }
        if (x - left < .57 * gap || x - left > 1.80 * gap) continue;
        for (var xx = left; xx < x; xx++) {
          heads[(y - y0) * w + xx] = 1;
        }
      }
    }
    // Join notehead halves across erased staff rows.
    for (var x = 0; x < w; x++) {
      var prev = -100;
      for (var y = 0; y <= y1 - y0; y++) {
        if (heads[y * w + x] == 0) continue;
        if (y - prev <= math.max(4, gap * .47)) {
          for (var yy = prev + 1; yy < y; yy++) {
            heads[yy * w + x] = 1;
          }
        }
        prev = y;
      }
    }
    final boxes =
        _components(heads, w, y1 - y0 + 1)
            .where(
              (b) =>
                  b.w >= .66 * gap &&
                  b.w <= 1.9 * gap &&
                  b.h >= .42 * gap &&
                  b.h <= 1.28 * gap,
            )
            .toList()
          ..sort((a, b) => a.x.compareTo(b.x));
    var staffStart = 0;
    while (staffStart < w && ink[top * w + staffStart] == 0) {
      staffStart++;
    }
    final tokens = <String>[];
    var onsetX = -100.0;
    final chord = <int>[];
    var duration = '';
    for (final b in boxes) {
      if (b.cx < staffStart + gap * 3) continue;
      final cy = b.cy + y0, step = ((bottom - cy) / (gap / 2)).round();
      final scale = 2 + step; // E4 on the bottom line.
      const steps = [0, 2, 4, 5, 7, 9, 11];
      final midi = 60 + 12 * (scale / 7).floor() + steps[scale % 7];
      if (midi < 45 || midi > 95) continue;
      final hollow =
          ink[cy.round() * w + b.cx.round()] == 0 &&
          !bands.any((p) => (p - cy).abs() < 1.2);
      final box = ui.Rect.fromLTRB(
        b.x / w,
        (b.y + y0) / h,
        (b.right + 1) / w,
        (b.bottom + y0 + 1) / h,
      );
      if (b.cx - onsetX < gap * .73 && chord.isNotEmpty) {
        if (chord.contains(midi)) continue;
        chord.add(midi);
        chord.sort();
        tokens.last = '[${chord.map(noteName).join('+')}]$duration';
        noteBounds.last = noteBounds.last.expandToInclude(box);
      } else {
        onsetX = b.cx;
        chord
          ..clear()
          ..add(midi);
        duration = hollow ? ':2' : '';
        tokens.add('${noteName(midi)}$duration');
        noteBounds.add(box);
      }
    }
    if (tokens.isNotEmpty) {
      lines.add(tokens.join(' '));
      var right = w - 1;
      while (right > staffStart && ink[top * w + right] == 0) {
        right--;
      }
      rows.add((
        left: staffStart / w,
        right: right / w,
        gap: gap / h,
        mids: [(top + bottom) / (2 * h)],
      ));
    }
  }
  if (lines.isEmpty) return null;
  final draft = ScoreDraft(
    lines.join('\n'),
    '高音谱表草稿 · 按自然音读取，请校对调号、升降号、休止及拍长。',
    noteBounds,
    w / h,
    {for (var i = 0; i < noteBounds.length; i++) i: '请核对调号、变音与时值'},
    null,
    const {},
    false,
    const [],
    const [],
    const StaffSignature(),
  );
  return _pairPrintedRows(draft, gray, w, h, staves: rows);
}
