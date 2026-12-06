part of 'reader.dart';

DynamicLibrary _staffLibrary() {
  if (Platform.isWindows && Platform.environment.containsKey('FLUTTER_TEST')) {
    final path =
        Platform.environment['XIANZHUN_TEST_ENGINE'] ??
        'dist/Windows-x64/xianyin_audio.dll';
    if (File(path).existsSync()) {
      final sibling = File('${File(path).parent.path}/onnxruntime.dll');
      DynamicLibrary.open(
        (sibling.existsSync()
                ? sibling
                : File('native/vendor/windows/onnxruntime.dll'))
            .absolute
            .path,
      );
      return DynamicLibrary.open(File(path).absolute.path);
    }
  }
  return AudioDevice.lib;
}

ScoreDraft? _readPrintedStaff(Uint8List gray, int w, int h, String models) {
  final read = _staffLibrary()
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Uint8>, Int32, Int32, Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Uint8>, int, int, Pointer<Utf8>)
      >('xy_read_staff');
  final pixels = calloc<Uint8>(gray.length), dir = models.toNativeUtf8();
  try {
    pixels.asTypedList(gray.length).setAll(0, gray);
    final raw = read(pixels, w, h, dir).toDartString();
    if (raw.startsWith('!')) {
      throw FormatException('五线谱识别失败 · ${raw.substring(1)}');
    }
    return decodeStaffReads(jsonDecode(raw) as List, w, h, gray: gray);
  } finally {
    calloc.free(dir);
    calloc.free(pixels);
  }
}

class _StaffEvent {
  _StaffEvent(
    this.names,
    this.beats,
    this.x,
    this.confidence, {
    this.count = 1,
    this.slur = '',
    this.ornament = '',
    this.graces = const [],
    this.suspect = false,
  });
  final List<String> names;
  double beats, x, confidence;
  int count;
  String slur, ornament;
  List<String> graces;
  bool suspect;
  double startSupport = 0, stopSupport = 0;
  String get pitchKey => names.join('+');
  String get spelling {
    var s = names.contains('?')
        ? '?'
        : names.isEmpty
        ? '0'
        : names.length == 1
        ? names.first
        : '[$pitchKey]';
    if (beats != 1) s += ':${staffBeatText(beats)}';
    if (ornament.isNotEmpty && names.isNotEmpty && !names.contains('?')) {
      s += '~$ornament';
    }
    return graces.isEmpty ? s : '{${graces.join(' ')}}$s';
  }

  _StaffEvent copy() => _StaffEvent(
    List.of(names),
    beats,
    x,
    confidence,
    count: count,
    slur: slur,
    ornament: ornament,
    graces: graces,
    suspect: suspect,
  );
}

final _kernToken = RegExp(r'^(note|rest)_(\d+)([mG]?)(\.*)$');
List<List<_StaffEvent>> _staffGroups(List<dynamic> tokens) {
  final groups = <List<_StaffEvent>>[];
  var notes = <_StaffEvent>[], chord = false;
  var graces = <String>[];
  void finish() {
    if (notes.isNotEmpty) groups.add(notes);
    notes = [];
    chord = false;
    graces = [];
  }

  for (final t in tokens) {
    final label = t[0] as String;
    if (label.toLowerCase().contains('barline') || label.startsWith('repeat')) {
      finish();
      continue;
    }
    if (label == 'chord') {
      chord = true;
      continue;
    }
    final m = _kernToken.firstMatch(label);
    if (m == null) continue;
    final n = int.parse(m[2]!);
    final x = (t[5] as num).toDouble(), confidence = (t[6] as num).toDouble();
    if (m[3] == 'm') {
      finish();
      groups.add([_StaffEvent([], 4, x, confidence, count: n)]);
      continue;
    }
    var length = (n == 0 ? 8.0 : 4 / n) * (2 - 1 / (1 << m[4]!.length));
    final names = <String>[];
    if (m[1] == 'note') {
      final p = t[1] as String;
      if (RegExp(r'^[A-G][0-8]$').hasMatch(p)) {
        final a = t[2];
        names.add('${p[0]}${a == '#' || a == 'b' ? a : ''}${p[1]}');
      } else {
        names.add('?');
      }
    }
    if (m[3] == 'G') {
      graces.addAll(names.where((p) => p != '?'));
      chord = false;
      continue;
    }
    if (chord &&
        notes.isNotEmpty &&
        names.isNotEmpty &&
        notes.last.names.isNotEmpty) {
      final last = notes.last;
      for (final p in names) {
        if (!last.names.contains(p)) last.names.add(p);
      }
      last.names.sort(
        (p, q) => p == '?'
            ? 1
            : q == '?'
            ? -1
            : parseStaffPitch(p).compareTo(parseStaffPitch(q)),
      );
      last.confidence = math.min(last.confidence, confidence);
    } else {
      notes.add(
        _StaffEvent(
          names,
          length,
          x,
          confidence,
          graces: names.isEmpty ? const [] : graces,
          slur: t[3] as String,
          ornament: switch (t[4]) {
            'trill' => 'tr',
            'turn' => 'turn',
            'mordent' => 'mord',
            _ => '',
          },
        ),
      );
      graces = [];
    }
    chord = false;
  }
  finish();
  return groups;
}

double _barBeats(List<_StaffEvent> bar) => bar.fold(0.0, (n, e) => n + e.beats);
double _similarity(_StaffEvent a, _StaffEvent b) =>
    (a.pitchKey == b.pitchKey ? 1.4 : 0.0) + (a.beats == b.beats ? 0.8 : 0.0);

List<_StaffEvent> _voteStaffBar(List<List<_StaffEvent>> choices, double meter) {
  if (choices.isEmpty) return [];
  double merit(List<_StaffEvent> c) {
    double value = (_barBeats(c) - meter).abs() < .004 ? 3.0 : 0;
    for (final other in choices) {
      if (identical(c, other)) continue;
      if (other.length != c.length) {
        value -= .3;
        continue;
      }
      value += .7;
      for (var i = 0; i < c.length; i++) {
        value += _similarity(c[i], other[i]) / c.length;
      }
    }
    return value +
        c.fold(
              0.0,
              (s, e) => s + e.confidence - (e.names.contains('?') ? 2 : 0),
            ) /
            c.length;
  }

  final origin = choices.reduce((a, b) => merit(a) >= merit(b) ? a : b);
  final cohort = choices.where((c) => c.length == origin.length).toList();
  final result = <_StaffEvent>[];
  var lengths = <int, ({double merit, List<double> values})>{
    0: (merit: 0, values: []),
  };
  for (var i = 0; i < origin.length; i++) {
    final votes = <String, double>{}, duration = <double, double>{};
    for (final c in cohort) {
      final e = c[i], weight = 1 + e.confidence;
      votes.update(e.pitchKey, (v) => v + weight, ifAbsent: () => weight);
      duration.update(e.beats, (v) => v + weight, ifAbsent: () => weight);
    }
    if (votes.keys.any((key) => !key.contains('?'))) {
      votes.removeWhere((key, value) => key.contains('?'));
    }
    final winner = votes.entries
        .reduce((a, b) => a.value >= b.value ? a : b)
        .key;
    final reading = cohort
        .map((c) => c[i])
        .where((e) => e.pitchKey == winner)
        .reduce((a, b) => a.confidence >= b.confidence ? a : b)
        .copy();
    final graceVotes = <String, double>{};
    double start = 0, stop = 0, total = 0;
    for (final c in cohort) {
      final candidate = c[i];
      final weight = 1 + candidate.confidence;
      total += weight;
      if (candidate.slur.contains('slurStart')) start += weight;
      if (candidate.slur.contains('slurStop')) stop += weight;
      if (candidate.pitchKey != winner) continue;
      final group = candidate.graces.join(' ');
      graceVotes.update(group, (v) => v + weight, ifAbsent: () => weight);
    }
    final grace = graceVotes.entries
        .reduce((a, b) => a.value >= b.value ? a : b)
        .key;
    reading.graces = grace.isEmpty ? const [] : grace.split(' ');
    reading.startSupport = start / total;
    reading.stopSupport = stop / total;
    reading.slur = [
      if (reading.startSupport >= .5) 'slurStart',
      if (reading.stopSupport >= .5) 'slurStop',
    ].join('_');
    reading.suspect =
        reading.names.contains('?') ||
        (votes.length > 1 && votes[winner]! < cohort.length * 1.16);
    result.add(reading);
    final next = <int, ({double merit, List<double> values})>{};
    for (final prev in lengths.entries) {
      for (final d in duration.entries) {
        final ticks = prev.key + (d.key * 960).round(),
            m = prev.value.merit + d.value;
        if (ticks > math.max(960 * 128, meter * 960 * 2)) continue;
        if (!next.containsKey(ticks) || m > next[ticks]!.merit) {
          next[ticks] = (merit: m, values: [...prev.value.values, d.key]);
        }
      }
    }
    lengths = next;
  }
  if (lengths.isNotEmpty) {
    final best =
        lengths[(meter * 960).round()] ??
        lengths.values.reduce((a, b) => a.merit >= b.merit ? a : b);
    for (var i = 0; i < result.length; i++) {
      result[i].beats = best.values[i];
    }
  }
  return result;
}

/// Fuse readings by their printed bar and account for every chord as one onset.
/// Attention coordinates are in original page units after undoing the crop.
ScoreDraft? decodeStaffReads(
  List<dynamic> rows,
  int w,
  int h, {
  Uint8List? gray,
}) {
  if (rows.isEmpty) return null;
  final keys = <int, int>{},
      clefs = <String, int>{},
      meters = <int, int>{},
      totals = <int, int>{};
  void vote<T>(Map<T, int> map, T key) =>
      map.update(key, (v) => v + 1, ifAbsent: () => 1);
  T winner<T>(Map<T, int> map, T fallback) => map.isEmpty
      ? fallback
      : map.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  for (final row in rows) {
    for (final sequence in (row['reads'] as List)) {
      for (final t in sequence) {
        final s = t[0] as String;
        if (s.startsWith('keySignature_')) {
          vote(keys, int.parse(s.split('_').last));
        }
        if (s.startsWith('clef_')) vote(clefs, s);
        if (s.startsWith('timeSignature/')) {
          vote(meters, int.parse(s.split('/').last));
        }
      }
      for (final bar in _staffGroups(sequence)) {
        final ticks = (_barBeats(bar) * 960).round();
        if (ticks >= 480 && ticks <= 15360 && ticks % 240 == 0) {
          vote(totals, ticks);
        }
      }
    }
  }
  if (clefs.isEmpty) return null;
  final meter = winner(totals, 3840) / 960, den = winner(meters, 4);
  final signature = StaffSignature(
    clef: winner(clefs, 'clef_G2').startsWith('clef_F')
        ? StaffClef.bass
        : StaffClef.treble,
    fifths: winner(keys, 0).clamp(-7, 7),
    numerator: (meter * den / 4).round().clamp(1, 32),
    denominator: den,
  );
  final boxes = <ui.Rect>[],
      warnings = <int, String>{},
      arcs = <ScoreArc>[],
      rests = <RestRun>[],
      lines = <String>[];
  final staffRows = <_PrintedRow>[];
  final observed = <_StaffEvent>[], evidence = <(int, int), double>{};
  final verified = <ScoreArc>[];
  int? openSlur;
  for (final row in rows) {
    final rowStart = boxes.length;
    final triplets = <(int, int)>[];
    final slices = (row['bars'] as List),
        mids = (row['mid'] as List).cast<num>();
    final rowClefs = <String, int>{};
    for (final scan in row['reads'] as List) {
      for (final token in scan) {
        final name = token[0] as String;
        if (name.startsWith('clef_')) {
          vote(rowClefs, name);
          break;
        }
      }
    }
    final rowClef = winner(
      rowClefs,
      'clef_${signature.clef == StaffClef.bass ? 'F4' : 'G2'}',
    );
    final opticalStaff = StaffSignature(
      clef: rowClef.startsWith('clef_F') ? StaffClef.bass : StaffClef.treble,
      fifths: signature.fifths,
    );
    final unit = (row['gap'] as num).toDouble(), dx = unit * h / w;
    final scans = [for (final seq in (row['reads'] as List)) _staffGroups(seq)];
    if (scans.every((s) => s.isEmpty)) continue;
    double structure(List<List<_StaffEvent>> scan) {
      if (scan.isEmpty) return -100;
      final agree = scans.where((s) => s.length == scan.length).length;
      final complete = scan
          .where((bar) => (_barBeats(bar) - meter).abs() < .004)
          .length;
      return agree * 1.6 + complete / scan.length * 4;
    }

    final anchor = scans.reduce((a, b) => structure(a) >= structure(b) ? a : b);
    final dividers = <double>[(row['left'] as num).toDouble()];
    for (var j = 1; j < anchor.length; j++) {
      final between = (anchor[j - 1].last.x + anchor[j].first.x) / 2;
      dividers.add(math.max(dividers.last, between));
    }
    dividers.add(math.max(dividers.last, (row['right'] as num).toDouble()));
    final fragments = [for (final cut in slices) ..._staffGroups(cut['read'])];
    double center(List<_StaffEvent> bar) =>
        bar.fold(0.0, (s, e) => s + e.x) / bar.length;
    final written = <String>[];
    for (var j = 0; j < anchor.length; j++) {
      final l = dividers[j], r = dividers[j + 1];
      final choices = <List<_StaffEvent>>[];
      for (final scan in scans) {
        if (scan.length == anchor.length) {
          choices.add(scan[j]);
          continue;
        }
        final inside = [
          for (final bar in scan)
            for (final e in bar)
              if (e.x >= l && e.x < r) e,
        ];
        if (inside.isNotEmpty) choices.add(inside);
      }
      for (final f in fragments) {
        if (center(f) >= l &&
            center(f) < r &&
            f.every((e) => e.x >= l - dx * 3 && e.x <= r + dx * 3)) {
          choices.add(f);
        }
      }
      final sign = slices
          .where((c) => c['rest'] > 1 && c['x'] >= l && c['x'] <= r)
          .firstOrNull;
      final hasRestReading = choices.any(
        (c) =>
            c.length == 1 &&
            c.single.names.isEmpty &&
            (c.single.count > 1 || (c.single.beats - meter).abs() < .004),
      );
      var count = 0;
      if (sign != null && hasRestReading) {
        count = sign['rest'] as int;
        // The model has tokens for counts 2 through 10. Within that range,
        // agreement across views can disambiguate the digit above a thick bar.
        final counted = [
          for (final c in choices)
            if (c.length == 1 && c.single.names.isEmpty && c.single.count > 1)
              c.single.count,
        ];
        if (count <= 10 && counted.length >= 3 && counted.toSet().length == 1) {
          count = counted.first;
        }
      }
      final material = count > 1
          ? [
              _StaffEvent(
                [],
                meter,
                (sign['x'] as num).toDouble(),
                1,
                count: count,
              ),
            ]
          : _voteStaffBar(choices, meter);
      if (material.isEmpty) continue;
      final measures = material.length == 1 ? material.first.count : 1;
      if (measures > 1) rests.add(RestRun(boxes.length, measures));
      for (var repeat = 0; repeat < measures; repeat++) {
        triplets.addAll(_opticalTriplets(material, boxes.length));
        final tokens = <String>[];
        for (final e in material) {
          final index = boxes.length,
              x = e.x.clamp(l, r),
              u = x.clamp(0.0, 1.0) * (mids.length - 1),
              p = u.floor();
          observed.add(e);
          final mid =
              mids[p] +
              (u - p) * (mids[math.min(p + 1, mids.length - 1)] - mids[p]);
          final steps = [
            for (final name in e.names)
              if (name != '?')
                opticalStaff.written(parseStaffPitch(name), name).degree -
                    opticalStaff.bottomDegree,
          ];
          final top =
              mid + (steps.isEmpty ? -.8 : 2.0 - steps.last * .5) * unit;
          final bottom =
              mid + (steps.isEmpty ? 0.8 : 2.0 - steps.first * .5) * unit;
          boxes.add(
            ui.Rect.fromLTRB(
              (x - .95 * dx).clamp(0, 1),
              (top - .65 * unit).clamp(0, 1),
              (x + .95 * dx).clamp(0, 1),
              (bottom + .65 * unit).clamp(0, 1),
            ),
          );
          if (e.suspect) warnings[index] = '局部复读的音高有分歧，请对照五线谱核准';
          if (e.slur.contains('slurStop') &&
              openSlur != null &&
              openSlur < index) {
            arcs.add(ScoreArc(openSlur, index, ArcKind.slur));
            evidence[(openSlur, index)] =
                (observed[openSlur].startSupport + e.stopSupport) / 2;
            openSlur = null;
          }
          if (e.slur.contains('slurStart')) openSlur = index;
          if (measures > 1) e.beats = meter;
          tokens.add(e.spelling);
        }
        written.add('${tokens.join(' ')} |');
      }
    }
    if (written.isNotEmpty) {
      final local = arcs.where((a) => a.first >= rowStart).toList();
      final endings = {for (final a in local) a.last: a};
      final junctions = [
        for (final a in local)
          if (endings[a.first] case final before?) (before, a),
      ];
      if (gray != null &&
          gray.length == w * h &&
          unit * h >= 3 &&
          (triplets.isNotEmpty || junctions.isNotEmpty)) {
        final scan = _StaffInk(gray, w, h, unit * h, mids);
        verified.addAll(
          scan.separateJunctions(junctions, observed, boxes, evidence, h),
        );
        verified.addAll(
          scan.readPhrases(triplets, observed, boxes, rowStart, evidence, h),
        );
      }
      lines.add(written.join(' '));
      staffRows.add((
        left: dividers.first,
        right: dividers.last,
        gap: unit,
        mids: mids.map((v) => v.toDouble()).toList(),
      ));
    }
  }
  if (boxes.isEmpty) return null;
  // The optical vocabulary supplies one curve symbol for phrase marks and
  // ties. Only adjacent attacks with the same complete written pitch set
  // can become one sustained event in the player.
  ScoreArc classify(ScoreArc a) {
    final left = observed[a.first], right = observed[a.last];
    if (a.last == a.first + 1 &&
        left.names.isNotEmpty &&
        !left.names.contains('?') &&
        left.pitchKey == right.pitchKey) {
      return ScoreArc(a.first, a.last, ArcKind.tie);
    }
    return a;
  }

  final draft = ScoreDraft(
    lines.join('\n'),
    '已按五线谱识读 ${lines.length} 行、${boxes.length} 个音符或休止。'
    '${lines.any((s) => s.contains('[')) ? ' 已识别同拍高低声部。' : ''}',
    boxes,
    w / h,
    warnings,
    signature.tonicName,
    {},
    true,
    _distinctPrintedArcs([
      for (final a in arcs)
        if (!verified.any(
          (v) => (a.first - v.first).abs() <= 1 && (a.last - v.last).abs() <= 1,
        ))
          classify(a),
      ...verified.map(classify),
    ], evidence: evidence),
    rests,
    signature,
  );
  return gray == null
      ? draft
      : _pairPrintedRows(draft, gray, w, h, staves: staffRows);
}
