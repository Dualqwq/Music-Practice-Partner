import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/cloud.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/audio/device.dart';

({int count, int flagged, List<int> unflagged}) compare(
  List<String> truth,
  List<String> read,
  Set<int> review,
) {
  final grid = List.generate(
    truth.length + 1,
    (_) => List<int>.filled(read.length + 1, 0),
  );
  for (var i = 0; i <= truth.length; i++) {
    grid[i][0] = i;
  }
  for (var j = 0; j <= read.length; j++) {
    grid[0][j] = j;
  }
  for (var i = 1; i <= truth.length; i++) {
    for (var j = 1; j <= read.length; j++) {
      var v = grid[i - 1][j - 1] + (truth[i - 1] == read[j - 1] ? 0 : 1);
      if (grid[i - 1][j] + 1 < v) v = grid[i - 1][j] + 1;
      if (grid[i][j - 1] + 1 < v) v = grid[i][j - 1] + 1;
      grid[i][j] = v;
    }
  }
  var i = truth.length, j = read.length, flagged = 0;
  final unflagged = <int>[];
  while (i > 0 || j > 0) {
    if (i > 0 &&
        j > 0 &&
        grid[i][j] ==
            grid[i - 1][j - 1] + (truth[i - 1] == read[j - 1] ? 0 : 1)) {
      if (truth[i - 1] != read[j - 1]) {
        if (review.contains(j - 1)) {
          flagged++;
        } else {
          unflagged.add(j - 1);
        }
      }
      i--;
      j--;
    } else if (j > 0 && grid[i][j] == grid[i][j - 1] + 1) {
      if (review.contains(j - 1)) {
        flagged++;
      } else {
        unflagged.add(j - 1);
      }
      j--;
    } else {
      if (review.contains(j) || review.contains(j - 1)) {
        flagged++;
      } else {
        unflagged.add(j);
      }
      i--;
    }
  }
  return (
    count: grid.last.last,
    flagged: flagged,
    unflagged: unflagged.reversed.toList(),
  );
}

Score parsed(String text, {required int tonic}) {
  // Keep unknown events as distinct mismatches; never delete them to improve a score.
  return Score.parse(
    text.replaceAll(RegExp(r"\?['.,/_·]*"), 'C1'),
    tonic: tonic,
  );
}

List<String> events(Score s) => [
  for (final n in s.notes) '${n.midi ?? "R"}:${(n.beats * 960).round()}',
];

Set<(int, int, int?, int)> positioned(Score score) {
  final tokens = <(int, int, int?, int)>{};
  int bar = 0, tick = 0;
  for (final n in score.notes) {
    if (n.measure != bar) {
      bar = n.measure;
      tick = 0;
    }
    final length = (n.beats * 960).round();
    tokens.add((bar, tick, n.midi, length));
    tick += length;
  }
  return tokens;
}

class _OnlineBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  final mode = Platform.environment['SCORE_BENCHMARK'] ?? 'local';
  final provider = mode == 'local' ? null : CloudProvider.values.byName(mode);
  if (provider != null) _OnlineBinding();
  TestWidgetsFlutterBinding.ensureInitialized();
  var inheritedKey = 'D';
  for (final id in ['test1', 'test2']) {
    test(
      '实拍谱整页验收 $id',
      () async {
        final reference = File('test/reference/$id.txt').readAsStringSync();
        final draft = provider != null
            ? await readCloudScore(
                '$id.jpg',
                provider: provider,
                apiKey: Platform.environment[provider.keyVariable] ?? '',
                fallbackTonic: inheritedKey,
              )
            : await readScoreImage('$id.jpg');
        final out = Directory('.work/benchmark')..createSync(recursive: true);
        if (provider != null) {
          expect(
            draft.message,
            isNot(contains('缺少完整返回')),
            reason: '在线整页验收要求每行完成云端复核',
          );
        }
        File('${out.path}/$mode-$id.txt').writeAsStringSync(draft.text);
        File('${out.path}/$mode-$id-boxes.json').writeAsStringSync(
          jsonEncode({
            'key': draft.tonic,
            'notes': [
              for (final b in draft.noteBounds)
                [b.left, b.top, b.right, b.bottom],
            ],
          }),
        );
        inheritedKey = draft.tonic ?? inheritedKey;
        final expected = parsed(reference, tonic: 62),
            actual = parsed('1=$inheritedKey ${draft.text}', tonic: 62);
        final gold = events(expected), got = events(actual);
        final located = positioned(
          expected,
        ).intersection(positioned(actual)).length;
        final jointF1 = 2 * located / (gold.length + got.length);
        final check = compare(gold, got, draft.review.keys.toSet()),
            errors = check.count;
        final reviewFraction = draft.review.length / got.length;
        final truthMarks = jsonDecode(
          File('test/reference/$id-marks.json').readAsStringSync(),
        );
        final book = ScoreBook(
          [ScoreSheet(ImportedFile('$id.jpg', '$id.jpg'), draft)],
          tonic: 62,
          bpm: 120,
          legacyDots: false,
        );
        final exported = book.encode();
        final outputMarks = jsonDecode(
          exported.substring(exported.indexOf('\n') + 1),
        );
        final reopened = ScoreBook.decode(exported)!;
        expect(reopened.encode(), exported);
        String arcKey(dynamic a, String field) => [
          a['kind'],
          a['start']['measure'],
          a['start'][field],
          a['end']['measure'],
          a['end'][field],
        ].join('/');
        String restKey(dynamic r) => "${r['firstMeasure']}/${r['count']}";
        Map<String, num> exact(List<String> gold, List<String> found) {
          final remaining = List.of(gold);
          final matches = found.where((k) => remaining.remove(k)).length;
          return {
            'expected': gold.length,
            'found': found.length,
            'matched': matches,
            'precision': found.isEmpty ? 0 : matches / found.length,
            'recall': matches / gold.length,
            'f1': 2 * matches / (gold.length + found.length),
          };
        }

        final arcs = exact(
          [for (final a in truthMarks['arcs']) arcKey(a, 'event')],
          [for (final a in outputMarks['arcs']) arcKey(a, 'note')],
        );
        final rests = exact(
          [for (final r in truthMarks['multiRests']) restKey(r)],
          [for (final r in outputMarks['multiRests']) restKey(r)],
        );
        final metric = {
          'page': id,
          'engine': mode,
          'key': inheritedKey,
          'referenceEvents': gold.length,
          'recognizedEvents': got.length,
          'editErrors': errors,
          'accuracy': 1 - errors / gold.length,
          'arcExact': arcs,
          'multiRestExact': rests,
          'referenceMeasures': expected.notes.last.measure,
          'recognizedMeasures': actual.notes.last.measure,
          'correctWithMeasureAndOnset': located,
          'positionedNoteF1': jointF1,
          'reviewPositions': draft.review.length,
          'reviewFraction': reviewFraction,
          'optionalSuggestions': draft.alternatives.keys
              .where((id) => !draft.review.containsKey(id))
              .length,
          'errorsFlagged': check.flagged,
          'unflaggedIndices': check.unflagged,
        };
        File(
          '${out.path}/$mode-$id.json',
        ).writeAsStringSync(jsonEncode(metric));
        File('${out.path}/$mode-$id-review.json').writeAsStringSync(
          jsonEncode({
            for (final flag in draft.review.entries) '${flag.key}': flag.value,
          }),
        );
        // ignore: avoid_print
        print(metric);
        for (final structure in [arcs, rests]) {
          expect(
            structure['precision'],
            greaterThan(.95),
            reason: '端点和类别同时匹配，抑制误检',
          );
          expect(
            structure['recall'],
            greaterThan(.95),
            reason: '逐页完整检出连线与多小节休止',
          );
        }
        expect(1 - errors / gold.length, greaterThan(.95));
        expect(
          actual.notes.last.measure,
          expected.notes.last.measure,
          reason: '整页小节数须与原谱一致',
        );
        expect(jointF1, greaterThan(.95), reason: '同一小节、起拍、音高和时值须同时命中');
        expect(check.flagged, errors, reason: '每个差异应定位到相应音符，漏音应定位到相邻的插入位置');
        expect(
          reviewFraction,
          lessThanOrEqualTo(.05),
          reason: '逐页待核位置不超过全部识别音符和休止的 5%',
        );
      },
      skip: !File('$id.jpg').existsSync(),
      timeout: const Timeout(Duration(minutes: 20)),
    );
  }
}
