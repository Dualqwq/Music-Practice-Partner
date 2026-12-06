import 'dart:io';
import 'engraving_fonts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/print_source.dart';
import 'package:xianyin/score/print_writer.dart';
import 'package:xianyin/score/sheet.dart';
import 'package:xianyin/ui/score_print_layout.dart';

// Run with flutter test and XIAN_PRINT_EXAMPLES pointing at an output directory.
// The generated files use the application's writer, including its ZIP packaging.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final output = Platform.environment['XIAN_PRINT_EXAMPLES'];
  test(
    '导出八种可打开的样谱',
    () async {
      await loadEngravingFonts();
      final p1 = ScoreSheet.fromText('起句', '''
1=D {2}3 5_ 6_ 5 3 | 2_ 3_ 5· 6_ 3 | 1. 7_ 6_ 5 3 | 2 - 0 2 |
3_ 5_ 6__ 5__ 3_ 2 1 | 5, 6,_ 1_ 2 3 | 5~mord 6 3_ 2_ 1 | 2 - - 0 |
3 5_ 6_ 1. 7 | 6_ 5_ 3 2_ 3_ 5 | #4_ 5_ 6 5~turn 3 | 2 - 1 - |
''');
      final p2 =
          ScoreSheet.fromText('行板', '''
1=G 1_ 2_ 3_ 5_ 3_ 2_ | 1· 5,· | 2_ 3_ 5_ 6_ 5_ 3_ | 2· 0· |
3_ 5_ 6_ 1._ 7_ 6_ | 5· 3· | 2_ 3_ 5_ 2_ 1_ 7,_ | 1:3 |
5,_ 1_ 2_ 3_ 5_ 6_ | 5· 2· | 3_ 5_ 2_ 1_ 7,_ 6,_ | 5,:3 |
''')
            ..staffOverride = const StaffSignature(
              fifths: 1,
              numerator: 6,
              denominator: 8,
            );
      final p3 = ScoreSheet.fromText('尾声', '''
[D3&F#4] [=D3&G4] [A2&A4] [0&=A4] | [B2&G4]:2 [A2&F#4] [=A2&E4] | [D3&D4] [=D3&F#4]:1/3 [=D3&G4]:1/3 [=D3&A4]:1/3 [A2&B4] [=A2&A4] | [D3&F#4]:3 [0&0] |
E4 F#4_ G4_ A4 B4 | C#5:2 A4 F#4 | G4 E4 F#4 D4 | A3:3 0 |
D4 E4_ F#4_ A4 G4 | F#4:2 E4 D4 | A3 D4 E4 C#4 | [D4+F#4]:4 |
''')..staffOverride = const StaffSignature(fifths: 2);
      p1.link(0, p1, 4, ArcKind.slur);
      p1.link(9, p1, 13, ArcKind.slur);
      p2.link(0, p2, 5, ArcKind.slur);
      p3.link(10, p3, 14, ArcKind.slur);
      final book = ScoreBook(
        [p1, p2, p3],
        tonic: 62,
        bpm: 84,
        legacyDots: false,
      );
      final src = PrintSource.capture(book, '河畔晨曲');
      final dest = await Directory(output!).create(recursive: true);
      await File('${dest.path}/河畔晨曲.xianpu.txt').writeAsString(book.encode());
      PrintSource loaded(String path, String title) => PrintSource.capture(
        ScoreBook.decode(File(path).readAsStringSync())!,
        title,
      );
      final proofDir = Platform.environment['XIAN_ENGRAVING_PROOFS'];
      final recent = proofDir == null
          ? null
          : File('$proofDir/test3-4.xianpu.txt');
      final staff = loaded(
        recent != null && recent.existsSync()
            ? recent.path
            : 'dist/五线谱识读样本.xianpu.txt',
        '五线谱识读练习',
      );
      final ornaments = loaded('dist/装饰音练习.xianpu.txt', '装饰音练习');
      final cases = [
        (
          '01-简谱-原谱第1页-720px长图',
          src,
          [0],
          const ScorePrintOptions(
            format: PrintFormat.png,
            layout: PrintLayout.continuous,
            imageWidth: 720,
          ),
        ),
        (
          '02-五线谱-整谱-1600px长图',
          src,
          [0, 1, 2],
          const ScorePrintOptions(
            notation: ScoreDisplay.staff,
            format: PrintFormat.png,
            layout: PrintLayout.continuous,
          ),
        ),
        (
          '03-简谱-整谱-1080px分页图集',
          src,
          [0, 1, 2],
          const ScorePrintOptions(format: PrintFormat.png, imageWidth: 1080),
        ),
        (
          '04-五线谱-原谱第1和3页-横向分页图集',
          src,
          [0, 2],
          const ScorePrintOptions(
            notation: ScoreDisplay.staff,
            format: PrintFormat.png,
            landscape: true,
            imageWidth: 1600,
          ),
        ),
        (
          '05-简谱-整谱-A5横向分页',
          src,
          [0, 1, 2],
          const ScorePrintOptions(paper: PrintPaper.a5, landscape: true),
        ),
        (
          '06-五线谱-识读样本整谱-A4纵向分页',
          staff,
          List.generate(staff.pages.length, (i) => i),
          const ScorePrintOptions(notation: ScoreDisplay.staff),
        ),
        (
          '07-简谱-原谱第2至3页-连续长页',
          src,
          [1, 2],
          const ScorePrintOptions(layout: PrintLayout.continuous),
        ),
        (
          '08-五线谱-装饰音单页-A5宽连续长页',
          ornaments,
          [0],
          const ScorePrintOptions(
            notation: ScoreDisplay.staff,
            paper: PrintPaper.a5,
            layout: PrintLayout.continuous,
          ),
        ),
      ];
      for (final (name, source, selected, options) in cases) {
        final job = await dest.createTemp('.render-');
        try {
          final plan = ScorePrintPlan.arrange(source, selected, options);
          final file = await writeScorePrint(plan, job);
          expect(await file.length(), greaterThan(1000));
          await file.copy('${dest.path}/$name.${options.extension}');
          // ignore: avoid_print
          print('$name · ${plan.pages.length} 页');
        } finally {
          await job.delete(recursive: true);
        }
      }
    },
    skip: output == null,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
