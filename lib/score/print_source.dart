import 'dart:math' as math;
import '../audio/music.dart';
import 'book.dart';
import 'sheet.dart';

/// An immutable musical snapshot. Original images and mutable editor anchors
/// are not needed once the export preview opens.
class PrintSource {
  PrintSource._(this.title, this.bpm, this.pages, this.arcs, this.rests);
  final String title;
  final int bpm;
  final List<PrintSheet> pages;
  final List<ScoreArc> arcs;
  final List<RestRun> rests;

  factory PrintSource.capture(ScoreBook book, String title) {
    final pages = <PrintSheet>[], offsets = <ScoreSheet, int>{};
    var event = 0, lastBar = 0, tonic = book.tonic;
    for (final page in book.pages) {
      offsets[page] = event;
      final firstBar = page.joinsPreviousBar && lastBar > 0
          ? lastBar
          : lastBar + 1;
      try {
        tonic = page.effectiveTonic(tonic);
        final score = page.read(tonic, book.legacyDots);
        pages.add(PrintSheet(score, event, firstBar, null));
        event += score.notes.length;
        lastBar = firstBar + score.marks.last.measure - 1;
      } on FormatException catch (e) {
        pages.add(PrintSheet(null, event, firstBar, e.message));
      }
    }
    final arcs = <ScoreArc>[], rests = <RestRun>[];
    for (var i = 0; i < pages.length; i++) {
      for (final run in book.pages[i].rests) {
        final first = run.start.event,
            last = run.end.event,
            endPage = offsets[run.end.page];
        if (first == null || last == null || endPage == null) continue;
        final a = pages[i].eventOffset + first, b = endPage + last;
        if (b > a) rests.add(RestRun(a, b - a + 1));
      }
      for (final arc in book.pages[i].arcs) {
        final start = arc.start.event, end = arc.end.event;
        final offset = offsets[arc.end.page];
        if (start == null || end == null || offset == null) continue;
        final first = pages[i].eventOffset + start, last = offset + end;
        if (first < last) arcs.add(ScoreArc(first, last, arc.kind));
      }
    }
    final name = title.trim();
    return PrintSource._(
      name.isEmpty ? '未命名乐谱' : name,
      book.bpm,
      pages,
      arcs,
      rests,
    );
  }

  /// A gap in the selected source pages starts a new system. Adjacent source
  /// pages reflow together, including a measure split in the original scan.
  Iterable<Score> sections(List<int> selection, ScoreDisplay notation) sync* {
    for (var i = 0; i < selection.length;) {
      final start = selection[i++];
      var end = start;
      while (i < selection.length && selection[i] == end + 1) {
        end = selection[i++];
      }
      final offset = pages[start].eventOffset;
      final marks = <ScoreMark>[], notes = <ScoreNote>[];
      for (var p = start; p <= end; p++) {
        final sheet = pages[p], score = sheet.score;
        if (score == null) {
          throw FormatException('原谱第 ${p + 1} 页 · ${sheet.error}');
        }
        for (final n in score.notes) {
          notes.add(
            ScoreNote(
              n.midi,
              n.beats,
              notation: n.notation,
              head: n.head,
              ornament: n.ornament,
              lowerPitches: n.lowerPitches,
              voices: n.voices,
              printedAccidental: n.printedAccidental,
              staff:
                  n.staff ??
                  StaffSignature.forTonic(n.head?.tonic ?? score.tonic),
              measure: n.measure + sheet.firstBar - 1,
            ),
          );
        }
        for (final m in score.marks) {
          final event = m.event + sheet.eventOffset - offset;
          final bar = m.measure + sheet.firstBar - 1;
          // In staff notation a sustained note within one measure has one
          // head wherever the combined duration has a conventional spelling.
          if (notation == ScoreDisplay.staff && m.isHold && marks.isNotEmpty) {
            final prior = marks.last;
            final beats = prior.beats + m.beats;
            if (prior.event == event &&
                prior.measure == bar &&
                const [
                  1.0,
                  1.5,
                  1.75,
                  2.0,
                  3.0,
                  3.5,
                  4.0,
                  6.0,
                  7.0,
                ].contains(beats)) {
              marks[marks.length - 1] = ScoreMark(
                event,
                bar,
                prior.midi,
                beats,
                prior.spelling,
                prior.start,
                m.end,
                false,
              );
              continue;
            }
          }
          marks.add(
            ScoreMark(
              event,
              bar,
              m.midi,
              m.beats,
              m.spelling,
              m.start,
              m.end,
              false,
            ),
          );
        }
      }
      yield Score(
        notes,
        tonic: pages[start].score!.tonic,
        marks: marks,
        arcs: [
          for (final a in arcs)
            if (a.last >= offset && a.first < offset + notes.length)
              ScoreArc(a.first - offset, a.last - offset, a.kind),
        ],
      );
    }
  }
}

class PrintSheet {
  const PrintSheet(this.score, this.eventOffset, this.firstBar, this.error);
  final Score? score;
  final int eventOffset, firstBar;
  final String? error;
}

/// Keep the two printed staves on a common event grid, even when one rests
/// or sustains a note while the other moves.
Score printVoice(Score source, {required bool upper}) {
  final notes = <ScoreNote>[];
  for (final note in source.notes) {
    final part = note.voices?.writtenPart(upper: upper);
    if (part == null && upper) {
      notes.add(note);
      continue;
    }
    final pitches = part?.notes.map(parseStaffPitch).toList() ?? [];
    final key = note.staff!;
    notes.add(
      ScoreNote(
        pitches.lastOrNull,
        note.beats,
        lowerPitches: pitches.take(math.max(0, pitches.length - 1)).toList(),
        notation: part == null
            ? null
            : pitches.isEmpty
            ? '0'
            : part.notes.length == 1
            ? part.notes.single
            : '[${part.notes.join('+')}]',
        head: note.head,
        ornament: part?.ornament,
        measure: note.measure,
        staff: upper
            ? key
            : StaffSignature(
                clef: StaffClef.bass,
                fifths: key.fifths,
                numerator: key.numerator,
                denominator: key.denominator,
              ),
      ),
    );
  }
  return Score(
    notes,
    tonic: source.tonic,
    arcs: upper ? source.arcs : const [],
    marks: [
      for (final m in source.marks)
        ScoreMark(
          m.event,
          m.measure,
          notes[m.event].midi,
          m.beats,
          source.notes[m.event].voices?.writtenPart(upper: upper).held == true
              ? '-'
              : m.spelling,
          m.start,
          m.end,
          m.lineBreak,
        ),
    ],
  );
}

/// One-based input for the UI, normalized to unique zero-based source pages.
List<int> parsePrintPages(String input, int count) {
  final selected = <int>{};
  for (final part in input.trim().split(RegExp(r'[,，、]'))) {
    final m = RegExp(r'^\s*(\d+)\s*(?:[-–－]\s*(\d+)\s*)?$').firstMatch(part);
    if (m == null) throw const FormatException('请输入原谱页码，例如 1, 3-5');
    final start = int.tryParse(m[1]!), end = int.tryParse(m[2] ?? m[1]!);
    if (start == null ||
        end == null ||
        start < 1 ||
        end < start ||
        end > count) {
      throw FormatException('页码须在 1–$count 以内，区间终点须大于或等于起点');
    }
    for (var i = start - 1; i < end; i++) {
      selected.add(i);
    }
  }
  return selected.toList()..sort();
}
