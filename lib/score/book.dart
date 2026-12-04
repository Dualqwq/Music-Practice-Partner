import 'dart:convert';
import 'dart:ui';

import '../audio/music.dart';
import 'sheet.dart';
import 'reader.dart';

/// The magic line also distinguishes a renamed book from ordinary UTF-8 notation.
class ScoreBook {
  const ScoreBook(
    this.pages, {
    required this.tonic,
    required this.bpm,
    required this.legacyDots,
    this.range,
    this.measureRange,
    this.display,
  });
  static const signature = 'XIANZHUN-SCORE/';
  static const header = '${signature}3';
  final List<ScoreSheet> pages;
  final int tonic, bpm;
  final bool legacyDots;
  final ScoreDisplay? display;
  final NoteRange? range;
  // Zero-based, end-exclusive. A present interval enables whole-measure selection.
  final NoteRange? measureRange;

  String encode({Map<ScoreSheet, Map<String, dynamic>>? photos}) {
    final index = _BookPositions(pages);
    var currentTonic = tonic;
    final keys = {
      for (final p in pages) p: currentTonic = p.effectiveTonic(currentTonic),
    };
    final window = measureRange;
    final lastBar = window?.end.clamp(0, index.measureCount) ?? 0;
    final links = <Map<String, Object>>[], rests = <Map<String, int>>[];
    for (final page in pages) {
      for (final a in page.arcs) {
        final start = index.position(a.start), end = index.position(a.end);
        if (start == null ||
            end == null ||
            start.measure > end.measure ||
            (start.measure == end.measure && start.note >= end.note)) {
          continue;
        }
        links.add({
          'kind': a.kind.name,
          'start': {'measure': start.measure, 'note': start.note},
          'end': {'measure': end.measure, 'note': end.note},
        });
      }
      for (final r in page.rests) {
        final start = index.position(r.start), end = index.position(r.end);
        if (start != null &&
            end != null &&
            end.measure > start.measure &&
            index.isRestRun(start.measure, end.measure)) {
          rests.add({
            'firstMeasure': start.measure,
            'count': end.measure - start.measure + 1,
          });
        }
      }
    }
    final data = {
      'tonic': tonic,
      'bpm': bpm,
      'legacyDots': legacyDots,
      if (display != null) 'display': display!.name,
      if (range != null) 'range': [range!.start, range!.end],
      if (window != null && lastBar > 0)
        'measureRange': [window.start.clamp(0, lastBar - 1) + 1, lastBar],
      'pages': [
        for (final page in pages)
          {
            'name': page.name,
            'text': page.text,
            if (page.staff != null ||
                display == ScoreDisplay.staff ||
                page.signatures.isNotEmpty)
              'staff': _staffPage(
                page,
                keys[page]!,
                page.dotStyle ?? legacyDots,
              ),
            if (page.dotStyle != null) 'legacyDots': page.dotStyle,
            if (page.structurallyEdited) 'editedScore': true,
            if (page.joinsPreviousBar) 'joinPreviousBar': true,
            if (page.signatures.isNotEmpty)
              'signatures': [
                for (final e in page.indexed(page.signatures).entries)
                  {'event': e.key + 1, ...e.value.toJson()},
              ],
            if (page.accidentals.isNotEmpty)
              'accidentals': [
                for (final e in page.indexed(page.accidentals).entries)
                  [e.key + 1, e.value],
              ],
            'photo': ?photos?[page],
            if (page.draft.tonic != null) 'detectedTonic': page.draft.tonic,
            if (page.manualTonic != null) 'tonic': page.manualTonic,
            if (page.notes.isNotEmpty)
              'anchors': [
                for (final n in page.notes)
                  {
                    'span': [n.start, n.end],
                    if (photos?.containsKey(page) == true)
                      'box': [n.box.left, n.box.top, n.box.right, n.box.bottom],
                    if (n.reason != null) 'reason': n.reason,
                    if (n.alternative != null) 'alternative': n.alternative,
                    if (n.confirmed) 'confirmed': true,
                    if (n.edited) 'edited': true,
                  },
              ],
          },
      ],
      'multiRests': rests,
      'arcs': links,
    };
    final version =
        pages.any(
          (p) =>
              p.signatures.isNotEmpty ||
              p.accidentals.isNotEmpty ||
              p.dotStyle != null ||
              p.joinsPreviousBar,
        )
        ? '${signature}5'
        : display == ScoreDisplay.staff || pages.any((p) => p.staff != null)
        ? '${signature}4'
        : header;
    return '$version\n${const JsonEncoder.withIndent('  ').convert(data)}\n';
  }

  /// A null result is an ordinary text score. Invalid books leave the editor intact.
  static ScoreBook? decode(
    String input, {
    ScoreSheet Function(String name, Map<String, dynamic> photo)? restorePhoto,
  }) {
    final text = input.startsWith('\uFEFF') ? input.substring(1) : input;
    if (!text.startsWith(signature)) return null;
    final newline = text.indexOf('\n');
    final version = newline < 0 ? '' : text.substring(0, newline).trimRight();
    if (![
      '${signature}5',
      '${signature}4',
      header,
      '${signature}2',
      '${signature}1',
    ].contains(version)) {
      throw const FormatException('此谱本版本暂不支持');
    }
    Never invalid() => throw const FormatException('谱本格式有误，请检查文件是否完整');
    int integer(Object? value, int low, int high) =>
        value is int && value >= low && value <= high ? value : invalid();
    String? string(Object? value) =>
        value == null || value is String ? value as String? : invalid();
    bool flag(Object? value) => value == null
        ? false
        : value is bool
        ? value
        : invalid();
    dynamic data;
    try {
      data = jsonDecode(text.substring(newline + 1));
    } on FormatException {
      invalid();
    }
    if (data is! Map<String, dynamic>) invalid();
    final raw = data['pages'];
    if (raw is! List || raw.isEmpty) invalid();
    final pages = <ScoreSheet>[];
    final tonic = integer(data['tonic'], 0, 127);
    final legacy = flag(data['legacyDots']);
    final mode = data['display'];
    if (mode != null && !ScoreDisplay.values.any((s) => s.name == mode)) {
      invalid();
    }
    var inherited = tonic;
    for (final item in raw) {
      if (item is! Map<String, dynamic> ||
          item['name'] is! String ||
          (item['text'] is! String && item['staff'] is! Map)) {
        invalid();
      }
      final staffData = item['staff'];
      if (staffData != null && staffData is! Map) invalid();
      final signature = staffData == null
          ? null
          : StaffSignature.fromJson(staffData);
      var source = string(item['text']) ?? '';
      final changes = <int, StaffSignature>{}, signs = <int, int>{};
      final signatureList = item['signatures'] ?? const [],
          signList = item['accidentals'] ?? const [];
      if (signatureList is! List || signList is! List) invalid();
      for (final e in signatureList) {
        if (e is! Map) invalid();
        final index = integer(e['event'], 1, 0x7fffffff) - 1;
        if (changes.containsKey(index)) invalid();
        changes[index] = StaffSignature.fromJson(e);
      }
      for (final e in signList) {
        if (e is! List || e.length != 2) invalid();
        final index = integer(e[0], 1, 0x7fffffff) - 1;
        if (signs.containsKey(index)) invalid();
        signs[index] = integer(e[1], -1, 1);
      }
      final detectedKey = string(item['detectedTonic']) ?? signature?.tonicName;
      final pageKey = item['tonic'] is int
          ? item['tonic'] as int
          : detectedKey == null
          ? inherited
          : Score.parse('1=$detectedKey 1').notes.first.midi!;
      var sourceChanged = false;
      if (staffData is Map && staffData['measures'] != null) {
        final canonical = _staffSource(staffData['measures']);
        List? old;
        try {
          old = _staffBars(
            source,
            signature!,
            pageKey,
            item['legacyDots'] == null ? legacy : flag(item['legacyDots']),
            changes,
          );
        } on FormatException {
          /* An external editor may supply only structured notes. */
        }
        if (jsonEncode(old) !=
            jsonEncode(
              _staffBars(canonical, signature!, pageKey, false, changes),
            )) {
          source = canonical;
          sourceChanged = true;
        }
      } else if (item['text'] is! String) {
        invalid();
      }
      final detected = string(item['detectedTonic']);
      if (detected != null &&
          !RegExp(r'^[A-Ga-g][#b♯♭]?[1-7]?$').hasMatch(detected)) {
        invalid();
      }
      final photo = item['photo'];
      final page = restorePhoto != null && photo is Map<String, dynamic>
          ? restorePhoto(item['name'], photo)
          : ScoreSheet.fromText(item['name'], source, detectedTonic: detected);
      page.staffOverride = signature;
      page.text = source;
      if (item['legacyDots'] != null) page.dotStyle = flag(item['legacyDots']);
      page.structurallyEdited = flag(item['editedScore']);
      page.joinsPreviousBar = flag(item['joinPreviousBar']) && pages.isNotEmpty;
      final count = scoreTokens(source).length;
      if ([...changes.keys, ...signs.keys].any((i) => i >= count)) invalid();
      for (final e in changes.entries) {
        page.signatures[page.point(e.key)] = e.value;
      }
      for (final e in signs.entries) {
        page.accidentals[page.point(e.key)] = e.value;
      }
      page.notes.clear();
      page.arcs.clear();
      page.rests.clear();
      if (item['tonic'] != null) {
        page.manualTonic = integer(item['tonic'], 0, 127);
      }
      final anchors = sourceChanged ? const [] : item['anchors'] ?? const [];
      if (anchors is! List) invalid();
      var previous = 0;
      for (final anchor in anchors) {
        if (anchor is! Map) invalid();
        final pos = anchor['span'];
        if (pos is! List || pos.length != 2) invalid();
        final start = integer(pos[0], previous, page.text.length);
        final end = integer(pos[1], start, page.text.length);
        previous = start;
        page.notes.add(
          SourceNote(
              start,
              end,
              restorePhoto != null && anchor['box'] is List
                  ? rectFromList(anchor['box'])
                  : Rect.zero,
              string(anchor['reason']),
              string(anchor['alternative']),
            )
            ..confirmed = flag(anchor['confirmed'])
            ..edited = flag(anchor['edited']),
        );
      }
      inherited = page.effectiveTonic(inherited);
      pages.add(page);
    }
    NoteRange? range;
    final bounds = data['range'];
    if (bounds != null) {
      if (bounds is! List || bounds.length != 2) invalid();
      final start = integer(bounds[0], 0, 0x7ffffffe);
      range = (start: start, end: integer(bounds[1], start + 1, 0x7fffffff));
    }
    NoteRange? measures;
    if (version != '${signature}1') {
      final index = _BookPositions(pages);
      final selected = data['measureRange'];
      if (selected != null) {
        if (selected is! List || selected.length != 2) invalid();
        final first = integer(selected[0], 1, index.measureCount);
        measures = (
          start: first - 1,
          end: integer(selected[1], first, index.measureCount),
        );
      }
      final links = data['arcs'] ?? const [],
          runs = data['multiRests'] ?? const [];
      if (links is! List || runs is! List) invalid();
      (ScoreSheet, int) endpoint(dynamic at) {
        if (at is! Map) invalid();
        final m = integer(at['measure'], 1, index.measureCount),
            n = integer(at['note'], 1, 0x7fffffff);
        return index.events[(m, n)] ?? invalid();
      }

      for (final a in links) {
        if (a is! Map) invalid();
        final start = endpoint(a['start']), end = endpoint(a['end']);
        final kind = ArcKind.values
            .where((k) => k.name == a['kind'])
            .firstOrNull;
        if (kind == null ||
            pages.indexOf(start.$1) > pages.indexOf(end.$1) ||
            (start.$1 == end.$1 && start.$2 >= end.$2)) {
          invalid();
        }
        start.$1.link(start.$2, end.$1, end.$2, kind);
      }
      for (final r in runs) {
        if (r is! Map) invalid();
        final first = integer(r['firstMeasure'], 1, index.measureCount);
        final last =
            first + integer(r['count'], 2, index.measureCount - first + 1) - 1;
        if (!index.isRestRun(first, last)) invalid();
        final start = index.events[(first, 1)]!, end = index.events[(last, 1)]!;
        if (start.$1 != end.$1) invalid();
        start.$1.rest(start.$2, end.$2);
      }
    }
    return ScoreBook(
      pages,
      tonic: tonic,
      bpm: integer(data['bpm'], 20, 300),
      legacyDots: legacy,
      display: mode == null ? null : ScoreDisplay.values.byName(mode),
      range: range,
      measureRange: measures,
    );
  }
}

// Store the written events rather than only MIDI numbers: F# and Gb can occupy
// different staff positions. Beat units are quarter notes in every meter.
Map<String, dynamic> _staffPage(ScoreSheet page, int tonic, bool legacy) {
  final key = tonic;
  final sig = page.writtenSignature ?? StaffSignature.forTonic(key);
  final data = sig.toJson();
  try {
    data['measures'] = _staffBars(
      page.text,
      sig,
      key,
      legacy,
      page.indexed(page.signatures),
    );
  } on FormatException {
    // The library also saves unfinished edits. The raw text is recoverable.
  }
  return data;
}

List<List<Map<String, dynamic>>> _staffBars(
  String source,
  StaffSignature sig,
  int tonic,
  bool legacy, [
  Map<int, StaffSignature> changes = const {},
]) {
  final score = Score.parse(
    source,
    tonic: tonic,
    legacyDots: legacy,
    keepMarks: true,
    allowUnknown: true,
    staff: sig,
    staffChanges: changes,
  );
  final bars = <List<Map<String, dynamic>>>[];
  for (final mark in score.marks) {
    if (mark.measure > bars.length) bars.add([]);
    final n = score.notes[mark.event], ornament = n.ornament;
    bars.last.add({
      'pitches': mark.isHold ? <String>[] : (n.staff ?? sig).spell(n),
      if (!mark.isHold && n.voices != null) 'voices': n.voices!.token,
      'beats': staffBeatText(mark.beats),
      if (mark.isHold) 'hold': true,
      if (mark.spelling.startsWith('?')) 'unknown': true,
      if (!mark.isHold && ornament != null) ...{
        if (ornament.before.isNotEmpty)
          'before': [
            for (final p in ornament.before)
              noteName(p.midi).replaceAll('♯', '#'),
          ],
        if (ornament.kind != null) 'ornament': ornament.kind!.code,
        if (ornament.after.isNotEmpty)
          'after': [
            for (final p in ornament.after)
              noteName(p.midi).replaceAll('♯', '#'),
          ],
      },
    });
  }
  return bars;
}

String _staffSource(dynamic bars) {
  Never bad() => throw const FormatException('五线谱小节、音高或拍长无效');
  if (bars is! List || bars.isEmpty) bad();
  String group(dynamic pitches) {
    if (pitches is! List ||
        pitches.isEmpty ||
        pitches.any((p) => p is! String)) {
      bad();
    }
    for (final p in pitches) {
      parseStaffPitch(p);
    }
    return pitches.join(' ');
  }

  return bars
      .map((bar) {
        if (bar is! List || bar.isEmpty) bad();
        final tokens = <String>[];
        for (final e in bar) {
          if (e is! Map || e['pitches'] is! List) bad();
          final pitches = e['pitches'] as List, beats = e['beats'].toString();
          if (!RegExp(r'^\d+(?:\.\d+)?(?:/\d+)?$').hasMatch(beats)) bad();
          String value;
          if (pitches.isEmpty) {
            value = e['hold'] == true
                ? '-'
                : e['unknown'] == true
                ? '?'
                : '0';
          } else {
            group(pitches);
            value = pitches.length == 1
                ? pitches.first
                : '[${pitches.join('+')}]';
          }
          final voicing = e['voices'];
          if (voicing != null) {
            if (voicing is! String ||
                !voicing.startsWith('[') ||
                !voicing.endsWith(']')) {
              bad();
            }
            final parts = StaffVoices.parse(
              voicing.substring(1, voicing.length - 1),
            );
            final declared =
                pitches.cast<String>().map(parseStaffPitch).toList()..sort();
            if (declared.join(',') == parts.pitches.join(',')) {
              value = parts.token;
            }
          }
          if (beats != '1') value += ':$beats';
          if (e['before'] != null) value = '{${group(e['before'])}}$value';
          if (e['ornament'] != null) {
            final kind = OrnamentKind.fromCode(e['ornament'].toString());
            if (kind == null) bad();
            value += '~${kind.code}';
          }
          if (e['after'] != null) value += '>{${group(e['after'])}}';
          tokens.add(value);
        }
        return '${tokens.join(' ')} |';
      })
      .join('\n');
}

Rect rectFromList(dynamic v) {
  if (v is! List || v.length != 4 || v.any((n) => n is! num || !n.isFinite)) {
    throw const FormatException('谱图坐标有误');
  }
  return Rect.fromLTRB(
    (v[0] as num).toDouble(),
    (v[1] as num).toDouble(),
    (v[2] as num).toDouble(),
    (v[3] as num).toDouble(),
  );
}

/// Number actual printed bars (including bars made entirely of holds). Token
/// locations remain usable while a player is still correcting an unreadable note.
class _BookPositions {
  _BookPositions(List<ScoreSheet> pages) {
    var lastNote = 0;
    for (final page in pages) {
      final tokens = scoreTokens(page.text);
      final local = <({int measure, int note})>[];
      byPage[page] = local;
      var i = 0;
      var firstBar = true;
      for (final bar in RegExp(r'[^|｜]+').allMatches(page.text)) {
        final content = bar
            .group(0)!
            .replaceFirst(
              RegExp(r'^\s*1\s*=\s*[A-Ga-g][#b♯♭]?[1-7]?(?=\s|$)'),
              '',
            )
            .trim();
        if (content.isEmpty) continue;
        final joined = firstBar && page.joinsPreviousBar && measureCount > 0;
        if (!joined) measureCount++;
        if (joined) restBars.remove(measureCount);
        var n = joined ? lastNote : 0;
        firstBar = false;
        final begins = i;
        while (i < tokens.length && tokens[i].start < bar.end) {
          n++;
          events[(measureCount, n)] = (page, i);
          local.add((measure: measureCount, note: n));
          i++;
        }
        lastNote = n;
        if (!joined &&
            n == 1 &&
            tokens[begins].group(0)!.startsWith(RegExp('[0Rr]'))) {
          restBars.add(measureCount);
        }
      }
    }
  }
  int measureCount = 0;
  final events = <(int, int), (ScoreSheet, int)>{};
  final byPage = <ScoreSheet, List<({int measure, int note})>>{};
  final restBars = <int>{};
  ({int measure, int note})? position(SheetPoint point) => point.event == null
      ? null
      : byPage[point.page]?.elementAtOrNull(point.event!);
  bool isRestRun(int first, int last) {
    for (var m = first; m <= last; m++) {
      if (!restBars.contains(m)) return false;
    }
    return true;
  }
}
