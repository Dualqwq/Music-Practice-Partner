import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/library.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_page.dart';
import 'package:xianyin/ui/score_range.dart';

void main() {
  test('分页文本往返保留校对、调号、选段和原文，损坏的谱本会被拒绝', () {
    final photo = ScoreSheet(
      const ImportedFile('private/image.jpg', '第一页.jpg'),
      const ScoreDraft(
        'b7,__ ?',
        '',
        [Rect.zero, Rect.zero],
        1,
        {1: '核准此音'},
        'G',
        {1: '#4.'},
      ),
    );
    photo.notes.first.confirmed = true;
    final page = ScoreSheet.fromText('第二页："副歌"\n续', '♮4\\_ 0 |\r\n#1. 2__ |')
      ..manualTonic = 63;
    final original = ScoreBook(
      [photo, page],
      tonic: 62,
      bpm: 137,
      legacyDots: false,
      range: (start: 1, end: 4),
    );
    final encoded = original.encode();
    expect(encoded, isNot(contains('private/')));
    final copy = ScoreBook.decode('\uFEFF${encoded.replaceAll('\n', '\r\n')}')!;
    expect(copy.encode(), encoded);
    expect(copy.pages.first.file, isNull);
    expect(copy.pages.first.pending, 1);
    expect(copy.pages.first.notes.first.confirmed, isTrue);
    expect(ScoreBook.decode('1 2 3 5'), isNull);
    for (final invalid in [
      encoded.replaceFirst(ScoreBook.header, 'XIANZHUN-SCORE/9'),
      encoded.replaceFirst('137', '-8'),
      '${ScoreBook.header}\n{',
    ]) {
      expect(() => ScoreBook.decode(invalid), throwsFormatException);
    }
  });

  testWidgets(
    '两张实拍识别结果经一个文件重开后保留两页、待核和可编辑的逐页手写谱',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('xianzhun-book-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/两页.xianpu.txt');
      late String exported;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScorePage(
              library: ScoreLibrary(root: Directory('${dir.path}/谱库')),
              cloudEnabled: true,
              pickImages: () async => [
                for (final name in ['test1.jpg', 'test2.jpg'])
                  ImportedFile(File(name).absolute.path, name),
              ],
              pickText: () async => ImportedFile(file.path, '两页.xianpu.txt'),
              saveBook: (text) async {
                exported = text;
                await file.writeAsString(text);
                return file.path;
              },
            ),
          ),
        ),
      );
      Future<void> action(String name) async {
        final button = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, name),
        );
        await tester.runAsync(() async {
          final dynamic invoke = button.onPressed;
          await invoke();
        });
        await tester.pumpAndSettle();
      }

      await action('导入谱图');
      await action('导出整本乐谱');
      final saved = ScoreBook.decode(exported)!;
      expect(saved.pages.map((p) => p.name), ['test1.jpg', 'test2.jpg']);
      expect(
        saved.pages.every((p) => p.notes.length > 100 && p.pending > 0),
        isTrue,
      );
      expect(saved.pages.first.file, isNull);
      await action('导入文字');
      expect(find.text('Gemini 复核本页'), findsNothing);
      expect(find.text('第 1 / 2 页').first, findsOneWidget);
      await tester.ensureVisible(find.text('第 1 / 2 页').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('第 1 / 2 页').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('第 2 / 2 页').last);
      await tester.pumpAndSettle();
      final editor = tester.widget<TextField>(
        find.byKey(const ValueKey('score-editor')),
      );
      expect(editor.controller!.text, saved.pages[1].text);
      final rendered = tester.widget<JianpuEditor>(find.byType(JianpuEditor));
      expect(rendered.score.tonic, 67);
      expect(rendered.score.arcs, hasLength(15));
      final combined = tester
          .widget<ScoreRangePicker>(find.byType(ScoreRangePicker))
          .score;
      expect(combined.arcs, hasLength(33));
      expect(combined.measures, hasLength(122));
      expect(find.textContaining('15 条连线 · 2 组多小节休止'), findsOneWidget);
      expect(rendered.score.notes.length, greaterThan(300));
      expect(
        rendered.score.notes.length,
        lessThan(
          tester
              .widget<ScoreRangePicker>(find.byType(ScoreRangePicker))
              .score
              .notes
              .length,
        ),
      );
      await tester.runAsync(() => file.writeAsString('XIANZHUN-SCORE/99\n{}'));
      await action('导入文字');
      expect(editor.controller!.text, saved.pages[1].text);
      final tied = ScoreBook(
        [
          ScoreSheet.fromText('上页', '1=D ♮4 | - - - - |'),
          ScoreSheet.fromText('下页', '1=A 1.__ 0'),
        ],
        tonic: 62,
        bpm: 96,
        legacyDots: false,
        range: (start: 0, end: 2),
      );
      await tester.runAsync(() => file.writeAsString(tied.encode()));
      await action('导入文字');
      final practice = tester.widget<ScoreRangePicker>(
        find.byType(ScoreRangePicker),
      );
      expect(practice.score.notes.map((n) => n.measure), [1, 3, 3]);
      expect(practice.range, (start: 0, end: 2));
      expect(practice.score.notes[1].head!.tonic, 69);
      expect(
        tester
            .widget<TextField>(
              find.byWidgetPredicate(
                (w) => w is TextField && w.decoration?.suffixText == 'BPM',
              ),
            )
            .controller!
            .text,
        '96',
      );
      expect(tester.takeException(), isNull);
    },
    skip: !File('test1.jpg').existsSync() || !File('test2.jpg').existsSync(),
  );
}
