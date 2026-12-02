import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/reader.dart';

import 'staff_photo_test.dart' show edits, events;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final directory = Directory('.work/public-staff');
  final manifest = File('${directory.path}/manifest.json');
  if (!manifest.existsSync()) {
    test(
      '公开谱图逐张盲测',
      () {},
      skip: '运行 python tool/fetch_staff_benchmark.py 下载固定图集',
    );
    return;
  }
  final selection = jsonDecode(manifest.readAsStringSync()) as Map;
  final samples = selection['samples'] as List;
  test('使用已锁定的完整公开图集', () {
    expect(selection['seed'], 'xianzhun-omr-20261127/');
    expect(samples.map((e) => e['image']).toSet(), hasLength(10));
  });
  for (final sample in samples) {
    final id = sample['id'] as String;
    test('${sample['name']} 原图逐小节超过 95%', () async {
      final draft = await readScoreImage(
        File('${directory.path}/$id.png').absolute.path,
      );
      expect(draft.staff, isNotNull);
      final actual = events(Score.parse(draft.text, allowUnknown: true));
      final key = File('${directory.path}/$id.json');
      final reference = (jsonDecode(key.readAsStringSync()) as List)
          .map((m) => (m as List).cast<String>())
          .toList();
      var errors = 0;
      final discrepancies = <String, Object>{};
      for (var i = 0; i < actual.length || i < reference.length; i++) {
        final a = i < actual.length ? actual[i] : <String>[];
        final b = i < reference.length ? reference[i] : <String>[];
        final distance = edits(a, b);
        errors += distance;
        if (distance > 0) {
          discrepancies['${i + 1}'] = {
            'actual': a,
            'reference': b,
            'edits': distance,
          };
        }
      }
      final count = reference.expand((m) => m).length;
      final accuracy = 1 - errors / count;
      File('${directory.path}/$id-result.json').writeAsStringSync(
        jsonEncode({
          'name': sample['name'],
          'bars': actual.length,
          'expectedBars': reference.length,
          'count': count,
          'edits': errors,
          'accuracy': accuracy,
          'discrepancies': discrepancies,
          'events': actual,
        }),
      );
      // ignore: avoid_print
      print(
        '$id · ${sample['name']} · ${actual.length}/${reference.length} 小节 · $count 事件 · $errors 错 · ${(accuracy * 100).toStringAsFixed(2)}%',
      );
      expect(actual.length, reference.length);
      expect(accuracy, greaterThan(.95), reason: discrepancies.keys.join(', '));
    }, timeout: const Timeout(Duration(minutes: 8)));
  }
}
