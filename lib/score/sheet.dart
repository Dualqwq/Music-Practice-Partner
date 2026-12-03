import 'dart:math' as math;
import 'dart:ui';
import '../audio/device.dart';
import 'reader.dart';
import '../audio/music.dart';
part 'editing.dart';

class SourceNote {
  SourceNote(this.start, this.end, this.box, this.reason, [this.alternative]);
  int start, end;
  Rect box;
  String? reason;
  String? alternative;
  bool edited = false, confirmed = false;
}

// A shared endpoint follows its printed note as a page is edited or moved.
class SheetPoint {
  SheetPoint(this.page, this.event);
  final ScoreSheet page;
  int? event;
}

class SheetArc {
  const SheetArc(this.start, this.end, this.kind);
  final SheetPoint start, end;
  final ArcKind kind;
}

class SheetRest {
  const SheetRest(this.start, this.end);
  final SheetPoint start, end;
}

class ScoreSheet {
  ScoreSheet(ImportedFile file, ScoreDraft draft, {ScoreDraft? localDraft})
    : this._(file, file.name, draft, localDraft: localDraft);

  ScoreSheet.fromText(String name, String text, {String? detectedTonic})
    : this._(
        null,
        name,
        ScoreDraft(text, '', const [], 1, const {}, detectedTonic),
      );

  ScoreSheet._(this.file, this.name, this.draft, {ScoreDraft? localDraft})
    : localDraft = localDraft ?? draft,
      text = draft.text {
    final tokens = scoreTokens(text);
    for (var i = 0; i < tokens.length && i < draft.noteBounds.length; i++) {
      notes.add(
        SourceNote(
          tokens[i].start,
          tokens[i].end,
          draft.noteBounds[i],
          draft.review[i] ??
              (tokens[i].group(0)!.contains('?') ? '这处音符仍待辨认' : null),
          draft.alternatives[i],
        ),
      );
    }
    for (final a in draft.arcs) {
      link(a.first, this, a.last, a.kind);
    }
    for (final r in draft.rests) {
      rest(r.first, r.first + r.count - 1);
    }
  }
  final ImportedFile? file;
  final String name;
  final ScoreDraft draft, localDraft;
  String text;
  int? manualTonic;
  bool? dotStyle;
  bool joinsPreviousBar = false;
  StaffSignature? get staff => staffOverride ?? draft.staff;
  StaffSignature? staffOverride;
  final signatures = <SheetPoint, StaffSignature>{};
  final accidentals = <SheetPoint, int>{};
  Map<int, T> indexed<T>(Map<SheetPoint, T> marks) => {
    for (final m in marks.entries)
      if (m.key.event != null) m.key.event!: m.value,
  };
  static final _keyHeader = RegExp(
    r'^\s*1\s*=\s*([A-Ga-g][#b♯♭]?[1-7]?)(?=\s|\||$)',
  );

  StaffSignature? get writtenSignature {
    if (staff != null) return staff;
    final header = _keyHeader.firstMatch(text);
    if (header != null) return StaffSignature.forKeyName(header[1]);
    final detected = StaffSignature.forKeyName(draft.tonic);
    return manualTonic == null || manualTonic! % 12 == detected?.tonicClass
        ? detected
        : null;
  }

  int effectiveTonic(int inherited) {
    final detected = draft.tonic ?? staff?.tonicName;
    final header = _keyHeader.firstMatch(text);
    if (header != null) return Score.parse('${header[0]} 1').notes.first.midi!;
    return manualTonic ??
        (detected == null
            ? inherited
            : Score.parse('1=$detected 1').notes.first.midi!);
  }

  Score read(int tonic, bool legacy) => Score.parse(
    text,
    tonic: tonic,
    legacyDots: dotStyle ?? legacy,
    allowUnknown: true,
    keepMarks: true,
    staff: writtenSignature,
    staffChanges: indexed(signatures),
    printedAccidentals: indexed(accidentals),
  );
  final notes = <SourceNote>[];
  final arcs = <SheetArc>[], rests = <SheetRest>[];
  final _points = <int, SheetPoint>{};
  SheetPoint point(int index) =>
      _points.putIfAbsent(index, () => SheetPoint(this, index));
  void link(int first, ScoreSheet other, int last, ArcKind kind) =>
      arcs.add(SheetArc(point(first), other.point(last), kind));
  void rest(int first, int last) =>
      rests.add(SheetRest(point(first), point(last)));

  int get pending => {
    for (final n in notes)
      if (n.reason != null) (n.start, n.end),
  }.length;
  void approve(SourceNote selected) {
    for (final n in notes) {
      if (n.start == selected.start && n.end == selected.end) {
        n.reason = null;
        n.alternative = null;
        n.confirmed = true;
      }
    }
  }

  /// A new provider can add evidence, while a user's accepted reading and
  /// source edits still belong to this particular page (including copied pages).
  ScoreSheet withCloud(ScoreDraft result) {
    final next = ScoreSheet._(file, name, result, localDraft: localDraft)
      ..manualTonic = manualTonic
      ..dotStyle = dotStyle
      ..joinsPreviousBar = joinsPreviousBar
      ..staffOverride = staff;
    if (text == draft.text &&
        signatures.isEmpty &&
        accidentals.isEmpty &&
        !structurallyEdited &&
        !notes.any((n) => n.edited || n.confirmed)) {
      return next;
    }
    final incoming = <Rect, List<SourceNote>>{};
    for (final n in next.notes) {
      incoming.putIfAbsent(n.box, () => []).add(n);
    }
    next.text = text;
    next.arcs.clear();
    next.rests.clear();
    next._points.clear();
    next.structurallyEdited = structurallyEdited;
    for (final e in indexed(signatures).entries) {
      next.signatures[next.point(e.key)] = e.value;
    }
    for (final e in indexed(accidentals).entries) {
      next.accidentals[next.point(e.key)] = e.value;
    }
    for (final a in arcs) {
      final first = a.start.event, last = a.end.event;
      if (first != null && last != null) {
        next.link(
          first,
          identical(a.end.page, this) ? next : a.end.page,
          last,
          a.kind,
        );
      }
    }
    for (final r in rests) {
      if (r.start.event != null && r.end.event != null) {
        next.rest(r.start.event!, r.end.event!);
      }
    }
    next.notes.clear();
    for (final n in notes) {
      final group = incoming[n.box];
      final other = group == null || group.isEmpty ? null : group.removeAt(0);
      final keep = n.edited || n.confirmed || other == null;
      final copy =
          SourceNote(
              n.start,
              n.end,
              n.box,
              keep ? n.reason : other.reason,
              keep ? n.alternative : other.alternative,
            )
            ..edited = n.edited
            ..confirmed = n.confirmed;
      if (!keep) {
        final reading = result.text.substring(other.start, other.end);
        if (reading != text.substring(n.start, n.end) &&
            copy.alternative == null) {
          copy.alternative = reading;
          copy.reason ??= '本次复核给出了另一种读法，请对照原图';
        }
      }
      next.notes.add(copy);
    }
    return next;
  }

  void edit(String next) {
    if (next == text) return;
    var first = 0, oldEnd = text.length, newEnd = next.length;
    while (first < oldEnd &&
        first < newEnd &&
        text.codeUnitAt(first) == next.codeUnitAt(first)) {
      first++;
    }
    while (oldEnd > first &&
        newEnd > first &&
        text.codeUnitAt(oldEnd - 1) == next.codeUnitAt(newEnd - 1)) {
      oldEnd--;
      newEnd--;
    }
    final delta = newEnd - oldEnd;
    final insertedPrefix =
        first == oldEnd &&
        RegExp(r'^[#b♯♭♮]+$').hasMatch(next.substring(first, newEnd));
    for (final n in notes) {
      if (n.end < first || (n.end == first && first != oldEnd)) continue;
      if (n.start >= oldEnd &&
          !(first == oldEnd && n.end == first) &&
          !(insertedPrefix && n.start == first)) {
        n.start += delta;
        n.end += delta;
        continue;
      }
      n.edited = true;
      n.start = math.min(n.start, first);
      n.end = math.max(newEnd, n.end + delta).clamp(n.start, next.length);
    }
    if (_points.isNotEmpty) {
      final oldTokens = scoreTokens(text), newTokens = scoreTokens(next);
      final moved = <int, SheetPoint>{};
      final ambiguous = <int>{};
      for (final e in _points.entries) {
        final token = oldTokens.elementAtOrNull(e.key);
        if (token != null && token.start < oldEnd && token.end > first) {
          accidentals.remove(e.value);
        }
        int? index;
        if (token != null) {
          final int lo, hi;
          if (token.end <= first) {
            lo = token.start;
            hi = token.end;
          } else if (token.start >= oldEnd) {
            lo = token.start + delta;
            hi = token.end + delta;
          } else {
            lo = math.min(token.start, first);
            hi = math.max(newEnd, token.end + delta);
          }
          if (hi > lo) {
            final matches = newTokens.indexed.where(
              (v) => v.$2.start < hi && v.$2.end > lo,
            );
            if (matches.length == 1) index = matches.first.$1;
          }
        }
        e.value.event = index;
        if (index == null) continue;
        // When two old tokens collapse into one, neither endpoint is certain.
        final prior = moved.remove(index);
        if (prior != null) {
          prior.event = null;
          ambiguous.add(index);
        }
        if (ambiguous.contains(index)) {
          e.value.event = null;
        } else {
          moved[index] = e.value;
        }
      }
      _points
        ..clear()
        ..addAll(moved);
      arcs.removeWhere(
        (a) =>
            a.start.event == null ||
            a.end.event == null ||
            (a.start.page == a.end.page && a.start.event! >= a.end.event!),
      );
      if (rests.isNotEmpty) {
        final Score updated;
        try {
          updated = Score.parse(next, allowUnknown: true);
        } on FormatException {
          // An incomplete edit can become valid with the next keystroke.
          text = next;
          return;
        }
        final restPositions = {
          for (final bar in updated.measures.indexed)
            if (bar.$2.end == bar.$2.first + 1 &&
                updated.notes[bar.$2.first].midi == null)
              bar.$2.first: bar.$1,
        };
        rests.removeWhere((r) {
          final first = r.start.event, last = r.end.event;
          if (first == null || last == null || first >= last) return true;
          final firstBar = restPositions[first];
          if (firstBar == null) return true;
          for (var i = first; i <= last; i++) {
            if (restPositions[i] != firstBar + i - first) return true;
          }
          return false;
        });
      }
    }
    text = next;
  }

  int? eventAt(SourceNote source) {
    final tokens = scoreTokens(text);
    for (var i = 0; i < tokens.length; i++) {
      if (tokens[i].start < source.end && tokens[i].end > source.start) {
        return i;
      }
    }
    return null;
  }

  bool structurallyEdited = false;
}
