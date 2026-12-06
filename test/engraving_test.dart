import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/score/print_source.dart';
import 'package:xianyin/ui/jianpu_score.dart';
import 'package:xianyin/ui/score_print_layout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('多视图五线谱识读不会让不同连线首尾落在同一个音上', () {
    final sequence = [
      ['clef_G2'],
      for (final (i, tag) in [
        'slurStart',
        '',
        'slurStop_slurStart',
        '',
        'slurStop',
      ].indexed)
        [
          'note_8',
          ['C5', 'B4', 'A4', 'G4', 'F4'][i],
          '',
          tag,
          '',
          .2 + i * .12,
          .98,
        ],
    ];
    final draft = decodeStaffReads(
      [
        {
          'reads': [sequence, sequence, sequence],
          'bars': [],
          'mid': [.5, .5],
          'gap': .01,
          'left': .1,
          'right': .9,
        },
      ],
      1000,
      1400,
    )!;
    expect(draft.arcs, isNotEmpty);
    final starts = draft.arcs.map((a) => a.first).toSet();
    expect(draft.arcs.where((a) => starts.contains(a.last)), isEmpty);
  });

  test('印刷五线谱相邻同音延长，不同音保留为连弓线', () {
    final scan = [
      ['clef_G2'],
      for (final (i, p) in ['D5', 'D5', 'E5', 'F5'].indexed)
        [
          'note_4',
          p,
          '',
          i.isEven ? 'slurStart' : 'slurStop',
          '',
          .15 + .2 * i,
          1.0,
        ],
    ];
    final page = decodeStaffReads(
      [
        {
          'reads': [scan],
          'bars': [],
          'mid': [.5, .5],
          'gap': .01,
          'left': .1,
          'right': .9,
        },
      ],
      1000,
      1400,
    )!;
    expect(page.arcs.map((a) => a.kind), [ArcKind.tie, ArcKind.slur]);
  });

  test('上行三连音的连线从符头下方起落，修改器和打印共用此位置', () async {
    const text = 'A4:1/3 B4:1/3 C#5:1/3 |';
    final parsed = Score.parse(
      text,
      keepMarks: true,
      staff: const StaffSignature(fifths: 2),
    );
    final score = Score(
      parsed.notes,
      marks: parsed.marks,
      arcs: const [ScoreArc(0, 2, ArcKind.slur)],
    );
    for (final print in [false, true]) {
      final line = JianpuLayout.arrange(
        score,
        text,
        410,
        staffMode: true,
        reflow: print,
      ).lines.single;
      final without = JianpuLine(line.notes, line.y, line.height);
      Future<List<int>> pixels(JianpuLine row) async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        JianpuLinePainter(
          row,
          const TextSelection.collapsed(offset: -1),
          null,
          null,
        ).paint(canvas, Size(410, line.height));
        final picture = recorder.endRecording();
        final image = await picture.toImage(410, line.height.ceil());
        final data = await image.toByteData();
        final result = data!.buffer.asUint8List().toList();
        image.dispose();
        picture.dispose();
        return result;
      }

      final withArc = await pixels(line), noArc = await pixels(without);
      final head = line.notes.first;
      final anchorY = line.staffY(head.glyph.positions.first);
      final rows = <int>[];
      for (var x = head.x.floor(); x <= head.x.ceil() + 10; x++) {
        for (var y = 0; y < line.height.floor(); y++) {
          final alpha = 4 * (y * 410 + x) + 3;
          if (withArc[alpha] - noArc[alpha] > 18) rows.add(y);
        }
      }
      expect(rows, isNotEmpty);
      expect(rows.reduce((a, b) => a < b ? a : b), greaterThan(anchorY + 1));
      expect(rows.reduce((a, b) => a > b ? a : b), lessThan(anchorY + 18));
    }
  });

  test('相邻三连音随符杠换边，弧线贴符头，跨行方向连续', () {
    const text = 'D5:1/3 C#5:1/3 B4:1/3 A4:1/3 B4:1/3 C#5:1/3 |';
    final p = Score.parse(text, keepMarks: true);
    final score = Score(
      p.notes,
      marks: p.marks,
      arcs: const [ScoreArc(0, 2, ArcKind.slur), ScoreArc(3, 5, ArcKind.slur)],
    );
    for (final print in [true, false]) {
      final row = JianpuLayout.arrange(
        score,
        text,
        420,
        staffMode: true,
        reflow: print,
      ).lines.single;
      expect(row.engraving.tuplets.map((t) => t.above), [false, true]);
      expect(row.engraving.tuplets.map((t) => t.bracket), [false, false]);
      for (final (i, curve) in row.engraving.curves.indexed) {
        final group = row.engraving.tuplets[i];
        expect(curve.lift < 0, !group.above);
        expect(curve.path.getBounds().overlaps(group.bounds), isFalse);
        expect(curve.path.getBounds().top, greaterThanOrEqualTo(0));
        expect(curve.path.getBounds().bottom, lessThanOrEqualTo(row.height));
        expect(
          (curve.start.dy -
                  row.staffY(row.notes[curve.arc.first].glyph.positions.single))
              .abs(),
          inInclusiveRange(5.5, 8.1),
        );
      }
    }
    const wide = 'G5 A5 |\nD4 E4 |';
    final q = Score.parse(wide, keepMarks: true);
    final two = JianpuLayout.arrange(
      Score(
        q.notes,
        marks: q.marks,
        arcs: const [ScoreArc(0, 3, ArcKind.slur)],
      ),
      wide,
      320,
      staffMode: true,
    ).lines;
    expect(two.first.engraving.curves.single.openEnd, true);
    expect(two.last.engraving.curves.single.openStart, true);
    expect(
      two.map((r) => r.engraving.curves.single.lift.sign).toSet(),
      hasLength(1),
    );
  });

  test('四四拍连续八分音符按半小节连杠，顺阶连弓不绕到符干外', () {
    const text = 'G4 E4:1/2 F#4:1/2 G4:1/2 A4:1/2 B4:1/2 D5:1/2 |';
    final p = Score.parse(
      text,
      keepMarks: true,
      staff: const StaffSignature(fifths: 1),
    );
    final score = Score(
      p.notes,
      marks: p.marks,
      arcs: const [ScoreArc(1, 6, ArcKind.slur)],
    );
    for (final print in [true, false]) {
      final line = JianpuLayout.arrange(
        score,
        text,
        480,
        staffMode: true,
        reflow: print,
      ).lines.single;
      expect(line.engraving.beams.map((g) => g.length), [1, 2, 4]);
      expect(line.engraving.curves.single.lift, inInclusiveRange(3, 16));
    }
  });

  test('三连音中有休止时保留数字和括号，独立三连音不自动生成连线', () {
    const text = 'D4:1/3 0:1/3 F4:1/3 |';
    final p = Score.parse(text, keepMarks: true);
    for (final staff in [true, false]) {
      final row = JianpuLayout.arrange(
        p,
        text,
        380,
        staffMode: staff,
      ).lines.single;
      expect(row.engraving.tuplets.single.bracket, true);
      expect(row.engraving.curves, isEmpty);
    }
  });

  test('识别约束保留嵌套连线和手写的相接延音，打印还原连续休止记号', () {
    final draft = const ScoreDraft('1 2 3 4 5', '').withMarks(const [
      ScoreArc(0, 4, ArcKind.slur),
      ScoreArc(1, 3, ArcKind.slur),
      ScoreArc(0, 4, ArcKind.slur),
    ], []);
    expect(draft.arcs.map((a) => (a.first, a.last)), [(0, 4), (1, 3)]);
    final sheet = ScoreSheet.fromText('休止', '1 1 1 | 0:4 | 0:4 | 0:4 | 2');
    sheet.link(0, sheet, 1, ArcKind.tie);
    sheet.link(1, sheet, 2, ArcKind.tie);
    sheet.rest(3, 5);
    final book = ScoreBook.decode(
      ScoreBook([sheet], tonic: 62, bpm: 80, legacyDots: false).encode(),
    )!;
    expect(book.pages.single.arcs, hasLength(2));
    for (final notation in ScoreDisplay.values) {
      final plan = ScorePrintPlan.arrange(PrintSource.capture(book, '休止'), [
        0,
      ], ScorePrintOptions(notation: notation));
      final notes = plan.pages.single.rows
          .expand((r) => r.system.line.notes)
          .toList();
      expect(notes.map((p) => p.glyph.mark.event), [0, 1, 2, 3, 6]);
      expect(notes[3].glyph.restCount, 3);
      expect(notes.last.glyph.mark.measure, 5);
    }
  });
}
