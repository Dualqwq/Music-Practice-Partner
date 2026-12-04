import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/audio/device.dart';
import 'package:xianyin/score/book.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/score/sheet.dart';

Uint8List audio(Score s, ScoreVoice part, [Timbre timbre = Timbre.sine]) =>
    renderWave(s, 120, timbre, sampleRate: 8000, voice: part);

ScoreDraft readDuet({bool connected = true}) {
  const width = 600, height = 300;
  final pixels = Uint8List(width * height)..fillRange(0, width * height, 255);
  // A broad photographic shadow runs down the right margin of both systems.
  for (var y = 45; y < 215; y++) {
    pixels.fillRange(y * width + 515, (y + 1) * width, 115);
  }
  // The two decoded staves share a printed left barline only in the duet.
  if (connected) {
    for (var y = 60; y < 200; y++) {
      pixels[y * width + 60] = 0;
    }
  }
  Map<String, Object> row(
    double y,
    String clef,
    List<(String, String, double)> notes,
  ) => {
    'mid': [y, y],
    'gap': .025,
    'left': .1,
    'right': .9,
    'bars': [],
    'reads': [
      [
        [clef, '_', '_', '_', '_', .12, .96],
        for (final (rhythm, pitch, x) in notes)
          [rhythm, pitch, '_', '_', '_', x, .96],
      ],
    ],
  };
  return decodeStaffReads(
    [
      row(.28, 'clef_G2', [
        ('note_2', 'G4', .25),
        ('rest_4', '_', .62),
        ('note_4', 'A3', .80),
      ]),
      row(.59, 'clef_F4', [
        ('note_4', 'C4', .25),
        ('note_2', 'D4', .42),
        ('note_4', 'C5', .80),
      ]),
    ],
    width,
    height,
    gray: pixels,
  )!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    '本地模型从双谱表原图识别两个小节的八对音高',
    () async {
      final draft = await readScoreImage(
        File('test/reference/duet-voices.png').absolute.path,
      );
      final score = Score.parse(draft.text);
      expect(score.notes.map((n) => n.voices?.token), [
        '[G2&E4]',
        '[A2&F4]',
        '[B2&G4]',
        '[C3&A4]',
        '[D3&B4]',
        '[C3&A4]',
        '[B2&G4]',
        '[A2&F4]',
      ]);
      expect(score.measures, hasLength(2));
      expect(score.beats, 8);
    },
    skip:
        !Platform.isWindows ||
        !File(
          Platform.environment['XIANZHUN_TEST_ENGINE'] ??
              'dist/Windows-x64/xianyin_audio.dll',
        ).existsSync(),
  );
  test('纵向对齐的双行简谱从像素分声部，换调时两部一起移调', () {
    final atlas = File('assets/digits.json').readAsStringSync();
    final templates = (jsonDecode(atlas) as List).cast<List>();
    const w = 260, h = 115;
    final pixels = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    for (var row = 0; row < 2; row++) {
      for (var col = 0; col < 4; col++) {
        final digit = col + (row == 0 ? 3 : 1);
        final ref = templates.firstWhere((t) => t.first == digit);
        final mask = ref[2] as String;
        final width = ((ref[1] as num) * 24).round();
        for (var y = 0; y < 24; y++) {
          for (var x = 0; x < width; x++) {
            if (mask[y * 16 + (x * 16 ~/ width)] != '1') continue;
            final at =
                4 * ((20 + 32 * row + y) * w + 40 + 48 * col - width ~/ 2 + x);
            pixels.fillRange(at, at + 3, 0);
          }
        }
      }
    }
    final draft = recognize(pixels, w, h, atlas);
    final c = Score.parse(draft.text, tonic: 60),
        d = Score.parse(draft.text, tonic: 62);
    expect(c.notes.map((n) => n.voices?.token), [
      '[C4&E4]',
      '[D4&F4]',
      '[E4&G4]',
      '[F4&A4]',
    ], reason: draft.text);
    expect(d.notes.first.voices!.token, '[D4&F#4]');
  });

  test('双谱表按拍对齐，独立延音、休止、声部交叉和合唱均进入波形', () {
    final draft = readDuet(), score = Score.parse(draft.text);
    expect(score.measures, hasLength(1));
    expect(score.beats, 4);
    expect(score.hasMultipleVoices, isTrue);
    expect(draft.noteBounds, hasLength(4));
    expect(score.notes.map((n) => n.voices!.token), [
      '[C4&G4]',
      '[D4&=G4]',
      '[=D4&0]',
      '[C5&A3]',
    ]);
    for (final timbre in [Timbre.sine, Timbre.solfege]) {
      final high = audio(score, ScoreVoice.upper, timbre),
          low = audio(score, ScoreVoice.lower, timbre);
      expect(
        high,
        orderedEquals(audio(Score.parse('G4:2 0 A3'), ScoreVoice.both, timbre)),
      );
      expect(
        low,
        orderedEquals(
          audio(Score.parse('C4 D4:2 C5'), ScoreVoice.both, timbre),
        ),
      );
      final ensemble = ByteData.sublistView(
        audio(score, ScoreVoice.both, timbre),
      );
      final a = ByteData.sublistView(high), b = ByteData.sublistView(low);
      for (var byte = 44; byte < high.length; byte += 22) {
        expect(
          ensemble.getInt16(byte, Endian.little),
          (a.getInt16(byte, Endian.little) + b.getInt16(byte, Endian.little)) ~/
              2,
        );
      }
    }
    final excerpt = score.excerpt((start: 1, end: 3));
    expect(
      audio(excerpt, ScoreVoice.lower),
      orderedEquals(audio(Score.parse('D4:2'), ScoreVoice.both)),
    );
    expect(
      audio(excerpt, ScoreVoice.upper),
      orderedEquals(audio(Score.parse('G4 0'), ScoreVoice.both)),
    );
    final consecutive = Score.parse(readDuet(connected: false).text);
    expect(consecutive.beats, 8);
    expect(consecutive.hasMultipleVoices, isFalse);
  });

  test('同谱表双音分高低，独奏单音与休止保留，唱名跟随调号', () {
    final phrase = Score.parse('1=C [A4+C4+E4] 0 F4');
    expect(
      audio(phrase, ScoreVoice.upper),
      orderedEquals(audio(Score.parse('A4 0 F4'), ScoreVoice.both)),
    );
    expect(
      audio(phrase, ScoreVoice.lower),
      orderedEquals(audio(Score.parse('C4 0 F4'), ScoreVoice.both)),
    );
    expect(
      audio(phrase, ScoreVoice.both),
      isNot(orderedEquals(audio(phrase, ScoreVoice.upper))),
    );
    final doSound = audio(
      Score.parse('1=C C4'),
      ScoreVoice.both,
      Timbre.solfege,
    );
    expect(
      doSound,
      isNot(
        orderedEquals(
          audio(Score.parse('1=F C4'), ScoreVoice.both, Timbre.solfege),
        ),
      ),
    );
    expect(
      doSound,
      isNot(orderedEquals(audio(Score.parse('C4'), ScoreVoice.both))),
    );
    expect(Score.parse('1=G [1,&3] [0&=3]').notes.first.pitches, [55, 71]);
  });

  test('每个声部独立演唱装饰音，另一声部换音不截断颤音', () {
    const text = '[{B3}C4~tr&G4] [=C4&A4>{B4}]';
    expect(scoreTokens(text), hasLength(2));
    final duet = Score.parse(text);
    expect(
      audio(duet, ScoreVoice.lower, Timbre.solfege),
      orderedEquals(
        audio(Score.parse('{B3}C4:2~tr'), ScoreVoice.both, Timbre.solfege),
      ),
    );
    expect(
      audio(duet, ScoreVoice.upper, Timbre.solfege),
      orderedEquals(
        audio(Score.parse('G4 A4>{B4}'), ScoreVoice.both, Timbre.solfege),
      ),
    );
  });

  test('识别的高低声部经谱库文件导出导入仍保有身份与时值', () {
    final draft = readDuet();
    final page = ScoreSheet(const ImportedFile('duet.png', '二重奏.png'), draft);
    final book = ScoreBook([page], tonic: 60, bpm: 96, legacyDots: false);
    final encoded = book.encode(), header = encoded.indexOf('\n');
    final raw = jsonDecode(encoded.substring(header + 1)) as Map;
    (raw['pages'][0] as Map).remove('text');
    final restored = ScoreBook.decode(
      '${encoded.substring(0, header)}\n${jsonEncode(raw)}',
    )!;
    final newScore = restored.pages.single.read(60, false);
    expect(newScore.hasMultipleVoices, isTrue);
    for (final v in ScoreVoice.values) {
      expect(
        audio(newScore, v),
        orderedEquals(audio(Score.parse(draft.text), v)),
      );
    }
  });
}
