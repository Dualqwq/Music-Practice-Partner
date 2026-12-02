import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_page.dart';
import 'package:xianyin/ui/score_range.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('三拍子的八小节与十六小节休止从独立排版谱图中读出', () async {
    final draft = await readScoreImage('test/rest_counts.png');
    expect(draft.rests.map((r) => r.count), [8, 16], reason: draft.text);
    final score = Score.parse(draft.text);
    for (final run in draft.rests) {
      final notes = score.notes.skip(run.first).take(run.count);
      expect(notes.map((n) => n.midi), everyElement(isNull));
      expect(notes.map((n) => n.beats), everyElement(3));
    }
  });
  test('延音跨栏可从小节中途开始或结束，休止栏按原时值播放', () {
    final s = Score.parse('1 | - - | - 2_ 3_ | 0 -', keepMarks: true);
    final bars = (start: 1, end: 2);
    expect(s.eventsForBars(bars), (start: 0, end: 1));
    final excerpt = s.excerpt(s.eventsForBars(bars), bars: bars);
    expect(excerpt.notes.single.midi, 62);
    expect(excerpt.beats, 2);
    expect(renderWave(excerpt, 100, Timbre.sine).length, 44 + 2 * 28800);
    final third = (start: 2, end: 3);
    expect(
      s.excerpt(s.eventsForBars(third), bars: third).notes.map((n) => n.beats),
      [1, .5, .5],
    );
    expect(
      s
          .excerpt(
            s.eventsForBars((start: 3, end: 4)),
            bars: (start: 3, end: 4),
          )
          .notes
          .single
          .midi,
      isNull,
    );
  });

  test('谱本末尾按全谱小节和音序存储跨页连线，文字编辑后重定位，兼容第一版', () {
    final a = ScoreSheet.fromText('前页', '1 2 | - |');
    final b = ScoreSheet.fromText('后页', '1. 3 | 0:4 | 0:4 |');
    a.link(1, b, 0, ArcKind.slur);
    b.rest(2, 3);
    final book = ScoreBook(
      [a, b],
      tonic: 62,
      bpm: 80,
      legacyDots: false,
      measureRange: (start: 1, end: 3),
    );
    Map data(String src) => jsonDecode(src.substring(src.indexOf('\n') + 1));
    final raw = book.encode(), obj = data(raw);
    expect(obj.keys.last, 'arcs');
    expect(obj['arcs'], [
      {
        'kind': 'slur',
        'start': {'measure': 1, 'note': 2},
        'end': {'measure': 3, 'note': 1},
      },
    ]);
    expect(obj['multiRests'], [
      {'firstMeasure': 4, 'count': 2},
    ]);
    expect(ScoreBook.decode(raw)!.encode(), raw);
    expect(
      ScoreBook.decode(
        'XIANZHUN-SCORE/1\n{"tonic":62,"bpm":83,"pages":[{"name":"旧谱","text":"1 2"}]}',
      )!.pages.single.text,
      '1 2',
    );
    final reopened = ScoreBook.decode(raw)!;
    reopened.pages.first.edit('0 | 1 2 | - |');
    final moved = data(reopened.encode());
    expect(moved['arcs'][0]['start'], {'measure': 2, 'note': 2});
    expect(moved['arcs'][0]['end'], {'measure': 4, 'note': 1});
    reopened.pages.first.edit('0 | 1 | - |');
    expect(data(reopened.encode())['arcs'], isEmpty);
    reopened.pages.last.edit('1. 3 | 0:4 | 5:4 |');
    expect(reopened.pages.last.rests, isEmpty);
    final merging = ScoreSheet.fromText('编辑', '1 2 3 4')
      ..link(0, b, 0, ArcKind.slur)
      ..link(1, b, 0, ArcKind.slur);
    merging.edit('5 3 4');
    expect(merging.arcs, isEmpty);
    obj['arcs'][0]['end']['note'] = 999;
    expect(
      () => ScoreBook.decode('${ScoreBook.header}\n${jsonEncode(obj)}'),
      throwsFormatException,
    );
  });

  test('谱面换行延续弧线，连音边界连续发声，音高冲突的延音等待核准', () async {
    const text = '1=A 1 |\n1';
    final base = Score.parse(text, keepMarks: true);
    final score = Score(
      base.notes,
      tonic: base.tonic,
      marks: base.marks,
      measures: base.measures,
      arcs: const [ScoreArc(0, 1, ArcKind.tie)],
    );
    final rows = JianpuLayout.arrange(score, text, 380).lines;
    expect(rows.length, 2);
    expect(rows.every((r) => r.arcs.length == 1), true);
    // Compare the same engraved row with and without its slur. Only pixels
    // above both high-octave dots should change.
    const written = '1. 2.';
    final high = Score.parse(written, keepMarks: true);
    final highRow = JianpuLayout.arrange(
      Score(
        high.notes,
        marks: high.marks,
        measures: high.measures,
        arcs: const [ScoreArc(0, 1, ArcKind.slur)],
      ),
      written,
      210,
    ).lines.single;
    Future<ByteData> paint(JianpuLine row) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
      JianpuLinePainter(
        row,
        const TextSelection.collapsed(offset: -1),
        null,
        null,
      ).paint(canvas, Size(210, row.height));
      final picture = recorder.endRecording();
      final image = await picture.toImage(210, row.height.ceil());
      try {
        return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    final ink = await paint(highRow);
    final plain = await paint(
      JianpuLine(highRow.notes, highRow.y, highRow.height),
    );
    var changed = 0;
    for (var offset = 0; offset < ink.lengthInBytes; offset += 4) {
      if (ink.getUint8(offset) == plain.getUint8(offset)) continue;
      changed++;
      expect(
        offset ~/ 4 ~/ 210,
        lessThan(JianpuLinePainter.upperY(highRow.y, 0) - 2),
      );
    }
    expect(changed, greaterThan(12));
    final ordinary = ByteData.sublistView(renderWave(base, 120, Timbre.sine));
    final tied = ByteData.sublistView(renderWave(score, 120, Timbre.sine));
    expect(ordinary.lengthInBytes, tied.lengthInBytes);
    final nearBoundary = 44 + (12000 + 10) * 2;
    expect(tied.getInt16(nearBoundary, Endian.little).abs(), greaterThan(9000));
    expect(
      ordinary.getInt16(nearBoundary, Endian.little).abs(),
      lessThan(2000),
    );
    final different = Score.parse('1 2');
    expect(
      renderWave(
        Score(different.notes, arcs: const [ScoreArc(0, 1, ArcKind.tie)]),
        120,
        Timbre.sine,
      ),
      renderWave(different, 120, Timbre.sine),
    );
  });

  testWidgets('选段开关同步拖选、小节对话框、BPM 时长及导出文件', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? output;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScorePage(
            saveBook: (s) async {
              output = s;
              return '谱本.txt';
            },
          ),
        ),
      ),
    );
    final field = find.byKey(const ValueKey('score-editor'));
    await tester.enterText(field, '1 | - - | - 2_ 3_ | 0 -');
    final toggle = find.byKey(const ValueKey('measure-selection')),
        strip = find.byKey(const ValueKey('score-range-strip'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    var picker = tester.widget<ScoreRangePicker>(find.byType(ScoreRangePicker));
    expect(picker.measureRange, (start: 0, end: 4));
    await tester.ensureVisible(strip);
    final rect = tester.getRect(strip);
    await tester.tapAt(
      Offset(rect.left + 18 + (rect.width - 36) * .375, rect.center.dy),
    );
    await tester.pumpAndSettle();
    picker = tester.widget<ScoreRangePicker>(find.byType(ScoreRangePicker));
    expect(picker.measureRange, (start: 1, end: 2));
    expect(find.textContaining('第 2–2 小节  ·  2 拍'), findsOneWidget);
    final endpoint = find.byKey(const ValueKey('end-note-symbol'));
    await tester.ensureVisible(endpoint);
    await tester.tap(endpoint);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('第 3 小节'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('第 2–3 小节  ·  4 拍'), findsOneWidget);
    final save = find.text('导出整本乐谱');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(ScoreBook.decode(output!)!.measureRange, (start: 1, end: 3));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ScoreRangePicker>(find.byType(ScoreRangePicker))
          .measureRange,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
}
