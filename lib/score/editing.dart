part of 'sheet.dart';

/// Structured edits keep printed-image anchors, signature changes and both ends
/// of cross-page arcs attached to their original events.
class ScoreEdits {
  ScoreEdits(this.page, this.tonic, bool defaultLegacy)
    : legacy = page.dotStyle ?? defaultLegacy;
  final ScoreSheet page;
  final int tonic;
  final bool legacy;
  Score get score => page.read(tonic, legacy);
  StaffSignature signature(ScoreNote note) =>
      note.staff ?? StaffSignature.forTonic(tonic);
  static List<ScoreMark> _heads(Score s) =>
      s.marks.where((m) => !m.isHold).toList();

  void _commit(
    Score before,
    String text,
    List<int?> mapping, {
    Set<int> changed = const {},
  }) {
    final heads = _heads(before);
    final newSignatures = <int, StaffSignature>{};
    for (final e in page.indexed(page.signatures).entries) {
      final next = mapping.elementAtOrNull(e.key);
      if (next != null) newSignatures[next] = e.value;
    }
    final after = Score.parse(
      text,
      tonic: tonic,
      legacyDots: legacy,
      allowUnknown: true,
      keepMarks: true,
      staff: page.writtenSignature,
      staffChanges: newSignatures,
    );
    final targets = _heads(after);
    var i = 0;
    page.notes.removeWhere((anchor) {
      while (i < heads.length && heads[i].end <= anchor.start) {
        i++;
      }
      if (i >= heads.length || heads[i].start >= anchor.end) return true;
      final index = mapping[i];
      if (index == null) return true;
      final m = targets[index];
      anchor.start = m.start;
      anchor.end = m.end;
      if (changed.contains(i)) anchor.edited = true;
      return false;
    });
    final points = page._points.values.toList();
    page._points.clear();
    for (final p in points) {
      final old = p.event;
      p.event = old == null ? null : mapping.elementAtOrNull(old);
      if (p.event != null) page._points[p.event!] = p;
    }
    page.signatures.removeWhere((p, _) => p.event == null);
    page.accidentals.removeWhere((p, _) => p.event == null);
    page.arcs.removeWhere(
      (a) =>
          a.start.event == null ||
          a.end.event == null ||
          (a.end.page == page && a.start.event! >= a.end.event!),
    );
    final wholeRests = {
      for (final b in after.measures.indexed)
        if (b.$2.end == b.$2.first + 1 && after.notes[b.$2.first].midi == null)
          b.$2.first: b.$1,
    };
    page.rests.removeWhere((r) {
      final lo = r.start.event, hi = r.end.event;
      if (lo == null || hi == null || lo >= hi || wholeRests[lo] == null) {
        return true;
      }
      for (var k = lo; k <= hi; k++) {
        if (wholeRests[k] != wholeRests[lo]! + k - lo) return true;
      }
      return false;
    });
    page.text = text;
    page.structurallyEdited = true;
  }

  String _token(
    ScoreNote n,
    String head,
    double beats, {
    StaffSignature? newKey,
  }) {
    final o = n.ornament;
    final oldKey = signature(n);
    String grace(List<GracePitch> group) => group
        .map((p) {
          final w = oldKey.written(p.midi, p.spelling);
          final alt =
              newKey != null && w.accidental == oldKey.alteration(w.degree)
              ? newKey.alteration(w.degree)
              : w.accidental;
          return oldKey.spellDegree(w.degree, alt);
        })
        .join(' ');
    return '${o == null || o.before.isEmpty ? '' : '{${grace(o.before)}}'}$head'
        '${beats == 1 ? '' : ':${staffBeatText(beats)}'}'
        '${o?.kind == null ? '' : '~${o!.kind!.code}'}'
        '${o == null || o.after.isEmpty ? '' : '>{${grace(o.after)}}'}';
  }

  /// Replace one head, including its written extensions when deleting. Return
  /// the new selection so navigation also works for notes without OCR anchors.
  int replace(int event, String raw) {
    final s = score, m = _heads(s)[event], value = raw.trim();
    final count = value.isEmpty
        ? 0
        : Score.parse(
            value,
            tonic: s.notes[event].head!.tonic,
            legacyDots: legacy,
            allowUnknown: true,
          ).notes.length;
    if (count == 0 && s.notes.length == 1) {
      page.edit('');
      page.notes.clear();
      page.arcs.clear();
      page.rests.clear();
      page.signatures.clear();
      page.accidentals.clear();
      page.structurallyEdited = true;
      return 0;
    }
    final last = value.isEmpty ? s.marks.lastWhere((h) => h.event == event) : m;
    // Keep printed barlines over removed holds to preserve surrounding measures.
    var tail = page.text.substring(m.end, last.end);
    if (tail.isNotEmpty) {
      tail = tail.replaceAll(
        RegExp(r"[-－—](?:[/_.·]*)(?::\d+(?:\.\d+)?(?:/\d+)?)?"),
        '',
      );
    }
    final mapping = [
      for (var i = 0; i < s.notes.length; i++)
        i < event
            ? i
            : i == event
            ? (count == 0 ? null : event)
            : i + count - 1,
    ];
    final oldSign = page._points[event];
    final followingSignature =
        count == 0 &&
            event + 1 < s.notes.length &&
            oldSign != null &&
            page.signatures.containsKey(oldSign)
        ? signature(s.notes[event + 1])
        : null;
    _commit(
      s,
      page.text.replaceRange(m.start, last.end, '$value$tail'),
      mapping,
      changed: {event},
    );
    if (oldSign != null) page.accidentals.remove(oldSign);
    if (followingSignature != null) {
      page.signatures[page.point(event)] = followingSignature;
    }
    return event.clamp(0, s.notes.length + count - 2);
  }

  int insert(int event, String raw, {required bool before}) {
    final s = score,
        m = before
            ? _heads(s)[event]
            : s.marks.lastWhere((h) => h.event == event);
    final value = raw.trim();
    final count = Score.parse(
      value,
      tonic: s.notes[event].head!.tonic,
      legacyDots: legacy,
    ).notes.length;
    final at = before ? event : event + 1, pos = before ? m.start : m.end;
    final sig = page._points[event] == null
        ? null
        : page.signatures[page._points[event]];
    _commit(
      s,
      page.text.replaceRange(pos, pos, before ? '$value ' : ' $value'),
      [for (var i = 0; i < s.notes.length; i++) i < at ? i : i + count],
    );
    if (before && sig != null) {
      page.signatures.remove(page.point(event + count));
      page.signatures[page.point(at)] = sig;
    }
    return at;
  }

  /// Offset in diatonic staff positions, independent of enharmonic MIDI spelling.
  void pitch(int event, {int steps = 0, int? sign, bool chooseSign = false}) {
    final s = score;
    final next = previewPitch(
      s,
      event,
      steps: steps,
      sign: sign,
      chooseSign: chooseSign,
    );
    replace(event, _token(s.notes[event], next.label, _heads(s)[event].beats));
    if (next.printedAccidental case final forced?) {
      page.accidentals[page.point(event)] = forced;
    }
  }

  /// Project the edited note without changing the page or its review anchors.
  ScoreNote previewPitch(
    Score s,
    int event, {
    int steps = 0,
    int? sign,
    bool chooseSign = false,
  }) {
    if (sign != null && sign.abs() > 1) {
      throw const FormatException('请选择升、降或还原记号');
    }
    final n = s.notes[event], sig = signature(n);
    final pitches = sig.spell(n);
    final old = sig.written(
      n.midi ?? n.head?.tonic ?? tonic,
      pitches.lastOrNull,
    );
    final degree = old.degree + steps;
    final existing =
        n.printedAccidental ?? (n.head?.natural == true ? 0 : null);
    final inherited = old.accidental == sig.alteration(old.degree);
    var prevailing = sig.alteration(degree);
    for (var i = event - 1; chooseSign && sign == null && i >= 0; i--) {
      final prior = s.notes[i];
      if (prior.measure != n.measure || signature(prior) != sig) break;
      final names = sig.spell(prior);
      final match = [
        for (var k = 0; k < names.length; k++)
          sig.written(prior.pitches[k], names[k]),
      ].where((v) => v.degree == degree).firstOrNull;
      if (match != null) {
        prevailing = match.accidental;
        break;
      }
    }
    final alter = chooseSign
        ? (sign ?? prevailing)
        : (existing ?? (inherited ? sig.alteration(degree) : old.accidental));
    final pitch = sig.spellDegree(degree, alter);
    final midi = parseStaffPitch(pitch);
    if (n.lowerPitches.isNotEmpty && midi <= n.lowerPitches.last) {
      throw const FormatException('主音需高于和弦中的其他音');
    }
    final voices = n.voices?.replaceTop(pitch);
    final head =
        voices?.token ??
        (pitches.length < 2
            ? pitch
            : '[${[...pitches.take(pitches.length - 1), pitch].join('+')}]');
    final forced = chooseSign ? sign : existing;
    return ScoreNote(
      voices?.pitches.lastOrNull ?? midi,
      n.beats,
      notation: head,
      measure: n.measure,
      lowerPitches: voices == null
          ? n.lowerPitches
          : voices.pitches.take(voices.pitches.length - 1).toList(),
      voices: voices,
      ornament: n.ornament,
      staff: sig,
      head: (
        tonic: n.head?.tonic ?? tonic,
        beats: n.head?.beats ?? n.beats,
        natural: forced == 0,
      ),
      printedAccidental: forced,
    );
  }

  void changeSignatures(
    NoteRange range, {
    int? fifths,
    int? numerator,
    int? denominator,
    double beatOffset = 0,
  }) {
    final s = score, heads = _heads(s);
    final first = range.start, end = range.end;
    if (first < 0 || end > heads.length || first >= end) {
      throw const FormatException('请选择有效音符范围');
    }
    final meters = numerator != null && denominator != null;
    if ((numerator == null) != (denominator == null) ||
        (fifths != null && fifths.abs() > 7) ||
        (meters &&
            (numerator < 1 ||
                numerator > 32 ||
                !const [1, 2, 4, 8, 16, 32].contains(denominator) ||
                !beatOffset.isFinite ||
                beatOffset < 0 ||
                beatOffset >= numerator * 4 / denominator))) {
      throw const FormatException('拍号、调号或跨页起拍位置无效');
    }
    final staff = [for (final n in s.notes) signature(n)];
    final selected = [
      for (var i = first; i < end; i++)
        staff[i].change(
          fifths: fifths,
          numerator: numerator,
          denominator: denominator,
        ),
    ];
    final source = page.text;
    final out = StringBuffer();
    final priorMark = heads[first];
    out.write(source.substring(0, priorMark.start));
    if (meters && first > 0 && !RegExp(r'[|｜]\s*$').hasMatch(out.toString())) {
      out.write('| ');
    }
    var beat = beatOffset;
    final tails = {for (final m in s.marks) m.event: m.end};
    final capacity = meters ? numerator * 4.0 / denominator : 0.0;
    var lastEnd = priorMark.start;
    for (var i = first; i < end; i++) {
      final n = s.notes[i], sig = selected[i - first];
      final head = heads[i];
      if (i > first) {
        final gap = source.substring(lastEnd, head.start);
        if (!meters) {
          out.write(gap);
        } else if (gap.contains('\n')) {
          out.write('\n');
        } else {
          out.write(' ');
        }
      }
      final names = staff[i].spell(n);
      if (fifths != null) {
        for (var k = 0; k < names.length; k++) {
          final written = staff[i].written(n.pitches[k], names[k]);
          final explicit = k == names.length - 1 ? n.printedAccidental : null;
          final alt =
              explicit ??
              (written.accidental == staff[i].alteration(written.degree)
                  ? sig.alteration(written.degree)
                  : written.accidental);
          names[k] = sig.spellDegree(written.degree, alt);
          parseStaffPitch(names[k]);
        }
      }
      final byPitch = Map.fromIterables(n.pitches, names);
      final name =
          n.voices?.mapPitches((p) => byPitch[parseStaffPitch(p)]!).token ??
          (names.isEmpty
              ? (head.spelling.startsWith('?') ? '?' : '0')
              : names.length == 1
              ? names.single
              : '[${names.join('+')}]');
      if (meters) {
        var remaining = n.beats, firstPart = true;
        while (remaining > 1e-8) {
          if (beat >= capacity - 1e-8) {
            out.write('| ');
            beat = 0;
          }
          final part = math.min(remaining, capacity - beat);
          out.write(
            firstPart
                ? _token(n, name, part, newKey: sig)
                : '-:${staffBeatText(part)}',
          );
          firstPart = false;
          remaining -= part;
          beat += part;
          if (remaining > 1e-8) out.write(' ');
        }
      } else {
        out.write(_token(n, name, head.beats, newKey: sig));
        out.write(source.substring(head.end, tails[i]!));
      }
      lastEnd = tails[i]!;
    }
    final tail = source.substring(lastEnd);
    if (meters && !RegExp(r'^\s*[|｜]').hasMatch(tail)) out.write(' | ');
    out.write(tail);
    _commit(
      s,
      out.toString(),
      [for (var i = 0; i < s.notes.length; i++) i],
      changed: {for (var i = first; i < end; i++) i},
    );
    final initial = page.writtenSignature ?? StaffSignature.forTonic(tonic);
    if (meters && first == 0) page.joinsPreviousBar = beatOffset > 1e-8;
    var previous = initial;
    page.signatures.clear();
    for (var i = 0; i < staff.length; i++) {
      final next = i < first || i >= end ? staff[i] : selected[i - first];
      if (next != previous) page.signatures[page.point(i)] = next;
      previous = next;
    }
  }
}
