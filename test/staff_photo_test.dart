import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/reader.dart';

List<List<String>> events(Score score) => [
  for (final m in score.measures)
    () {
      var onset = 0;
      return [
        for (final n in score.notes.sublist(m.first, m.end))
          () {
            final ticks = (960 * n.beats).round();
            final pitch = n.notation?.startsWith('?') == true
                ? '?'
                : (n.staff ?? const StaffSignature()).spell(n).join('+');
            final grace =
                n.ornament?.before.map((g) => g.spelling).join(' ') ?? '';
            final value =
                '$onset/${grace.isEmpty ? '' : '{$grace}'}$pitch/$ticks';
            onset += ticks;
            return value;
          }(),
      ];
    }(),
];
int edits(List<String> a, List<String> b) {
  var d = List.generate(b.length + 1, (i) => i);
  for (var i = 0; i < a.length; i++) {
    final n = [i + 1];
    for (var j = 0; j < b.length; j++) {
      final options = [n.last + 1, d[j + 1] + 1, d[j] + (a[i] == b[j] ? 0 : 1)]
        ..sort();
      n.add(options.first);
    }
    d = n;
  }
  return d.last;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (page, firstBar, fifths) in [
    (3, 1, 2),
    (4, 42, 2),
    (5, 1, 1),
    (6, 63, 1),
  ]) {
    test(
      '第 $page 张实拍五线谱逐小节超过 95%',
      () async {
        final draft = await readScoreImage(File('test$page.jpg').absolute.path);
        final reference = Score.parse(
          await File('test/reference/test$page-staff.txt').readAsString(),
        );
        final recognized = Score.parse(draft.text, allowUnknown: true);
        final expected = events(reference);
        final actual = events(recognized);
        final count = expected.expand((v) => v).length;
        var errors = 0;
        final mismatches = <String>[];
        for (var i = 0; i < expected.length || i < actual.length; i++) {
          final a = i < actual.length ? actual[i] : <String>[],
              b = i < expected.length ? expected[i] : <String>[];
          final distance = edits(a, b);
          errors += distance;
          if (distance > 0) {
            mismatches.add('${i + firstBar} ($distance) $a / $b');
          }
        }
        final value = 1 - errors / count;
        // ignore: avoid_print
        print(
          'test$page.jpg · ${actual.length}/${expected.length} 小节 · $count 个事件 · $errors 处编辑差错 · ${(value * 100).toStringAsFixed(2)}% · 待核 ${draft.review.length}',
        );
        expect(draft.noteBounds, hasLength(actual.expand((v) => v).length));
        expect(draft.staff?.fifths, fifths);
        expect(draft.staff?.clef, StaffClef.treble);
        expect(actual, hasLength(expected.length));
        expect(value, greaterThan(.95), reason: mismatches.join('\n'));
      },
      skip: !File('test$page.jpg').existsSync(),
      timeout: const Timeout(Duration(minutes: 6)),
    );
  }
}
