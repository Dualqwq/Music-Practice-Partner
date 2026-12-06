import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/print_source.dart';
import 'package:xianyin/score/print_writer.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/score_print_layout.dart';
import 'engraving_fonts.dart';

// Set XIAN_ENGRAVING_PROOFS to an output folder. Rerendering can reuse the
// books from a completed recognition run with XIAN_PROOFS_REPRINT=1.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dest = Platform.environment['XIAN_ENGRAVING_PROOFS'];
  for (var n = 1; n <= 6; n++) {
    test(
      '实拍样谱 test$n 识读、核对连线并通过打印器输出',
      () async {
        final dir = await Directory(dest!).create(recursive: true);
        final file = File('test$n.jpg'),
            saved = File('${dir.path}/test$n.xianpu.txt');
        if (Platform.environment['XIAN_PROOFS_REPRINT'] != '1') {
          final draft = await readScoreImage(file.absolute.path);
          final starts = draft.arcs.map((a) => a.first).toSet();
          expect(draft.arcs.where((a) => starts.contains(a.last)), isEmpty);
          if (n == 3) {
            // Hand-checked against the printed curves (not the pencil
            // annotations) in the first measure of the supplied photograph.
            expect(
              draft.arcs
                  .where((a) => a.first < 12)
                  .map((a) => (a.first, a.last)),
              [(0, 2), (3, 5), (6, 8), (9, 11)],
            );
          }
          final sheet = ScoreSheet(
            ImportedFile(file.absolute.path, file.path),
            draft,
          );
          final book = ScoreBook(
            [sheet],
            tonic: 62,
            bpm: 120,
            legacyDots: false,
          );
          await saved.writeAsString(book.encode());
          final report = {
            'events': draft.noteBounds.length,
            'boxes': [
              for (final b in draft.noteBounds)
                [b.left, b.top, b.right, b.bottom],
            ],
            'arcs': [
              for (final a in draft.arcs) [a.first, a.last, a.kind.name],
            ],
            'rests': [
              for (final r in draft.rests) [r.first, r.count],
            ],
          };
          await File(
            '${dir.path}/test$n.json',
          ).writeAsString(jsonEncode(report));
        }
        await loadEngravingFonts();
        final book = ScoreBook.decode(await saved.readAsString())!;
        final following = File('${dir.path}/test${n + 1}.xianpu.txt');
        final pages = [
          if (n.isEven)
            ...ScoreBook.decode(
              await File('${dir.path}/test${n - 1}.xianpu.txt').readAsString(),
            )!.pages,
          ...book.pages,
          if (n.isOdd && await following.exists())
            ...ScoreBook.decode(await following.readAsString())!.pages,
        ];
        final piece = ScoreBook(
          pages,
          tonic: book.tonic,
          bpm: book.bpm,
          legacyDots: book.legacyDots,
          display: n > 2 ? ScoreDisplay.staff : ScoreDisplay.numbered,
        );
        final plan = ScorePrintPlan.arrange(
          PrintSource.capture(piece, n == 3 || n == 4 ? '小叮噹' : '无畏'),
          [n.isOdd ? 0 : 1],
          ScorePrintOptions(
            notation: n > 2 ? ScoreDisplay.staff : ScoreDisplay.numbered,
          ),
        );
        if (n.isEven) {
          await File(
            '${dir.path}/test${n - 1}-$n.xianpu.txt',
          ).writeAsString(piece.encode());
        }
        final rows = [
          for (final page in plan.pages)
            for (final row in page.rows)
              {
                'page': page.index,
                'bar': row.system.line.notes.first.glyph.mark.measure,
                'first': row.system.line.notes.first.glyph.mark.event,
                'last': row.system.line.notes.last.glyph.mark.event,
                'events': [
                  for (final p in row.system.line.notes) p.glyph.mark.event,
                ],
                'y': (row.y + row.system.line.y * row.scale) / page.size.height,
                'x': [
                  for (final p in row.system.line.notes)
                    (plan.margin + p.x * row.scale) / page.size.width,
                ],
              },
        ];
        await File(
          '${dir.path}/test$n-layout.json',
        ).writeAsString(jsonEncode(rows));
        final job = await dir.createTemp('print-');
        try {
          final pdf = await writeScorePrint(plan, job);
          await pdf.copy('${dir.path}/test$n.pdf');
        } finally {
          await job.delete(recursive: true);
        }
      },
      timeout: const Timeout(Duration(minutes: 8)),
      skip: dest == null,
    );
  }
}
