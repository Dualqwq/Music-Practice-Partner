part of 'reader.dart';

typedef _PrintedRow = ({
  double left,
  double right,
  double gap,
  List<double> mids,
});
typedef _VoiceLine = ({
  String text,
  int start,
  List<ui.Rect> boxes,
  _PrintedRow row,
});

// A connecting barline is evidence of simultaneous staves. Aligned margins
// alone are common in consecutive systems of a single melody.
bool _printedTogether(
  _VoiceLine a,
  _VoiceLine b,
  Uint8List gray,
  int w,
  int h,
  bool staff,
) {
  final gap = (a.row.gap + b.row.gap) / 2, dx = gap * h / w;
  final left = math.max(a.row.left, b.row.left),
      right = math.min(a.row.right, b.row.right);
  if (right <= left || gap <= 0) return false;
  double middle(_PrintedRow r, double x) =>
      r.mids[(x * (r.mids.length - 1)).round().clamp(0, r.mids.length - 1)];
  final distance = (middle(b.row, .5) - middle(a.row, .5)) / gap;
  if (distance < (staff ? 5 : .9) || distance > (staff ? 18 : 5)) return false;
  if (!staff &&
      distance < 1.85 &&
      a.boxes.length >= 3 &&
      a.boxes.length == b.boxes.length &&
      Iterable<int>.generate(a.boxes.length).every(
        (i) => (a.boxes[i].center.dx - b.boxes[i].center.dx).abs() < .6 * dx,
      )) {
    return true;
  }
  if ((a.row.left - b.row.left).abs() > 4 * dx ||
      (a.row.right - b.row.right).abs() > 4 * dx) {
    return false;
  }
  // The left system line may precede the first numbered glyph by several spaces.
  for (final edge in [left, right]) {
    final flank = (gap * h * .65)
        .round()
        .clamp(3, math.max<int>(3, w ~/ 6))
        .toInt();
    final start = ((edge - (staff ? 2 : 4) * dx) * w)
        .round()
        .clamp(flank, w - 1 - flank)
        .toInt();
    final end = ((edge + 2 * dx) * w)
        .round()
        .clamp(flank, w - 1 - flank)
        .toInt();
    for (var x = start; x <= end; x++) {
      final y1 = ((middle(a.row, x / w) + (staff ? 2 * a.row.gap : 0)) * h)
          .round()
          .clamp(0, h - 1);
      final y2 = ((middle(b.row, x / w) - (staff ? 2 * b.row.gap : 0)) * h)
          .round()
          .clamp(0, h - 1);
      if (y2 - y1 < 4) continue;
      var ink = 0;
      for (var y = y1; y <= y2; y++) {
        final at = y * w + x;
        final center = math.min(gray[at], math.min(gray[at - 1], gray[at + 1]));
        final paper = math.min(gray[at - flank], gray[at + flank]);
        if (paper - center >= 30) ink++;
      }
      if (ink >= .82 * (y2 - y1 + 1)) return true;
    }
  }
  return false;
}

/// Align each linked system by musical time. A new note in one voice can fall
/// halfway through a held note (or a rest) in the other.
ScoreDraft _pairPrintedRows(
  ScoreDraft draft,
  Uint8List gray,
  int w,
  int h, {
  List<_PrintedRow>? staves,
}) {
  final lines = draft.text.split('\n');
  if (lines.length < 2 || w < 8 || h < 8) return draft;
  final rows = <_VoiceLine>[];
  var start = 0;
  for (final line in lines) {
    final count = scoreTokens(line).length;
    if (count == 0 || start + count > draft.noteBounds.length) return draft;
    final boxes = draft.noteBounds.sublist(start, start + count);
    final heights = boxes.map((b) => b.height).toList()..sort();
    final centers = boxes.map((b) => b.center.dy).toList()..sort();
    rows.add((
      text: line,
      start: start,
      boxes: boxes,
      row:
          staves?[rows.length] ??
          (
            left: boxes.first.left,
            right: boxes.last.right,
            gap: heights[count ~/ 2],
            mids: [centers[count ~/ 2]],
          ),
    ));
    start += count;
  }
  if (start != draft.noteBounds.length) return draft;
  final linked = [
    false,
    for (var i = 1; i < rows.length; i++)
      _printedTogether(rows[i - 1], rows[i], gray, w, h, staves != null),
    false,
  ];
  if (!linked.contains(true)) return draft;
  final written = <String>[],
      bounds = <ui.Rect>[],
      flags = <int, String>{},
      alternatives = <int, String>{};
  final first = List.filled(start, -1),
      last = List.filled(start, -1),
      rests = <bool>[];
  final tonic = draft.tonic == null
      ? 62
      : Score.parse('1=${draft.tonic} 1').notes.first.midi!;
  void record(List<int> source, {bool silent = false}) {
    final index = bounds.length;
    bounds.add(
      source
          .map((n) => draft.noteBounds[n])
          .reduce((a, b) => a.expandToInclude(b)),
    );
    rests.add(silent);
    for (final n in source) {
      if (first[n] < 0) first[n] = index;
      last[n] = index;
      if (draft.review[n] case final reason?) flags[index] = reason;
    }
    final alternative = source.length == 1
        ? draft.alternatives[source.first]
        : null;
    if (alternative != null) alternatives[index] = alternative;
  }

  bool join(_VoiceLine top, _VoiceLine bottom) {
    Score read(_VoiceLine r) =>
        Score.parse(r.text, tonic: tonic, staff: draft.staff, keepMarks: true);
    late Score upper, lower;
    try {
      upper = read(top);
      lower = read(bottom);
    } on FormatException {
      return false;
    }
    const eps = 1e-7;
    if (upper.notes.length != top.boxes.length ||
        lower.notes.length != bottom.boxes.length ||
        upper.measures.length != lower.measures.length ||
        Iterable<int>.generate(upper.measures.length).any(
          (i) =>
              (upper.measures[i].toBeat - lower.measures[i].toBeat).abs() > eps,
        )) {
      return false;
    }
    String slot(ScoreNote n, bool held) {
      if (n.midi == null) return '0';
      final sig = n.staff ?? StaffSignature.forTonic(tonic);
      final names = draft.staff == null
          ? [
              for (final pitch in sig.writtenPitches(n))
                _numberedVoicePitch(sig, pitch, tonic),
            ]
          : sig.spell(n);
      final head = names.join('+');
      return held ? '=$head' : n.ornament?.around(head) ?? head;
    }

    var i = 0, j = 0, bar = 0;
    var now = 0.0, upperStart = 0.0, lowerStart = 0.0;
    final tokens = <String>[];
    while (i < upper.notes.length &&
        j < lower.notes.length &&
        bar < upper.measures.length) {
      final a = upper.notes[i],
          b = lower.notes[j],
          ea = upperStart + a.beats,
          eb = lowerStart + b.beats;
      final barEnd = upper.measures[bar].toBeat,
          end = math.min(barEnd, math.min(ea, eb));
      final duration = end - now;
      tokens.add(
        '[${slot(b, now > lowerStart + eps)}&${slot(a, now > upperStart + eps)}]'
        '${(duration - 1).abs() < eps ? '' : ':${staffBeatText(duration)}'}',
      );
      record([
        top.start + i,
        bottom.start + j,
      ], silent: a.midi == null && b.midi == null);
      if (end >= ea - eps) {
        i++;
        upperStart = ea;
      }
      if (end >= eb - eps) {
        j++;
        lowerStart = eb;
      }
      if (end >= barEnd - eps) {
        tokens.add('|');
        bar++;
      }
      now = end;
    }
    written.add(tokens.join(' '));
    return true;
  }

  var paired = false;
  for (var r = 0; r < rows.length; r++) {
    final row = rows[r];
    if (!linked[r] &&
        linked[r + 1] &&
        !linked[r + 2] &&
        join(row, rows[r + 1])) {
      paired = true;
      r++;
      continue;
    }
    written.add(row.text);
    final tokens = scoreTokens(row.text);
    for (var k = 0; k < row.boxes.length; k++) {
      record([
        row.start + k,
      ], silent: RegExp(r'^[0Rr]').hasMatch(tokens[k][0]!));
    }
  }
  if (!paired) return draft;
  final restRuns = {
    for (final run in draft.rests)
      if (last[run.first + run.count - 1] == first[run.first] + run.count - 1 &&
          rests
              .getRange(first[run.first], first[run.first] + run.count)
              .every((s) => s))
        (first[run.first], run.count),
  };
  return ScoreDraft(
    written.join('\n'),
    '${draft.message} 已区分高、低声部。',
    bounds,
    draft.aspectRatio,
    flags,
    draft.tonic,
    alternatives,
    draft.pixelChecked,
    _distinctPrintedArcs([
      for (final arc in draft.arcs)
        if (first[arc.first] < last[arc.last])
          ScoreArc(first[arc.first], last[arc.last], arc.kind),
    ]),
    [for (final (start, count) in restRuns) RestRun(start, count)],
    draft.staff,
  );
}

String _numberedVoicePitch(StaffSignature sig, WrittenPitch pitch, int tonic) {
  final n = sig.numbered(pitch, tonic);
  if (n.alteration.abs() > 1) {
    return sig.spellDegree(pitch.degree, pitch.accidental);
  }
  return '${n.alteration < 0 ? 'b' : '#' * n.alteration}${n.digit}${(n.octave < 0 ? ',' : '.') * n.octave.abs()}';
}
