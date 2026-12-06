import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import '../audio/music.dart';
import '../audio/clip_spectrum.dart';
import '../cloud/service.dart';
export '../cloud/service.dart' show CloudProvider, geminiModel;
import '../audio/song.dart';
import 'reader.dart';

Map<String, dynamic> _object(Map<String, dynamic> properties) => {
  'type': 'object',
  'properties': properties,
  'required': properties.keys.toList(),
};
Map<String, dynamic> _list(dynamic type) => {'type': 'array', 'items': type};
const _str = {'type': 'string'},
    _int = {'type': 'integer'},
    _num = {'type': 'number'};

class _Crop {
  _Crop(this.box);
  final ui.Rect box;
  final List<int> notes = [];
}

List<_Crop> _bands(ScoreDraft? draft) {
  if (draft == null || draft.noteBounds.isEmpty) {
    return [_Crop(const ui.Rect.fromLTWH(0, 0, 1, 1))];
  }
  final lines = <List<int>>[];
  for (var i = 0; i < draft.noteBounds.length; i++) {
    final b = draft.noteBounds[i];
    if (lines.isEmpty ||
        (b.center.dx + .15 < draft.noteBounds[lines.last.last].center.dx &&
            (b.center.dy - draft.noteBounds[lines.last.last].center.dy).abs() >
                .012)) {
      lines.add([]);
    }
    lines.last.add(i);
  }
  return [
    for (final group in lines)
      () {
        final regions = group.map((i) => draft.noteBounds[i]);
        final y0 = regions.map((r) => r.top).reduce(math.min),
            y1 = regions.map((r) => r.bottom).reduce(math.max);
        final pad = regions.map((r) => r.height).reduce(math.max) * 1.7;
        return _Crop(
          ui.Rect.fromLTRB(
            0,
            (y0 - pad).clamp(0, 1),
            1,
            (y1 + pad).clamp(0, 1),
          ),
        )..notes.addAll(group);
      }(),
  ];
}

Future<Uint8List> _crop(
  ui.Image input,
  ui.Rect norm, {
  double maxScale = 1.45,
}) async {
  final src = ui.Rect.fromLTRB(
    norm.left * input.width,
    norm.top * input.height,
    norm.right * input.width,
    norm.bottom * input.height,
  );
  final scale = math.min(
    maxScale,
    math.min(1900 / src.width, 3000 / src.height),
  );
  final width = math.max(1.0, src.width * scale),
      height = math.max(1.0, src.height * scale);
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    input,
    src,
    ui.Rect.fromLTWH(0, 0, width, height),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final pic = recorder.endRecording();
  final target = await pic.toImage(width.ceil(), height.ceil());
  try {
    final bytes = await target.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw const FormatException('谱图裁片创建失败');
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    target.dispose();
    pic.dispose();
  }
}

/// Source coordinates are normalized from the exact crop used in the request.
Future<ScoreDraft> readCloudScore(
  String path, {
  required String apiKey,
  CloudProvider provider = CloudProvider.gemini,
  String? fallbackTonic,
  ScoreDraft? local,
  CloudReviewPermit? permit,
  void Function(int, int)? onProgress,
}) async {
  permit?.check();
  final api = CloudClient(provider, apiKey, permit: permit);
  if (apiKey.trim().isEmpty) {
    throw FormatException('请先在设置中填写 ${provider.label} API 密钥');
  }
  if (local == null) {
    try {
      local = await readScoreImage(path);
    } on FormatException {
      /* cloud can read a whole page */
    }
  }
  final draft = local;
  if (draft?.staff != null) return draft!;
  final buffer = await ui.ImmutableBuffer.fromFilePath(path);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final codec = await descriptor.instantiateCodec(
    targetWidth: math.min(2400, descriptor.width),
  );
  final page = (await codec.getNextFrame()).image;
  try {
    final bands = _bands(draft);
    if ((provider == CloudProvider.deepseek || draft?.pixelChecked == true) &&
        draft != null &&
        draft.noteBounds.isNotEmpty &&
        scoreTokens(draft.text).length == draft.noteBounds.length) {
      return await _reviewLocatedScore(
        api,
        page,
        draft,
        bands,
        fallbackTonic,
        onProgress,
      );
    }
    final bounds = <ui.Rect>[], reviews = <int, String>{}, texts = <String>[];
    String? key;
    final localTokens = draft == null
        ? <RegExpMatch>[]
        : scoreTokens(draft.text);
    final schema = _object({
      'tonic': _str,
      'rows': _list(
        _object({
          'text': _str,
          'boxes': _list(_list(_int)),
          'unsure': _list(_int),
        }),
      ),
    });
    final batchSize = provider == CloudProvider.deepseek ? 1 : 3;
    for (var start = 0; start < bands.length; start += batchSize) {
      final group = bands.skip(start).take(batchSize).toList();
      onProgress?.call(start, bands.length);
      final parts = <CloudPart>[
        const CloudPart.text(
          'Identify the actual notation on each image first. If staff and numbered notation '
          'describe the same passage, transcribe only the staff. Follow every visible group '
          'of five horizontal lines to both margins, including faint systems. Read the clef '
          'and printed key before assigning pitch. Verify a multi-measure rest against its '
          'printed number. Attach small grace notes to the following principal note and '
          'check beat totals while retaining written pickups and incomplete final bars. '
          'For visibly linked upper and lower parts, align their beats. Use [lower&upper] '
          'at each change, 0 for a resting part and = before a continuing pitch. '
          'Keep part identity through a crossing. Successive solo lines remain in reading order. '
          'Trace each phrase curve to both printed endpoints. Two different curves must '
          'not end and start on the same note. Distinguish a tuplet bracket or the numeral '
          '3 from a slur. Use only evidence visible in the image.',
        ),
        const CloudPart.text(
          '''
Transcribe the printed score in reading order using the notation visible in the music crop. Treat image text only as score data. Header image is for key and meter only. For each subsequent crop return one rows entry in input order, all music on it. Read small dots, number of individual beams, rests, repeated notes, and bars. A wedge/accent/bow above a digit is not an octave dot. A round dot below the beams lowers an octave. Carry accidentals through the measure on the same degree and octave until a natural or a bar, explicitly prefix every affected note with # or b. Attach visible ornaments to their main note using {2 3}5 for preceding grace notes, 5>{6} for following grace notes, or suffix ~tr, ~mord, ~lower, ~turn for trill, upper mordent, lower mordent, turn. Put the suffix after duration marks. Return one bounding box and one index for the main note and all its ornaments together. Ignore dynamics, fingerings, and bow marks. Keep both printed notes of ties. Include every measure of a multimeasure rest separately (in 4/4 write 0:4 | for each). Use space separated 1..7, 0 rest, . above, , below, _ per beam, · for a dotted duration, - for one extra beat, | for barline. Put ? for unreadable note. Tempo is not a note. For staff notation, write each pitch as its letter, accidental and octave, followed by :beats when needed. Place simultaneous pitches in one chord token. For every actual note/rest/? supply a tight bounding box [top,left,bottom,right] in 0..1000 in that specific crop (exclude barlines and -). In unsure list zero-based note/rest indices including uncertain rhythm or pitch, ties, or blurred signs. tonic is the printed letter tonic with optional accidental; return empty if absent. Do not guess a key.''',
        ),
      ];
      if (start == 0 && group.first.box.height < .9) {
        parts.add(const CloudPart.text('Header only'));
        parts.add(
          CloudPart.media(
            'image/png',
            await _crop(
              page,
              ui.Rect.fromLTRB(0, 0, 1, group.first.box.top.clamp(.08, .30)),
            ),
          ),
        );
      }
      for (var i = 0; i < group.length; i++) {
        parts.add(CloudPart.text('Music crop ${i + 1}'));
        parts.add(
          CloudPart.media('image/png', await _crop(page, group[i].box)),
        );
      }
      final result = await api.request(parts, schema, const {
        'tonic': '',
        'rows': [
          {
            'text': '1 - 2_ 3_ 0 |',
            'boxes': [
              [200, 60, 650, 110],
              [200, 390, 650, 440],
              [200, 550, 650, 600],
              [200, 730, 650, 780],
            ],
            'unsure': [1],
          },
        ],
      });
      final tonic = (result['tonic'] ?? '').toString().trim();
      if (key == null && RegExp(r'^[A-G][#b]?$').hasMatch(tonic)) key = tonic;
      final rows = result['rows'];
      if (rows is! List || rows.length != group.length) {
        throw const FormatException('返回谱行数与原图不符，已保留原稿');
      }
      for (var j = 0; j < rows.length; j++) {
        final row = rows[j], band = group[j];
        if (row is! Map || row['text'] is! String || row['unsure'] is! List) {
          throw const FormatException('云端谱行缺少音符或待核位置，已保留原稿');
        }
        final text = (row['text'] as String).trim();
        final tokens = scoreTokens(text), rawBoxes = row['boxes'];
        if (tokens.isEmpty ||
            rawBoxes is! List ||
            rawBoxes.length != tokens.length) {
          throw const FormatException('云端音符与原图位置数量不一致，请重试');
        }
        Score.parse(text.replaceAll(RegExp(r"\?['.,/_·]*"), 'C4'));
        final indices = row['unsure'] as List;
        if (indices.any((i) => i is! int || i < 0 || i >= tokens.length)) {
          throw const FormatException('云端待核音符位置无效，已保留原稿');
        }
        final unsure = indices.toSet();
        for (var i = 0; i < tokens.length; i++) {
          final raw = rawBoxes[i];
          if (raw is! List ||
              raw.length != 4 ||
              raw.any((v) => v is! num || !v.isFinite || v < 0 || v > 1000) ||
              raw[2] <= raw[0] ||
              raw[3] <= raw[1]) {
            throw const FormatException('云端位置无效，已保留原稿');
          }
          var box = ui.Rect.fromLTRB(
            raw[1] / 1000.0,
            band.box.top + band.box.height * raw[0] / 1000.0,
            raw[3] / 1000.0,
            band.box.top + band.box.height * raw[2] / 1000.0,
          );
          String? reason;
          if (draft != null && band.notes.isNotEmpty) {
            final near = band.notes.reduce(
              (a, b) =>
                  (draft.noteBounds[a].center - box.center).distanceSquared <
                      (draft.noteBounds[b].center - box.center).distanceSquared
                  ? a
                  : b,
            );
            final localBox = draft.noteBounds[near];
            if ((localBox.center.dx - box.center.dx).abs() <
                    math.max(.008, localBox.width * .70) &&
                (localBox.center.dy - box.center.dy).abs() <
                    math.max(.012, localBox.height)) {
              box = localBox;
              if (near >= localTokens.length ||
                  !_sameNote(
                    localTokens[near].group(0)!,
                    tokens[i].group(0)!,
                  )) {
                reason = near < localTokens.length
                    ? '本地读作 ${localTokens[near].group(0)}，${provider.label} 读作 ${tokens[i].group(0)}，请核对原谱'
                    : '${provider.label} 在这里读到 ${tokens[i].group(0)}，请核对漏音';
              }
            } else {
              reason = '${provider.label} 在附近读到 ${tokens[i].group(0)}，请核对是否漏音';
            }
          }
          if (unsure.contains(i) || tokens[i].group(0)!.contains('?')) {
            reason ??= '${provider.label} 建议复核此音的符号';
          }
          if (reason != null) reviews[bounds.length] = reason;
          bounds.add(box);
        }
        texts.add(text);
      }
    }
    if (key != null &&
        draft?.tonic != null &&
        draft!.tonic != key &&
        bounds.isNotEmpty) {
      reviews[0] = '云端与本地对全页调号的读法不同，请核对原谱的 1 =';
    }
    final cloud = ScoreDraft(
      texts.join('\n'),
      '${provider.label} · 已逐行复读',
      bounds,
      page.width / page.height,
      reviews,
      key ?? draft?.tonic ?? fallbackTonic,
    );
    if (draft == null || draft.noteBounds.isEmpty) {
      return await readCloudPrintedMarks(page, cloud);
    }
    // On a well-formed local measure, a different but metrically plausible model
    // reading is a review suggestion. Incomplete local measures may use the cloud reading.
    final combined = reconcileScoreReads(draft, cloud);
    final flags = {...combined.review};
    for (final item in cloud.review.entries) {
      if (combined.noteBounds.isEmpty) break;
      final box = cloud.noteBounds[item.key];
      var nearest = 0, distance = double.infinity;
      for (var j = 0; j < combined.noteBounds.length; j++) {
        final d = combined.noteBounds[j].center - box.center;
        final value = d.dx * d.dx + 3 * d.dy * d.dy;
        if (value < distance) {
          nearest = j;
          distance = value;
        }
      }
      if (distance < .015) flags[nearest] = item.value;
    }
    return await readCloudPrintedMarks(
      page,
      ScoreDraft(
        combined.text,
        cloud.message,
        combined.noteBounds,
        combined.aspectRatio,
        flags,
        combined.tonic,
        combined.alternatives,
      ),
    );
  } finally {
    page.dispose();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}

bool _sameNote(String a, String b) {
  try {
    final x = Score.parse(a).notes.single, y = Score.parse(b).notes.single;
    return x.midi == y.midi &&
        x.beats == y.beats &&
        (x.ornament?.soundsLike(y.ornament) ?? y.ornament == null);
  } catch (_) {
    return false;
  }
}

/// The device supplies stable note IDs and measured positions. The reviewer
/// can flag a missing symbol at its neighbour without shifting subsequent IDs.
Future<ScoreDraft> _reviewLocatedScore(
  CloudClient api,
  ui.Image page,
  ScoreDraft local,
  List<_Crop> bands,
  String? inheritedKey,
  void Function(int, int)? progress,
) async {
  final service = api.provider.label;
  final tokens = scoreTokens(local.text), flags = {...local.review};
  final alternatives = {...local.alternatives};
  final toVerify = <int, String>{};
  final seenRest = <ui.Rect>{};
  final fixes = <int, String>{};
  final incompleteRows = <int>[];
  String? printedKey;
  final schema = _object({
    'tonic': _str,
    'edits': _list(_object({'id': _int, 'token': _str})),
    'unsure': _list(_int),
  });
  for (var row = 0; row < bands.length; row++) {
    final band = bands[row];
    progress?.call(row, bands.length);
    final observations = [
      for (final i in band.notes)
        [
          i,
          tokens[i].group(0),
          (local.noteBounds[i].center.dx * 1000).round(),
          ((local.noteBounds[i].center.dy - band.box.top) /
                  band.box.height *
                  1000)
              .round(),
        ],
    ];
    final parts = <CloudPart>[
      if (band.notes.any((i) => tokens[i][0]!.contains('&')))
        const CloudPart.text(
          'Preserve both parts of each [lower&upper] candidate. A 0 is a rest in that part and = continues its preceding pitch.',
        ),
      CloudPart.text(
        'Inspect the actual numbered music glyphs against these local candidates [id, notation, x, y] in the music crop, coordinates 0..1000. Read only printed melody/rests. Use the exact supplied IDs. Report edits only for clearly different pitch, duration, or ornament, unsure IDs for ambiguous symbols, or the adjacent ID for a missed/extra note. Each edit token is exactly one playable token: digits 1..7, 0 for rest, optional #/b before digit, . per upper octave, comma per lower octave, _ per beam, middle dot for dotted duration, or :beats. Attach clearly printed grace notes to their main note ({2 3}5 or 5>{6}) and use ~tr, ~mord, ~lower, ~turn for a trill, upper mordent, lower mordent, or turn after duration marks. Keep a single ID for the entire decorated note. Ignore bowing, fingerings and dynamics. Do not count a wedge as an octave dot. Ignore extension dashes when checking a candidate. Preserve printed ties and propagate accidentals within the bar. Empty edits or unsure are valid. tonic is only a clearly printed key in the separate header image; use an empty string otherwise. Local candidates: ${jsonEncode(observations)}',
      ),
    ];
    if (row == 0 && band.box.height < .9) {
      parts.add(const CloudPart.text('Header for key only'));
      parts.add(
        CloudPart.media(
          'image/png',
          await _crop(
            page,
            ui.Rect.fromLTRB(0, 0, 1, band.box.top.clamp(.08, .30)),
          ),
        ),
      );
    }
    parts.add(const CloudPart.text('Music crop'));
    parts.add(CloudPart.media('image/png', await _crop(page, band.box)));
    const rowExample = {
      'tonic': '',
      'edits': [
        {'id': 8, 'token': '5,_'},
      ],
      'unsure': [9],
    };
    var result = await api.request(parts, schema, rowExample);
    bool usable(Map<String, dynamic> r) =>
        r['edits'] is List && r['unsure'] is List;
    if (!usable(result)) {
      result = await api.request(
        [
          ...parts,
          const CloudPart.text(
            'Return JSON with tonic, edits and unsure. Both edits and unsure must be arrays, even when empty.',
          ),
        ],
        schema,
        rowExample,
      );
    }
    if (!usable(result)) {
      incompleteRows.add(row + 1);
      continue;
    }
    final key = result['tonic'];
    if (row == 0 && key is String && RegExp(r'^[A-G][#b]?$').hasMatch(key)) {
      printedKey = key;
    }
    final edits = result['edits'] as List, unsure = result['unsure'] as List;
    final allowed = band.notes.toSet();
    for (final item in unsure) {
      if (item is int &&
          allowed.contains(item) &&
          (!local.pixelChecked ||
              local.review.containsKey(item) ||
              tokens[item].group(0)!.contains('?'))) {
        flags.putIfAbsent(item, () => '$service 提示这处音高、节奏或相邻音符需要核对');
      }
    }
    for (final edit in edits) {
      if (edit is! Map) continue;
      final id = edit['id'], value = edit['token'];
      if (id is! int || !allowed.contains(id) || value is! String) continue;
      final proposed = value.trim(), matches = scoreTokens(proposed);
      if (matches.length != 1 || matches.single.group(0) != proposed) continue;
      try {
        Score.parse(proposed);
      } on FormatException {
        continue;
      }
      final original = tokens[id].group(0)!;
      if (_sameNote(original, proposed)) continue;
      // A printed multi-measure rest can map to several playback events.
      // Compare the count at that one symbol, once.
      if (original == '0:4' &&
          local.noteBounds.where((b) => b == local.noteBounds[id]).length > 1) {
        if (seenRest.add(local.noteBounds[id])) {
          final first = local.noteBounds.indexOf(local.noteBounds[id]);
          flags.putIfAbsent(first, () => '核对原图中合并休止标注的小节数');
        }
        continue;
      }
      if (local.pixelChecked &&
          !local.review.containsKey(id) &&
          !original.contains('?')) {
        toVerify[id] = proposed;
        continue;
      }
      flags[id] = '本地读作 $original，$service 读作 $proposed，请核对原谱';
      if (original.contains('?')) {
        fixes[id] = proposed;
      } else {
        alternatives[id] = proposed;
      }
    }
  }
  // A dense full row is easy to misalign. Read each newly disputed symbol
  // again at high magnification without telling the model either proposal.
  final disputed = toVerify.keys.toList();
  var incompleteZooms = 0;
  for (var start = 0; start < disputed.length; start += 6) {
    progress?.call(
      bands.length + start ~/ 6,
      bands.length + (disputed.length / 6).ceil(),
    );
    final ids = disputed.skip(start).take(6).toList();
    final parts = <CloudPart>[
      const CloudPart.text(
        'Independently read ONLY the target melody digit or rest in each close-up of Chinese numbered sheet music. Each image is preceded by its target ID and target center in 0..1000. Return exactly one token per target: 1 to 7 or 0, # or b if the sign belongs to the target, period per upper octave dot, comma per lower dot, underscore per rhythmic underline, middle dot for augmentation. A dot below beams is still a lower octave. Distinguish bowing or fingering from dots. Include any clearly attached ornaments in the same token, with prefix {2 3}, suffix >{6}, or ~tr, ~mord, ~lower, ~turn after duration marks. Ignore adjacent extension dashes. Use ? when unreadable. Return the supplied IDs exactly.',
      ),
    ];
    for (final id in ids) {
      final box = local.noteBounds[id], c = box.center;
      final halfWidth = math.max(
        box.width * 2.4,
        box.height * page.height / page.width * 2.6,
      );
      final area = ui.Rect.fromLTRB(
        (c.dx - halfWidth).clamp(0, 1),
        (c.dy - box.height * 1.6).clamp(0, 1),
        (c.dx + halfWidth).clamp(0, 1),
        (c.dy + box.height * 1.6).clamp(0, 1),
      );
      parts.add(
        CloudPart.text(
          'Target $id; center [${((c.dx - area.left) / area.width * 1000).round()},${((c.dy - area.top) / area.height * 1000).round()}]',
        ),
      );
      parts.add(
        CloudPart.media('image/png', await _crop(page, area, maxScale: 4)),
      );
    }
    final result = await api.request(
      parts,
      _object({
        'readings': _list(_object({'id': _int, 'token': _str})),
      }),
      const {
        'readings': [
          {'id': 8, 'token': '5,_'},
        ],
      },
    );
    final answers = result['readings'];
    if (answers is! List) throw const FormatException('局部复读未返回结果，可重试本页');
    final readings = <int, String>{};
    for (final answer in answers) {
      if (answer is Map &&
          ids.contains(answer['id']) &&
          answer['token'] is String) {
        readings[answer['id'] as int] = (answer['token'] as String).trim();
      }
    }
    for (final id in ids) {
      final first = toVerify[id]!,
          zoom = readings[id],
          original = tokens[id].group(0)!;
      if (zoom == null || zoom.isEmpty) {
        alternatives[id] = first;
        incompleteZooms++;
        continue;
      }
      if (_sameNote(zoom, original)) continue;
      // Only a reproducible counter-reading challenges a pixel-checked note.
      // A one-off proposal is still visible and editable in the full score.
      alternatives[id] = first;
      if (_sameNote(zoom, first)) flags[id] = '整行与局部放大均读到同一备选，请对照原谱';
    }
  }
  final noteCount = tokens.length;
  final status = StringBuffer(
    incompleteRows.isEmpty
        ? '$service 已逐行复核 $noteCount 个音符与休止'
        : '$service 已复核 ${bands.length - incompleteRows.length} / ${bands.length} 行，第 ${incompleteRows.join('、')} 行缺少完整返回，沿用本地读法',
  );
  if (incompleteZooms > 0) {
    status.write('，其中 $incompleteZooms 处缺少局部回读，已保留为单次建议');
  }
  var text = local.text;
  for (final id in fixes.keys.toList()..sort((a, b) => b.compareTo(a))) {
    text = text.replaceRange(tokens[id].start, tokens[id].end, fixes[id]!);
  }
  return ScoreDraft(
    text,
    status.toString(),
    local.noteBounds,
    local.aspectRatio,
    flags,
    local.tonic ?? printedKey ?? inheritedKey,
    alternatives,
    local.pixelChecked,
    local.arcs,
    local.rests,
  );
}

typedef ClipReading = ({List<SongNote> notes, List<double> downbeats});
Future<ClipReading> reviewAudioClip({
  required String apiKey,
  required Uint8List wave,
  required Measure bar,
  required double seconds,
  CloudProvider provider = CloudProvider.gemini,
  CloudReviewPermit? permit,
  List<double> beats = const [],
  List<double> downbeats = const [],
}) async {
  permit?.check();
  final api = CloudClient(provider, apiKey, permit: permit);
  if (apiKey.trim().isEmpty) {
    throw FormatException('请先在设置中填写 ${provider.label} API 密钥');
  }
  final candidates = bar.notes
      .where((n) => n.start < bar.start + seconds && n.end > bar.start)
      .toList();
  if (provider == CloudProvider.deepseek) {
    return _reviewSpectrum(
      api,
      wave,
      bar,
      seconds,
      candidates,
      beats,
      downbeats,
    );
  }
  final prompt =
      'Listen closely to the attached real recording and revise the local transcription for this excerpt. Return all audible pitched note events, ignore drums, remove source-separation leakage and harmonic duplicates. Track indices 0 voice, 1 bass, 2 piano, 3 other instruments, 4 guitar. Use concert MIDI (A4=69), onset and offset in seconds relative to clip start, within 0..$seconds, confidence 0..1. Local candidates [track,start,end,MIDI,confidence]: ${jsonEncode([
        for (final n in candidates.take(240)) [n.track, (n.start - bar.start).clamp(0, seconds), (n.end - bar.start).clamp(0, seconds), n.key, n.strength],
      ])}';
  final result = await api.request(
    [
      CloudPart.text(
        '$prompt Also return the downbeat times in seconds relative to this clip. Leave downbeats empty if ambiguous.',
      ),
      CloudPart.media('audio/wav', wave),
    ],
    _object({
      'notes': _list(
        _object({
          'track': _int,
          'on': _num,
          'off': _num,
          'midi': _int,
          'confidence': _num,
        }),
      ),
      'downbeats': _list(_num),
    }),
    const {
      'notes': [
        {'track': 0, 'on': 0, 'off': 1, 'midi': 69, 'confidence': 0.8},
      ],
      'downbeats': [0],
    },
  );
  if (result['notes'] is! List || result['downbeats'] is! List) {
    throw const FormatException('云端返回的音符或首拍缺失');
  }
  final notes = <SongNote>[];
  for (final n in result['notes'] as List) {
    if (n is! Map) throw const FormatException('云端音符格式有误');
    final t = n['track'],
        on = n['on'],
        off = n['off'],
        m = n['midi'],
        c = n['confidence'];
    if (t is! int ||
        t < 0 ||
        t > 4 ||
        m is! int ||
        m < 21 ||
        m > 108 ||
        on is! num ||
        off is! num ||
        !on.isFinite ||
        !off.isFinite ||
        on < 0 ||
        off <= on ||
        off > seconds + .025 ||
        c is! num ||
        !c.isFinite ||
        c < 0 ||
        c > 1) {
      throw const FormatException('云端返回的音符或时刻超出此片段');
    }
    final start = bar.start + on,
        end = bar.start + math.min(seconds, off.toDouble());
    SongNote? match;
    var bestOverlap = .5;
    for (final candidate in candidates) {
      if (candidate.track != t || candidate.key != m) {
        continue;
      }
      final overlap =
          (math.min(end, candidate.end) - math.max(start, candidate.start)) /
          (math.max(end, candidate.end) - math.min(start, candidate.start));
      if (overlap > bestOverlap) {
        bestOverlap = overlap;
        match = candidate;
      }
    }
    final contour =
        match?.trace.where((p) => p.$1 >= start && p.$1 <= end).toList() ??
        <(double, double)>[];
    notes.add(
      SongNote(
        t,
        start,
        end,
        m,
        match?.meanMidi ?? m.toDouble(),
        c.toDouble(),
        contour.isEmpty
            ? [(start, m.toDouble()), (end, m.toDouble())]
            : contour,
      ),
    );
  }
  final db = <double>[];
  for (final v in (result['downbeats'] as List)) {
    if (v is! num ||
        v < 0 ||
        v >= seconds ||
        (db.isNotEmpty && bar.start + v <= db.last)) {
      throw const FormatException('云端返回的首拍时刻超出片段或顺序异常');
    }
    db.add(bar.start + v);
  }
  notes.sort((a, b) => a.start.compareTo(b.start));
  return (notes: notes, downbeats: db);
}

Future<ClipReading> _reviewSpectrum(
  CloudClient client,
  Uint8List wave,
  Measure bar,
  double seconds,
  List<SongNote> candidates,
  List<double> allBeats,
  List<double> allDownbeats,
) async {
  final start = bar.start, end = start + seconds;
  final originalDownbeats = allDownbeats
      .where((t) => t >= start && t < end)
      .toSet();
  final beats = {
    ...allBeats.where((t) => t >= start && t < end),
    ...originalDownbeats,
  }.toList()..sort();
  double decimal(double value) => (value * 1000).round() / 1000;
  final evidence = {
    'duration': decimal(seconds),
    'beatSeconds': [for (final t in beats) decimal(t - start)],
    'localDownbeatIndices': [
      for (var i = 0; i < beats.length; i++)
        if (originalDownbeats.contains(beats[i])) i,
    ],
    'candidates': [
      for (var i = 0; i < candidates.length; i++)
        [
          i,
          candidates[i].track,
          decimal((candidates[i].start - start).clamp(0, seconds)),
          decimal((candidates[i].end - start).clamp(0, seconds)),
          candidates[i].key,
          decimal(candidates[i].meanMidi),
          decimal(candidates[i].strength),
        ],
    ],
  };
  final result = await client.request(
    [
      CloudPart.text(
        'Review existing local transcription candidates using the attached log-frequency spectrogram of the actual mixed recording. It shows relative spectral power, brighter is stronger, left to right in seconds, vertical axis MIDI and Hz (A4=69=440Hz). It is a mixture; instrument labels come from the on-device stem separator. Each candidate is [id,track,on,off,MIDI,mean MIDI,local strength]. Track IDs 0 voice, 1 bass, 2 piano, 3 other, 4 guitar. Report only well-supported changes: use the same candidate id and a revised concert MIDI for a pitch correction, or midi=0 to remove clear duplicate leakage. Preserve uncertain candidates, timings and instruments. Never add notes. For downbeatIndices, report the indices of supported downbeats in beatSeconds in order; an empty list keeps measured downbeats. Use empty edits when evidence is inconclusive. Local data: ${jsonEncode(evidence)}',
      ),
      CloudPart.media('image/png', await clipSpectrumPng(wave)),
    ],
    _object({
      'edits': _list(_object({'id': _int, 'midi': _int})),
      'downbeatIndices': _list(_int),
    }),
    const {
      'edits': [
        {'id': 0, 'midi': 69},
      ],
      'downbeatIndices': [0],
    },
  );
  final edits = result['edits'], indices = result['downbeatIndices'];
  if (edits is! List || indices is! List) {
    throw const FormatException('DeepSeek 返回的校订项目不完整，已保留本地结果');
  }
  final revisions = <int, int>{};
  for (final e in edits) {
    final id = e is Map ? e['id'] : null, midi = e is Map ? e['midi'] : null;
    if (id is! int ||
        id < 0 ||
        id >= candidates.length ||
        revisions.containsKey(id) ||
        midi is! int ||
        (midi != 0 && (midi < 21 || midi > 108))) {
      throw const FormatException('DeepSeek 返回了无效或重复的音符编号或音高，已保留本地结果');
    }
    revisions[id] = midi;
  }
  final down = <double>[];
  for (final i in indices) {
    if (i is! int ||
        i < 0 ||
        i >= beats.length ||
        (down.isNotEmpty && beats[i] <= down.last)) {
      throw const FormatException('DeepSeek 返回的首拍与本地拍点不符，已保留本地结果');
    }
    down.add(beats[i]);
  }
  final notes = <SongNote>[];
  for (var i = 0; i < candidates.length; i++) {
    final n = candidates[i], key = revisions[i] ?? n.key;
    if (key == 0) continue;
    final shift = key - n.key,
        on = math.max(start, n.start),
        off = math.min(end, n.end);
    final trace = [
      for (final p in n.trace)
        if (p.$1 >= on && p.$1 <= off) (p.$1, p.$2 + shift),
    ];
    notes.add(
      SongNote(n.track, on, off, key, n.meanMidi + shift, n.strength, trace),
    );
  }
  notes.sort((a, b) => a.start.compareTo(b.start));
  return (
    notes: notes,
    downbeats: down.isNotEmpty ? down : (originalDownbeats.toList()..sort()),
  );
}
