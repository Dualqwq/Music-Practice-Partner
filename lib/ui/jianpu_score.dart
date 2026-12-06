import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import '../audio/music.dart';
import 'style.dart';
part 'staff_score.dart';
part 'score_curves.dart';

({String digit, String sign, int octave}) _printedPitch(
  StaffSignature key,
  WrittenPitch pitch,
  int tonic, {
  bool natural = false,
}) {
  final degree = key.numbered(pitch, tonic);
  return (
    digit: '${degree.digit}',
    octave: degree.octave,
    sign: degree.alteration > 0
        ? '♯' * degree.alteration
        : degree.alteration < 0
        ? '♭' * -degree.alteration
        : natural
        ? '♮'
        : '',
  );
}

class JianpuGlyph {
  JianpuGlyph(
    this.mark,
    this.digit,
    this.sign,
    this.octave,
    this.beams,
    this.dots,
    this.holds,
    this.beat,
    this.durationLabel,
    this.barAfter, {
    this.ornament,
    this.tonic = 62,
    required this.keySignature,
    this.graceStep = 18,
    this.tupletStart,
    this.restCount = 0,
    this.companion,
    this.staff,
    this.positions = const [],
    this.accidentals = const [],
    this.upperVoices = const [],
  });
  final ScoreMark mark;
  final String digit, sign, durationLabel;
  final int octave, beams, dots, holds;
  final double beat;
  final bool barAfter;
  final Ornament? ornament;
  final int tonic;
  final StaffSignature keySignature;
  final double graceStep;
  final int? tupletStart;
  final int restCount;
  final JianpuGlyph? companion;
  final StaffSignature? staff;
  final List<int> positions;
  final List<int?> accidentals;
  final List<({String digit, String sign, int octave})> upperVoices;
  int get beamGroup {
    final meter = keySignature;
    final pulse =
        4 /
        meter.denominator *
        (meter.numerator > 3 && meter.numerator % 3 == 0 ? 3 : 1);
    return ((beat + 1e-8) / pulse).floor();
  }

  double get roof {
    var height = 6.0 * math.max(0, octave) + (ornament?.kind != null ? 16 : 0);
    if (ornament case final o?) {
      for (final n in [...o.before, ...o.after]) {
        height = math.max(
          height,
          5.0 + 3 * math.max(0, (n.midi - tonic) ~/ 12),
        );
      }
    }
    for (final voice in upperVoices) {
      height += 25 + 6.0 * voice.octave.abs();
    }
    return height;
  }

  String get ornamentsLabel => [
    if (ornament?.before.isNotEmpty == true)
      '前倚音 ${ornament!.before.map((p) => p.spelling).join(' ')}',
    if (ornament?.kind case final k?) k.label,
    if (ornament?.after.isNotEmpty == true)
      '后倚音 ${ornament!.after.map((p) => p.spelling).join(' ')}',
  ].join('，');

  double get _leading => staff != null
      ? 15.0 +
            7 * accidentals.whereType<int>().length +
            graceStep * (ornament?.before.length ?? 0)
      : (sign.isEmpty ? 18 : 23) + graceStep * (ornament?.before.length ?? 0);
  double get leading =>
      restCount > 1 ? 43 : math.max(_leading, companion?._leading ?? 0);
  double get width => restCount > 1
      ? 94
      : leading + math.max(_trailing, companion?._trailing ?? 0);
  double get _trailing => staff != null
      ? 16 +
            graceStep * (ornament?.after.length ?? 0) +
            (barAfter ? 10 : 0) +
            (mark.beats >= 2 ? 8 : 0)
      : 13 +
            8 * math.sqrt(math.min(1, mark.beats)) +
            dots * 6 +
            holds * 24 +
            graceStep * (ornament?.after.length ?? 0) +
            (durationLabel.isEmpty
                ? 0
                : math.max(29.0, durationLabel.length * 7.0)) +
            (barAfter ? 15 : 0);

  factory JianpuGlyph.from(
    Score score,
    ScoreMark mark,
    String source,
    double beat,
    bool barAfter, {
    double availableWidth = double.infinity,
    StaffSignature? staff,
    Map<int, int>? barAccidentals,
    int? tupletStart,
    int restCount = 0,
    JianpuGlyph? companion,
  }) {
    var digit = mark.spelling.startsWith('?') ? '?' : '0',
        sign = '',
        octave = 0;
    final note = score.notes[mark.event];
    final tonic = note.head?.tonic ?? score.tonic;
    final key = staff ?? note.staff ?? StaffSignature.forTonic(tonic);
    final written = key.writtenPitches(note);
    if (mark.isHold) {
      digit = note.midi == null ? '0' : '–';
    } else if (written.isNotEmpty) {
      final printed = _printedPitch(
        key,
        written.first,
        tonic,
        natural: written.length == 1 && note.head?.natural == true,
      );
      digit = printed.digit;
      octave = printed.octave;
      sign = printed.sign;
    }
    var beams = 0, dots = 0, holds = 0;
    var label = '';
    var standard = false;
    for (var b = 0; b <= 6 && !standard; b++) {
      for (var d = 0; d <= 2; d++) {
        final length = (1 / (1 << b)) * (2 - 1 / (1 << d));
        if ((length - mark.beats).abs() < .00000001) {
          beams = b;
          dots = d;
          standard = true;
          break;
        }
      }
    }
    if (!standard && tupletStart != null && staff == null) {
      final d = _staffDuration(mark.beats);
      if (d.triplet) {
        standard = true;
        beams = d.flags;
        dots = d.dots;
        holds = math.max(0, d.base.toInt() - 1);
      }
    }
    if (!standard) {
      if (mark.beats == mark.beats.roundToDouble() &&
          mark.beats <= 8 &&
          59 + 24 * (mark.beats - 1) <= availableWidth) {
        holds = mark.beats.toInt() - 1;
      } else {
        final exact = mark.spelling.split(':');
        label = exact.length == 2
            ? exact.last
            : double.parse(mark.beats.toStringAsPrecision(5)).toString();
        if (label.length > 10) {
          label = '≈${double.parse(mark.beats.toStringAsPrecision(4))}';
        }
      }
    }
    final ornament = mark.isHold
        ? null
        : note.ornament ?? note.voices?.displayOrnament;
    final groups =
        (ornament?.before.length ?? 0) + (ornament?.after.length ?? 0);
    final graceStep = groups == 0
        ? 18.0
        : math.min(
            18.0,
            math.max(1.0, availableWidth - 65 - holds * 24 - dots * 6) / groups,
          );
    return JianpuGlyph(
      mark,
      digit,
      sign,
      octave,
      beams,
      dots,
      holds,
      beat,
      label,
      barAfter,
      ornament: ornament,
      tonic: tonic,
      keySignature: key,
      graceStep: graceStep,
      tupletStart: tupletStart,
      restCount: restCount,
      companion: companion,
      staff: staff,
      upperVoices: [
        if (!mark.isHold && staff == null)
          for (var i = 1; i < written.length; i++)
            _printedPitch(
              key,
              written[i],
              tonic,
              natural: i == written.length - 1 && note.head?.natural == true,
            ),
      ],
      positions: staff == null
          ? const []
          : [for (final p in written) p.degree - staff.bottomDegree],
      accidentals: staff == null
          ? const []
          : [
              for (final p in written)
                () {
                  final previous =
                      barAccidentals?[p.degree] ?? staff.alteration(p.degree);
                  barAccidentals?[p.degree] = p.accidental;
                  if (!mark.isHold &&
                      note.printedAccidental != null &&
                      p == written.last) {
                    return note.printedAccidental;
                  }
                  return previous == p.accidental ? null : p.accidental;
                }(),
            ],
    );
  }
}

class PlacedGlyph {
  const PlacedGlyph(this.glyph, this.x, this.bounds);
  final JianpuGlyph glyph;
  final double x;
  final Rect bounds;
}

class JianpuLine {
  JianpuLine(
    this.notes,
    this.y,
    this.height, [
    this.arcs = const [],
    this.lower,
    this.curveSides = const {},
  ]);
  final JianpuLine? lower;
  final Map<ScoreArc, bool> curveSides;
  double get systemHeight => height + (lower == null ? 0 : lower!.height + 2);
  final List<({ScoreArc arc, int lane})> arcs;
  final List<PlacedGlyph> notes;
  final double y, height;
  late final engraving = LineEngraving(this);
  double staffY(int position) => y + _staffY(position);

  Rect staffNoteTarget(PlacedGlyph note) {
    final glyph = note.glyph, positions = glyph.positions;
    var top = y - 8, bottom = y + 8;
    if (positions.isNotEmpty) {
      top = staffY(positions.last);
      bottom = staffY(positions.first);
      if (engraving.stems[note] case final stem?) {
        top = math.min(top, stem.tip.dy);
        bottom = math.max(bottom, stem.tip.dy);
      }
    }
    return Rect.fromLTRB(note.x - 14, top - 7, note.x + 14, bottom + 7);
  }
}

JianpuLine _fitLine(JianpuLine row) {
  final marks = row.engraving;
  final above = math.max(0.0, 5 - marks.top);
  final below = math.max(0.0, marks.bottom + 5 - row.height);
  if (above + below < .001) return row;
  final height = row.height + above + below;
  return JianpuLine(
    [
      for (final p in row.notes)
        PlacedGlyph(
          p.glyph,
          p.x,
          Rect.fromLTWH(p.bounds.left, 0, p.bounds.width, height),
        ),
    ],
    row.y + above,
    height,
    row.arcs,
    row.lower,
    row.curveSides,
  );
}

class JianpuLayout {
  const JianpuLayout(this.lines);
  final List<JianpuLine> lines;

  factory JianpuLayout.arrange(
    Score score,
    String source,
    double width, {
    bool staffMode = false,
    bool spreadStaff = false,
    bool reflow = false,
    Map<int, int> multiRests = const {},
    Score? lowerVoice,
  }) {
    const inset = 10.0;
    double spacing(JianpuGlyph g) =>
        reflow &&
            g.ornament == null &&
            g.companion?.ornament == null &&
            g.durationLabel.isEmpty &&
            g.holds == 0 &&
            g.accidentals.whereType<int>().length <= 1
        ? (staffMode ? .82 : .88)
        : 1;
    final fallback = StaffSignature.forTonic(score.tonic);
    var signature = score.notes.firstOrNull?.staff ?? fallback;
    double headerWidth() => staffMode ? 43.0 + 7 * signature.fifths.abs() : 0.0;
    var room = math.max(1.0, width - inset * 2 - headerWidth());
    final barAccidentals = <int, int>{};
    final lowerAccidentals = <int, int>{};
    bool hasLower(int event) => lowerVoice?.notes[event].notation != null;
    final lines = <JianpuLine>[], marks = score.marks;
    final tuplets = _tupletMembership(marks);
    final lowerTuplets = lowerVoice == null
        ? const <int, int>{}
        : _tupletMembership(lowerVoice.marks);
    final hiddenRests = {
      for (final run in multiRests.entries)
        for (var i = 1; i < run.value; i++) run.key + i,
    };
    final endsInBar = RegExp(r'[|｜]\s*$').hasMatch(source);
    var beat = 0.0, used = 0.0;
    var row = <JianpuGlyph>[];
    void finish({bool justify = false}) {
      if (row.isEmpty) return;
      final top = row.fold(0.0, (n, g) => math.max(n, g.roof));
      final bottom = row.fold(
        0.0,
        (n, g) => math.max(n, 4.0 * g.beams + 6.0 * math.max(0, -g.octave)),
      );
      final first = row.first.mark, last = row.last.mark;
      var lanes = 0;
      final spans = <({ScoreArc arc, int lane})>[];
      final crossing =
          score.arcs
              .where(
                (a) =>
                    a.first <= last.event &&
                    (a.last > first.event ||
                        (a.last == first.event && !first.isHold)),
              )
              .toList()
            ..sort((a, b) => (a.last - a.first).compareTo(b.last - b.first));
      for (final a in crossing) {
        var lane = 0;
        while (lane < lanes &&
            spans.any(
              (s) =>
                  s.lane == lane &&
                  s.arc.first < a.last &&
                  s.arc.last > a.first,
            )) {
          lane++;
        }
        lanes = math.max(lanes, lane + 1);
        spans.add((arc: a, lane: lane));
      }
      final extent = staffMode ? _staffExtent(row, compact: reflow) : null;
      final y = extent?.top ?? 24.0 + top,
          height = extent == null ? y + 25 + bottom : y + extent.bottom;
      final gap = row.length <= 1
          ? 0.0
          : ((room - used) / (row.length - 1)).clamp(
              0.0,
              reflow && justify
                  ? double.infinity
                  : spreadStaff && row.length >= 5
                  ? 36.0
                  : 9.0,
            );
      var left = inset + headerWidth();
      final placed = <PlacedGlyph>[];
      for (final glyph in row) {
        final advance = math.min(glyph.width * spacing(glyph), room);
        placed.add(
          PlacedGlyph(
            glyph,
            left + glyph.leading * spacing(glyph),
            Rect.fromLTWH(left, 0, advance, height),
          ),
        );
        left += advance + gap;
      }
      JianpuLine? lower;
      if (row.first.companion != null) {
        final glyphs = [for (final g in row) g.companion!];
        final extent = staffMode ? _staffExtent(glyphs, compact: reflow) : null;
        final ly =
            extent?.top ?? 25 + glyphs.fold(0.0, (h, g) => math.max(h, g.roof));
        final lh =
            ly +
            (extent?.bottom ??
                25 +
                    glyphs.fold(
                      0.0,
                      (h, g) => math.max(
                        h,
                        4.0 * g.beams + 6 * math.max(0, -g.octave),
                      ),
                    ));
        lower = _fitLine(
          JianpuLine(
            [
              for (final p in placed)
                PlacedGlyph(
                  p.glyph.companion!,
                  p.x,
                  Rect.fromLTWH(p.bounds.left, 0, p.bounds.width, lh),
                ),
            ],
            ly,
            lh,
          ),
        );
      }
      lines.add(_fitLine(JianpuLine(placed, y, height, spans, lower)));
      row = [];
      used = 0;
    }

    // Keep a whole measure together when it fits. Honour an author's explicit
    // newline, and split an oversized measure only between individual symbols.
    for (var i = 0; i < marks.length;) {
      final first = marks[i];
      if (hiddenRests.contains(first.event)) {
        i++;
        continue;
      }
      if (i > 0 && hasLower(first.event) != hasLower(marks[i - 1].event)) {
        finish();
      }
      if (first.lineBreak && !reflow) finish();
      final sig = score.notes[first.event].staff ?? fallback;
      if (sig != signature) {
        finish();
        signature = sig;
        room = math.max(1.0, width - inset * 2 - headerWidth());
        barAccidentals.clear();
        lowerAccidentals.clear();
      }
      if (i == 0 || marks[i - 1].measure != first.measure) {
        beat = 0;
        barAccidentals.clear();
        lowerAccidentals.clear();
      }
      final group = <JianpuGlyph>[];
      do {
        final mark = marks[i];
        final bar = i + 1 == marks.length
            ? endsInBar
            : marks[i + 1].measure != mark.measure;
        group.add(
          JianpuGlyph.from(
            score,
            mark,
            source,
            beat,
            bar,
            availableWidth: room,
            staff: staffMode ? signature : null,
            barAccidentals: barAccidentals,
            tupletStart: tuplets[i],
            restCount: multiRests[mark.event] ?? 0,
            companion: hasLower(mark.event)
                ? JianpuGlyph.from(
                    lowerVoice!,
                    lowerVoice.marks[i],
                    source,
                    beat,
                    bar,
                    availableWidth: room,
                    staff: staffMode
                        ? lowerVoice.notes[mark.event].staff
                        : null,
                    barAccidentals: lowerAccidentals,
                    tupletStart: lowerTuplets[i],
                  )
                : null,
          ),
        );
        beat += mark.beats;
        i++;
      } while (i < marks.length &&
          marks[i].measure == first.measure &&
          hasLower(marks[i].event) == hasLower(first.event) &&
          (reflow || !marks[i].lineBreak) &&
          (score.notes[marks[i].event].staff ?? fallback) == signature);
      final total = group.fold(0.0, (v, g) => v + g.width * spacing(g));
      if (row.isNotEmpty && used + total > room) finish(justify: true);
      for (var first = 0; first < group.length;) {
        var end = first + 1,
            beatWidth = group[first].width * spacing(group[first]);
        final beatNumber = group[first].beamGroup;
        while (end < group.length &&
            (group[first].tupletStart == null
                ? group[end].tupletStart == null &&
                      group[end].beamGroup == beatNumber
                : group[end].tupletStart == group[first].tupletStart)) {
          final next = group[end++];
          beatWidth += next.width * spacing(next);
        }
        if (row.isNotEmpty && used + beatWidth > room) finish(justify: true);
        for (var j = first; j < end; j++) {
          final glyph = group[j];
          final advance = glyph.width * spacing(glyph);
          if (row.isNotEmpty && used + advance > room) {
            finish(justify: true);
          }
          row.add(glyph);
          used += advance;
        }
        first = end;
      }
    }
    finish();
    if (staffMode && score.arcs.isNotEmpty && lines.length > 1) {
      // A system break divides a printed stroke, never its musical direction.
      final votes = <ScoreArc, int>{}, sides = <ScoreArc, bool>{};
      for (final line in lines) {
        for (final c in line.engraving.curves.where(
          (c) => c.openStart || c.openEnd,
        )) {
          sides.putIfAbsent(c.arc, () => c.lift < 0);
          for (final s in line.engraving.stems.values) {
            final n = s.note.glyph.mark.event;
            if (n >= c.arc.first && n <= c.arc.last) {
              votes.update(
                c.arc,
                (v) => v + (s.up ? -1 : 1),
                ifAbsent: () => s.up ? -1 : 1,
              );
            }
          }
        }
      }
      for (final entry in votes.entries.where((e) => e.value != 0)) {
        sides[entry.key] = entry.value > 0;
      }
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        if (l.engraving.curves.any(
          (c) => sides.containsKey(c.arc) && sides[c.arc] != (c.lift < 0),
        )) {
          lines[i] = _fitLine(
            JianpuLine(l.notes, l.y, l.height, l.arcs, l.lower, sides),
          );
        }
      }
    }
    return JianpuLayout(lines);
  }
}

class JianpuLinePainter extends CustomPainter {
  JianpuLinePainter(
    this.line,
    this.caret,
    this.range,
    this.onSelect, {
    this.pendingEvents = const {},
    this.showMeter = true,
  });
  final JianpuLine line;
  final TextSelection caret;
  final NoteRange? range;
  final ValueChanged<ScoreMark>? onSelect;
  final Set<int> pendingEvents;
  final bool showMeter;

  static double beamY(double center, int level) => center + 13 + 4 * level;
  static double upperY(double center, int index) => center - 17 - index * 6;
  static double lowerY(double center, int beams, int index) =>
      center + 17 + beams * 4 + index * 6;

  bool _selected(ScoreMark m) =>
      caret.isValid &&
      (caret.isCollapsed
          ? caret.start >= m.start && caret.start < m.end
          : caret.start < m.end && caret.end > m.start);

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = ink
      ..strokeCap = StrokeCap.round;
    final y = line.y;
    void stroke(double x1, double y1, double x2, double y2, double weight) {
      pen.strokeWidth = weight;
      canvas.drawLine(Offset(x1, y1), Offset(x2, y2), pen);
    }

    void dot(double x, double y) => canvas.drawCircle(Offset(x, y), 2.05, pen);
    void letter(String s, double x, double middle, double size) {
      final text = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontFamily: 'Edwin',
            fontFamilyFallback: const ['ScoreSong', 'Bravura'],
            fontSize: size,
            height: 1,
            fontWeight: FontWeight.w400,
            color: pen.color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      // Edwin's lining figures have an ink height of 0.704 em above the baseline.
      final digits = s.length == 1 && '0123456789'.contains(s);
      final top = digits
          ? middle +
                size * .352 -
                text.computeDistanceToActualBaseline(TextBaseline.alphabetic)
          : middle - text.height / 2;
      text.paint(canvas, Offset(x - text.width / 2, top));
      text.dispose();
    }

    for (final p in line.notes) {
      final m = p.glyph.mark;
      final chosen = _selected(m),
          phrase =
              range != null && m.event >= range!.start && m.event < range!.end;
      final pending = pendingEvents.contains(m.event);
      if (chosen || phrase || pending) {
        final box = p.bounds.deflate(1.5);
        canvas.drawRRect(
          RRect.fromRectAndRadius(box, const Radius.circular(6)),
          Paint()
            ..color = chosen
                ? const Color(0xFFCEE4DA)
                : pending
                ? const Color(0xFFF9E7CF)
                : pale,
        );
        if (chosen && pending) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(box, const Radius.circular(6)),
            Paint()
              ..color = sea
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5,
          );
        }
      }
    }
    if (line.notes.first.glyph.staff != null) {
      _paintStaff(canvas, size, line, _selected, showMeter);
      return;
    }
    line.engraving.paint(canvas);
    for (var i = 0; i < line.notes.length; i++) {
      final p = line.notes[i], g = p.glyph, x = p.x;
      pen.color = _selected(g.mark) ? sea : ink;
      if (g.ornament case final ornament?) {
        void graceGroup(List<GracePitch> notes, double left) {
          if (notes.isEmpty) return;
          canvas.save();
          canvas.translate(left, y - 12);
          canvas.scale(g.graceStep / 18, 1);
          for (var j = 0; j < notes.length; j++) {
            final n = notes[j], dx = 10.0 + 18 * j;
            final printed = _printedPitch(
              g.keySignature,
              g.keySignature.writtenFromSource(n.midi, g.tonic, n.spelling),
              g.tonic,
            );
            final oct = printed.octave;
            if (printed.sign.isNotEmpty) letter(printed.sign, dx - 7, -3, 9);
            letter(printed.digit, dx, 0, 13);
            for (var k = 0; k < oct.abs(); k++) {
              canvas.drawCircle(
                Offset(dx, oct > 0 ? -9.0 - 3 * k : 9.0 + 3 * k),
                1,
                pen,
              );
            }
            final underline = 7.0;
            stroke(dx - 3, underline, dx + 3, underline, 1);
            stroke(dx - 3, underline - 2, dx + 3, underline - 2, 1);
          }
          canvas.restore();
        }

        graceGroup(ornament.before, p.bounds.left + 2);
        graceGroup(
          ornament.after,
          p.bounds.right -
              (g.barAfter ? 15 : 0) -
              ornament.after.length * g.graceStep,
        );
        final cy = y - 22 - math.max(0, g.octave) * 6;
        if (ornament.kind case final kind?) {
          _musicSymbol(
            canvas,
            _ornamentSymbol(kind),
            x,
            cy,
            pen.color,
            size: 23,
            center: true,
          );
        }
      }
      if (g.restCount > 1) {
        _paintCountedRest(canvas, p, y, pen.color, staff: false);
        if (g.barAfter) {
          stroke(p.bounds.right - 5, y - 13, p.bounds.right - 5, y + 13, 1.1);
        }
        continue;
      }
      if (g.digit == '–') {
        stroke(x - 6, y, x + 6, y, 1.8);
      } else {
        letter(g.digit, x, y, 26);
      }
      var above = y - 6.0 * math.max(0, g.octave);
      for (final voice in g.upperVoices) {
        above -= 25 + 6.0 * math.max(0, -voice.octave);
        letter(voice.digit, x, above, 24);
        if (voice.sign.isNotEmpty) letter(voice.sign, x - 12, above - 3, 14);
        for (var k = 0; k < voice.octave.abs(); k++) {
          dot(x, above + (voice.octave > 0 ? -1 : 1) * (15 + k * 6));
        }
        above -= 6.0 * math.max(0, voice.octave);
      }
      if (g.sign.isNotEmpty) {
        final sign = g.sign.startsWith('♭')
            ? -g.sign.length
            : g.sign.startsWith('♯')
            ? g.sign.length
            : 0;
        _musicSymbol(
          canvas,
          _accidentalSymbol(sign.clamp(-2, 2)),
          x - 12,
          y - 4,
          pen.color,
          size: 23,
          center: true,
        );
        if (sign.abs() > 2) {
          _musicSymbol(
            canvas,
            _accidentalSymbol(sign.sign),
            x - 19,
            y - 4,
            pen.color,
            size: 21,
            center: true,
          );
        }
      }
      for (var k = 0; k < g.octave; k++) {
        dot(x, upperY(y, k));
      }
      for (var k = 0; k < -g.octave; k++) {
        dot(x, lowerY(y, g.beams, k));
      }
      for (var k = 0; k < g.dots; k++) {
        dot(x + 11 + k * 6, y);
      }
      for (var k = 0; k < g.holds; k++) {
        final dx = x + 24.0 * (k + 1);
        if (g.digit == '0') {
          letter('0', dx, y, 26);
        } else {
          stroke(dx - 6, y, dx + 6, y, 1.8);
        }
      }
      if (g.durationLabel.isNotEmpty) {
        letter(
          '${g.durationLabel}拍',
          x + 14 + g.durationLabel.length * 3.5,
          y,
          10,
        );
      }
      for (var level = 0; level < g.beams; level++) {
        final next = i + 1 < line.notes.length ? line.notes[i + 1] : null;
        // Beam within the written pulse, including dotted compound-meter beats.
        final join =
            next != null &&
            next.glyph.beams > level &&
            !g.barAfter &&
            g.beamGroup == next.glyph.beamGroup;
        stroke(
          x - 7,
          beamY(y, level),
          join ? next.x - 7 : x + 7 + g.dots * 6,
          beamY(y, level),
          1.7,
        );
      }
      if (g.barAfter) {
        pen.color = ink;
        stroke(p.bounds.right - 5, y - 13, p.bounds.right - 5, y + 13, 1.25);
      }
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder =>
      (size) => [
        for (final p in line.notes)
          CustomPainterSemantics(
            rect: p.bounds,
            properties: SemanticsProperties(
              label:
                  '第 ${p.glyph.mark.measure} 小节，${p.glyph.mark.isHold ? '延音' : p.glyph.mark.spelling}，${p.glyph.mark.beats} 拍${p.glyph.ornamentsLabel.isEmpty ? '' : '，${p.glyph.ornamentsLabel}'}',
              selected: _selected(p.glyph.mark),
              button: true,
              textDirection: TextDirection.ltr,
              onTap: onSelect == null ? null : () => onSelect!(p.glyph.mark),
            ),
          ),
      ];
  @override
  bool shouldRepaint(JianpuLinePainter oldDelegate) =>
      oldDelegate.line != line ||
      oldDelegate.showMeter != showMeter ||
      oldDelegate.caret != caret ||
      oldDelegate.range != range ||
      oldDelegate.pendingEvents != pendingEvents;
  @override
  bool shouldRebuildSemantics(JianpuLinePainter oldDelegate) =>
      shouldRepaint(oldDelegate) || oldDelegate.onSelect != onSelect;
}

/// Handwritten-style numbered score. Both the text caret and playback strip
/// address the score already parsed by the synthesizer.
/// The same printed symbols appear in the score, endpoints and range timeline.
class JianpuNoteSymbol extends StatelessWidget {
  const JianpuNoteSymbol(this.note, {super.key, this.height = 40, this.mode});
  final ScoreNote note;
  final double height;
  final ScoreDisplay? mode;

  static JianpuLine lineFor(ScoreNote note, {bool staffMode = false}) {
    final spelling = note.label;
    final source = note.head?.natural == true ? '♮$spelling' : spelling;
    final mark = ScoreMark(
      0,
      note.measure,
      note.midi,
      note.head?.beats ?? note.beats,
      spelling,
      0,
      source.length,
      false,
    );
    final glyph = JianpuGlyph.from(
      Score([note], tonic: note.head?.tonic ?? 62),
      mark,
      source,
      0,
      false,
      availableWidth: 94,
      staff: staffMode
          ? note.staff ?? StaffSignature.forTonic(note.head?.tonic ?? 62)
          : null,
    );
    if (staffMode) {
      final ext = _staffExtent([glyph]);
      final h = ext.top + ext.bottom,
          header = 30 + 7.0 * glyph.staff!.fifths.abs(),
          w = header + glyph.width + 5;
      return _fitLine(
        JianpuLine(
          [
            PlacedGlyph(
              glyph,
              header + glyph.leading,
              Rect.fromLTWH(0, 0, w, h),
            ),
          ],
          ext.top,
          h,
        ),
      );
    }
    final top = 20.0 + glyph.roof;
    final h = top + 20 + 4 * glyph.beams + 6 * math.max(0, -glyph.octave);
    return JianpuLine(
      [PlacedGlyph(glyph, glyph.leading, Rect.fromLTWH(0, 0, glyph.width, h))],
      top,
      h,
    );
  }

  static JianpuLinePainter painter(JianpuLine row) => JianpuLinePainter(
    row,
    const TextSelection.collapsed(offset: -1),
    null,
    null,
  );

  @override
  Widget build(BuildContext context) {
    final staffMode = mode == null
        ? NotationScope.isStaff(context)
        : mode == ScoreDisplay.staff;
    final row = lineFor(note, staffMode: staffMode);
    final width = row.notes.single.bounds.width;
    final glyph = row.notes.single.glyph;
    String degree(String digit, String sign, int octave) {
      final register = switch (octave) {
        0 => '',
        1 => '高音',
        -1 => '低音',
        > 1 => '高 $octave 个八度',
        _ => '低 ${-octave} 个八度',
      };
      return '$register$sign$digit';
    }

    final reading = note.midi == null
        ? (glyph.digit == '?' ? '待辨音' : '休止符')
        : staffMode
        ? glyph.keySignature.spell(note).join('、')
        : [
            degree(glyph.digit, glyph.sign, glyph.octave),
            for (final v in glyph.upperVoices)
              degree(v.digit, v.sign, v.octave),
          ].join('、');
    return Semantics(
      label:
          '${staffMode ? '五线谱' : '简谱'}，$reading，${note.beats} 拍 ${glyph.ornamentsLabel}'
              .trimRight(),
      child: ExcludeSemantics(
        child: SizedBox(
          height: row.notes.first.glyph.staff == null ? height : height * 1.25,
          width:
              width *
              height /
              row.height *
              (row.notes.first.glyph.staff == null ? 1 : 1.25),
          child: FittedBox(
            child: CustomPaint(
              size: Size(width, row.height),
              painter: painter(row),
            ),
          ),
        ),
      ),
    );
  }
}

class JianpuEditor extends StatefulWidget {
  const JianpuEditor({
    super.key,
    required this.score,
    required this.controller,
    required this.range,
    required this.onRange,
    required this.onEdit,
    required this.enabled,
    this.onNoteSelected,
    this.pendingEvents = const {},
  });
  final Score score;
  final TextEditingController controller;
  final NoteRange? range;
  final ValueChanged<NoteRange> onRange;
  final VoidCallback onEdit;
  final bool enabled;
  final ValueChanged<ScoreMark>? onNoteSelected;
  final Set<int> pendingEvents;
  @override
  State<JianpuEditor> createState() => _JianpuEditorState();
}

class _JianpuEditorState extends State<JianpuEditor> {
  final scroll = ScrollController();
  int? anchor;
  double zoom = 1, initialZoom = 1, initialDistance = 0;
  final touches = <int, Offset>{};
  bool multiTouch = false;
  ({int start, double fraction, double y})? zoomFocus;
  int zoomRevision = 0, positionedRevision = 0;
  late VoidCallback resetZoom;
  TextSelection? lastCaret;
  Score? lastScore;
  double? lastWidth;

  TextSelection noteAtCaret(TextSelection value) {
    if (!value.isValid || !value.isCollapsed) return value;
    for (final mark in widget.score.marks.reversed) {
      if (mark.start <= value.start) {
        return TextSelection(baseOffset: mark.start, extentOffset: mark.end);
      }
    }
    return value;
  }

  void reveal(
    TextSelection caret,
    List<JianpuLine> rows,
    List<double> tops,
    double height,
    double width,
  ) {
    if (lastCaret == caret && lastScore == widget.score && lastWidth == width) {
      return;
    }
    lastCaret = caret;
    lastScore = widget.score;
    lastWidth = width;
    if (!caret.isValid || tops.last <= height) return;
    final end = caret.extentOffset;
    final row = rows.indexWhere(
      (r) =>
          r.notes.first.glyph.mark.start <= end &&
          r.notes.last.glyph.mark.end >= end,
    );
    if (row < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients || lastCaret != caret) return;
      final offset = scroll.offset;
      final target = tops[row] < offset
          ? tops[row]
          : tops[row + 1] > offset + height
          ? tops[row + 1] - height
          : offset;
      if ((target - offset).abs() > .1) {
        scroll.jumpTo(target.clamp(0.0, scroll.position.maxScrollExtent));
      }
    });
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void select(ScoreMark m) {
    widget.controller.selection = TextSelection(
      baseOffset: m.start,
      extentOffset: m.end,
    );
    widget.onNoteSelected?.call(m);
  }

  @override
  Widget build(BuildContext context) {
    final score = widget.score;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFFFDF6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: line),
      ),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 9),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: 6),
              Text(
                '1 = ${noteName(score.tonic).replaceFirst(RegExp(r'4$'), '')}',
                style: mono(15, color: sea),
              ),
              const Spacer(),
              TextButton(
                onPressed: zoom == 1 ? null : () => resetZoom(),
                style: TextButton.styleFrom(
                  minimumSize: const Size(42, 32),
                  padding: EdgeInsets.zero,
                ),
                child: Text(
                  '${(zoom * 100).round()}%',
                  key: const ValueKey('score-zoom'),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '${score.marks.last.measure} 小节',
                style: const TextStyle(fontSize: 12, color: muted),
              ),
              IconButton(
                tooltip: '编辑选中的音符',
                visualDensity: VisualDensity.compact,
                onPressed: widget.enabled ? widget.onEdit : null,
                icon: const Icon(Icons.edit_outlined, size: 16),
              ),
            ],
          ),
          const Divider(height: 1),
          LayoutBuilder(
            builder: (surfaceContext, box) {
              final logicalWidth = box.maxWidth / zoom;
              final arrangement = JianpuLayout.arrange(
                score,
                widget.controller.text,
                logicalWidth,
                staffMode: NotationScope.isStaff(surfaceContext),
              );
              final rows = arrangement.lines;
              final height = rows.fold(0.0, (h, l) => h + l.height * zoom);
              final contentHeight = math.min(268.0, height);
              final tops = [0.0];
              for (final row in rows) {
                tops.add(tops.last + row.height * zoom);
              }
              PlacedGlyph? hit(Offset pos) {
                final y = pos.dy + (scroll.hasClients ? scroll.offset : 0);
                if (y < 0 || y >= height) return null;
                final index = tops.indexWhere((h) => h > y) - 1;
                final notes = rows[index].notes;
                pos = Offset(pos.dx / zoom, pos.dy);
                if (pos.dx < notes.first.bounds.left ||
                    pos.dx > notes.last.bounds.right) {
                  return null;
                }
                for (final p in notes) {
                  if (pos.dx >= p.bounds.left && pos.dx <= p.bounds.right) {
                    return p;
                  }
                }
                return notes.reduce(
                  (a, b) => (a.x - pos.dx).abs() < (b.x - pos.dx).abs() ? a : b,
                );
              }

              void remember(Offset focal) {
                if (rows.isEmpty) return;
                final y = (focal.dy + (scroll.hasClients ? scroll.offset : 0))
                    .clamp(0.0, height - .001);
                final index = tops.indexWhere((h) => h > y) - 1;
                final notes = rows[index].notes;
                final x = focal.dx / zoom;
                final nearest = notes.reduce(
                  (a, b) => (a.x - x).abs() < (b.x - x).abs() ? a : b,
                );
                zoomFocus = (
                  start: nearest.glyph.mark.start,
                  fraction: (y - tops[index]) / (tops[index + 1] - tops[index]),
                  y: focal.dy,
                );
              }

              void resize(double requested, Offset focal) {
                final scale = requested.clamp(.6, 2.5);
                if ((scale - zoom).abs() < .001) return;
                if (zoomFocus == null) remember(focal);
                if (zoomFocus case final f?) {
                  zoomFocus = (
                    start: f.start,
                    fraction: f.fraction,
                    y: focal.dy,
                  );
                }
                anchor = null;
                setState(() {
                  zoom = scale;
                  zoomRevision++;
                });
              }

              resetZoom = () {
                final center = Offset(box.maxWidth / 2, contentHeight / 2);
                remember(center);
                resize(1, center);
              };

              void wheel(PointerSignalEvent event) {
                if (event is! PointerScrollEvent ||
                    !HardwareKeyboard.instance.isControlPressed) {
                  return;
                }
                GestureBinding.instance.pointerSignalResolver.register(event, (
                  _,
                ) {
                  final viewport =
                      surfaceContext.findRenderObject() as RenderBox;
                  final focal = viewport.globalToLocal(event.position);
                  remember(focal);
                  resize(zoom * math.exp(-event.scrollDelta.dy / 450), focal);
                });
              }

              final focus = zoomFocus;
              if (focus != null && positionedRevision != zoomRevision) {
                final rev = positionedRevision = zoomRevision;
                final row = rows.indexWhere(
                  (r) =>
                      r.notes.first.glyph.mark.start <= focus.start &&
                      r.notes.last.glyph.mark.start >= focus.start,
                );
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted ||
                      !scroll.hasClients ||
                      rev != zoomRevision ||
                      row < 0) {
                    return;
                  }
                  final target =
                      tops[row] +
                      (tops[row + 1] - tops[row]) * focus.fraction -
                      focus.y;
                  scroll.jumpTo(
                    target.clamp(0.0, scroll.position.maxScrollExtent),
                  );
                });
              }

              void finishTouch(PointerEvent e) {
                touches.remove(e.pointer);
                if (touches.length < 2) initialDistance = 0;
              }

              return ValueListenableBuilder<TextEditingValue>(
                valueListenable: widget.controller,
                builder: (_, value, _) {
                  final caret = noteAtCaret(value.selection);
                  reveal(caret, rows, tops, contentHeight, box.maxWidth);
                  return Listener(
                    key: const ValueKey('jianpu-surface'),
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) {
                      if (touches.isEmpty) {
                        multiTouch = false;
                        zoomFocus = null;
                      }
                      if (e.kind != PointerDeviceKind.touch) return;
                      touches[e.pointer] = e.localPosition;
                      if (touches.length == 2) {
                        final pair = touches.values.toList();
                        multiTouch = true;
                        anchor = null;
                        initialDistance = (pair[0] - pair[1]).distance;
                        initialZoom = zoom;
                        remember((pair[0] + pair[1]) / 2);
                      }
                    },
                    onPointerMove: (e) {
                      if (!touches.containsKey(e.pointer)) return;
                      touches[e.pointer] = e.localPosition;
                      if (touches.length != 2 || initialDistance <= 0) return;
                      final pair = touches.values.toList();
                      resize(
                        initialZoom *
                            (pair[0] - pair[1]).distance /
                            initialDistance,
                        (pair[0] + pair[1]) / 2,
                      );
                    },
                    onPointerUp: finishTouch,
                    onPointerCancel: finishTouch,
                    onPointerPanZoomStart: (e) {
                      initialZoom = zoom;
                      anchor = null;
                      multiTouch = true;
                      remember(e.localPosition);
                    },
                    onPointerPanZoomUpdate: (e) =>
                        resize(initialZoom * e.scale, e.localPosition),
                    onPointerSignal: wheel,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      dragStartBehavior: DragStartBehavior.down,
                      onTapUp: widget.enabled
                          ? (d) {
                              if (multiTouch) return;
                              final p = hit(d.localPosition);
                              if (p != null) select(p.glyph.mark);
                            }
                          : null,
                      onHorizontalDragStart: widget.enabled
                          ? (d) {
                              anchor = multiTouch
                                  ? null
                                  : hit(d.localPosition)?.glyph.mark.event;
                            }
                          : null,
                      onHorizontalDragUpdate: widget.enabled
                          ? (d) {
                              if (multiTouch) return;
                              final until = hit(
                                    d.localPosition,
                                  )?.glyph.mark.event,
                                  start = anchor;
                              if (until != null && start != null) {
                                widget.onRange((
                                  start: math.min(start, until),
                                  end: math.max(start, until) + 1,
                                ));
                              }
                            }
                          : null,
                      onHorizontalDragEnd: (_) {
                        anchor = null;
                      },
                      child: SizedBox(
                        height: contentHeight,
                        child: Scrollbar(
                          controller: scroll,
                          thumbVisibility: height > contentHeight,
                          child: ListView.builder(
                            controller: scroll,
                            primary: false,
                            padding: EdgeInsets.zero,
                            physics: height <= contentHeight
                                ? const NeverScrollableScrollPhysics()
                                : const ClampingScrollPhysics(),
                            itemCount: rows.length,
                            itemExtentBuilder: (index, _) =>
                                rows[index].height * zoom,
                            itemBuilder: (_, i) => Listener(
                              onPointerSignal: wheel,
                              child: FittedBox(
                                fit: BoxFit.fill,
                                child: CustomPaint(
                                  key: ValueKey('jianpu-line-$i'),
                                  size: Size(logicalWidth, rows[i].height),
                                  painter: JianpuLinePainter(
                                    rows[i],
                                    caret,
                                    widget.range,
                                    widget.enabled ? select : null,
                                    pendingEvents: widget.pendingEvents,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
          const Padding(
            padding: EdgeInsets.only(left: 6, top: 4),
            child: Text(
              '双指捏合缩放，点按音符定位原文，横向拖动选段。',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
