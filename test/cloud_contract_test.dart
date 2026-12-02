import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/ui/settings_page.dart';
import 'package:xianyin/audio/song.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/score/cloud.dart';
import 'package:xianyin/score/reader.dart';
import 'package:xianyin/settings.dart';

class _MemorySettings extends PracticeSettings {
  @override
  Future<void> change({
    double? reference,
    int? span,
    CloudProvider? cloudProvider,
    bool? cloudReview,
    bool? automaticUpdates,
  }) async {
    if (automaticUpdates != null) autoUpdate = automaticUpdates;
    if (cloudReview != null) cloudEnabled = cloudReview;
    if (cloudProvider != null) provider = cloudProvider;
    notifyListeners();
  }
}

class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

// Keep the production endpoint and request construction under test. Send only to
// the loopback server and record the address the app originally requested.
class _LoopbackClient implements HttpClient {
  _LoopbackClient(this.inner, this.loopback);
  final HttpClient inner;
  final Uri loopback;
  late Uri original;
  @override
  Future<HttpClientRequest> postUrl(Uri url) {
    original = url;
    return inner.postUrl(loopback);
  }

  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;
  @override
  void close({bool force = false}) => inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> withReply({
  required Map<String, dynamic> result,
  required Future<void> Function() run,
  required void Function(Map<String, dynamic> body) check,
  int status = 200,
  CloudProvider provider = CloudProvider.gemini,
  String? rawContent,
  String finish = 'stop',
  List<Map<String, dynamic>> following = const [],
  void Function(int index, Map<String, dynamic> body)? checkFollowing,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final replies = [result, ...following];
  final clients = [
    for (var i = 0; i < replies.length; i++)
      _LoopbackClient(HttpClient(), Uri.http('127.0.0.1:${server.port}', '/')),
  ];
  var nextClient = 0, nextReply = 0;
  final received = server.take(replies.length).asyncMap((req) async {
    final index = nextReply++, client = clients[index];
    final body =
        jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
    final googleKey = req.headers.value('x-goog-api-key'),
        authorization = req.headers.value('authorization');
    final gemini = provider == CloudProvider.gemini;
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(
      jsonEncode(
        gemini
            ? {
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {'text': rawContent ?? jsonEncode(replies[index])},
                      ],
                    },
                    'finishReason': finish.toUpperCase(),
                  },
                ],
              }
            : {
                'choices': [
                  {
                    'finish_reason': finish,
                    'message': {
                      'content': rawContent ?? jsonEncode(replies[index]),
                    },
                  },
                ],
              },
      ),
    );
    await req.response.close();
    expect(googleKey, gemini ? 'test-placeholder' : isNull);
    expect(authorization, gemini ? isNull : 'Bearer test-placeholder');
    expect(req.method, 'POST');
    expect(
      client.original,
      Uri.parse(
        gemini
            ? 'https://generativelanguage.googleapis.com/v1beta/models/$geminiModel:generateContent'
            : 'https://api.deepseek.com/chat/completions',
      ),
    );
    if (gemini) {
      expect(
        body['generationConfig']['responseFormat']['text']['mimeType'],
        'APPLICATION_JSON',
      );
    } else {
      expect(body['model'], 'deepseek-flash');
      expect(body['response_format'], {'type': 'json_object'});
      expect(body['messages'][0]['content'], contains('JSON'));
      expect(body, isNot(contains('contents')));
    }
    if (index == 0) {
      check(body);
    } else {
      checkFollowing?.call(index, body);
    }
  }).drain<void>();
  try {
    await Future.wait([
      received,
      HttpOverrides.runZoned(
        run,
        createHttpClient: (_) => clients[nextClient++],
      ),
    ], eagerError: true);
  } finally {
    for (final c in clients) {
      c.close(force: true);
    }
    await server.close(force: true);
  }
}

void main() {
  _Binding();
  test('歌曲云端复核发送真实音频，保留本地音高曲线并恢复绝对时间', () async {
    final trace = [(10.1, 69.12), (10.9, 68.98)];
    final bar = Measure('第 5 小节', 10, 12, 4, [
      SongNote(0, 10, 11, 69, 69.02, .8, trace),
    ]);
    final wav = await File(
      'assets/practice.wav',
    ).openRead(0, 128).expand((x) => x).toList();
    await withReply(
      result: {
        'notes': [
          {'track': 0, 'on': 0.0, 'off': 1.0, 'midi': 69, 'confidence': .88},
        ],
        'downbeats': [0.0],
      },
      run: () async {
        final out = await reviewAudioClip(
          apiKey: 'test-placeholder',
          wave: Uint8List.fromList(wav),
          bar: bar,
          seconds: 2,
        );
        expect(out.downbeats, [10.0]);
        final note = out.notes.single;
        expect(
          (note.start, note.end, note.key, note.strength),
          (10.0, 11.0, 69, .88),
        );
        expect(note.trace, trace);
        expect(note.meanMidi, 69.02);
      },
      check: (body) {
        final part = body['contents'][0]['parts'][1]['inlineData'];
        expect(part['mimeType'], 'audio/wav');
        expect(base64Decode(part['data']), wav);
      },
    );
  });
  for (final provider in CloudProvider.values) {
    test('${provider.label} 谱图位置映回原图，疑点保留可编辑的音符索引', () async {
      final dir = await Directory.systemTemp.createTemp('xianyin-cloud-image-');
      final pic = ui.PictureRecorder();
      ui.Canvas(pic).drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
      final recording = pic.endRecording(),
          image = await recording.toImage(120, 80);
      try {
        final file = File('${dir.path}/score.png');
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await file.writeAsBytes(
          bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
        await withReply(
          provider: provider,
          result: {
            'tonic': 'G',
            'rows': [
              {
                'text': '{2}3:4~tr>{4} |',
                'boxes': [
                  [250, 100, 750, 200],
                ],
                'unsure': [0],
              },
            ],
          },
          run: () async {
            final read = await readCloudScore(
              file.path,
              apiKey: 'test-placeholder',
              provider: provider,
              local: const ScoreDraft('', ''),
            );
            expect(read.tonic, 'G');
            expect(read.text, contains('3:4'));
            final decorated = Score.parse(read.text).notes.single;
            expect(decorated.beats, 4);
            expect(decorated.ornament!.kind, OrnamentKind.trill);
            expect(decorated.ornament!.after.single.spelling, '4');
            expect(
              read.noteBounds.single,
              const ui.Rect.fromLTRB(.1, .25, .2, .75),
            );
            expect(read.review, contains(0));
          },
          check: (body) {
            String encoded;
            if (provider == CloudProvider.gemini) {
              final media =
                  (body['contents'][0]['parts'] as List).last['inlineData'];
              expect(media['mimeType'], 'image/png');
              encoded = media['data'];
            } else {
              final media = (body['messages'][1]['content'] as List).last;
              expect(media['type'], 'image_url');
              expect(media['image_url']['detail'], 'high');
              final uri = UriData.parse(media['image_url']['url']);
              expect(uri.mimeType, 'image/png');
              encoded = uri.contentText;
            }
            expect(base64Decode(encoded).take(8), [
              137,
              80,
              78,
              71,
              13,
              10,
              26,
              10,
            ]);
          },
        );
        if (provider == CloudProvider.deepseek) {
          const box = ui.Rect.fromLTRB(.1, .48, .2, .52);
          await withReply(
            provider: provider,
            result: {
              'tonic': 'G',
              'edits': [
                {'id': 0, 'token': '{2}1:4~turn'},
                {'id': 7, 'token': '4'},
              ],
              'unsure': [0],
            },
            run: () async {
              final read = await readCloudScore(
                file.path,
                apiKey: 'test-placeholder',
                provider: provider,
                local: const ScoreDraft('1:4 |', '本地', [box], 1, {}, 'G'),
              );
              expect(read.text, contains('1:4'));
              expect(read.noteBounds.single, box);
              expect(read.review[0], contains('DeepSeek 读作 {2}1:4~turn'));
              expect(read.message, contains('DeepSeek'));
            },
            check: (_) {},
          );
        }
        const checked = ScoreDraft(
          '1 2 3 4 |',
          '本地',
          [
            ui.Rect.fromLTRB(.12, .42, .19, .58),
            ui.Rect.fromLTRB(.31, .42, .38, .58),
            ui.Rect.fromLTRB(.50, .42, .57, .58),
            ui.Rect.fromLTRB(.7, .42, .77, .58),
          ],
          1,
          {},
          'G',
          {},
          true,
        );
        await withReply(
          provider: provider,
          result: {
            'tonic': 'G',
            'edits': [],
          }, // A provider may omit an empty required field.
          following: [
            {
              'tonic': 'G',
              'edits': [
                {'id': 0, 'token': '5'},
                {'id': 1, 'token': '6'},
                {'id': 2, 'token': '7'},
                {'id': 3, 'token': '5'},
              ],
              'unsure': [0, 2],
            },
            {
              'readings': [
                {'id': 0, 'token': '1'},
                {'id': 1, 'token': '6'},
                {'id': 2, 'token': '4'},
              ],
            },
          ],
          run: () async {
            final read = await readCloudScore(
              file.path,
              apiKey: 'test-placeholder',
              provider: provider,
              local: checked,
            );
            expect(read.text, checked.text);
            expect(read.review.keys.toList(), [1]);
            expect(read.alternatives, {1: '6', 2: '7', 3: '5'});
            expect(read.message, contains('1 处缺少局部回读'));
          },
          check: (_) {},
          checkFollowing: (i, body) {
            final parts =
                (provider == CloudProvider.gemini
                        ? body['contents'][0]['parts']
                        : body['messages'][1]['content'])
                    as List;
            if (i == 1) {
              expect(
                parts.any(
                  (p) => p['text']?.contains('arrays, even when empty') == true,
                ),
                isTrue,
              );
              return;
            }
            final prompt = parts
                .where((p) => p['text'] != null)
                .map((p) => p['text'])
                .join(' ');
            expect(prompt, contains('Independently read'));
            expect(prompt, isNot(contains('Local candidates:')));
            expect(prompt, contains('Target 3; center'));
            expect(
              parts.where(
                (p) => p['inlineData'] != null || p['image_url'] != null,
              ),
              hasLength(4),
            );
          },
        );
        await withReply(
          provider: provider,
          result: {},
          following: [{}],
          check: (_) {},
          run: () async {
            final read = await readCloudScore(
              file.path,
              apiKey: 'test-placeholder',
              provider: provider,
              local: checked,
            );
            expect(read.text, checked.text);
            expect(read.message, contains('第 1 行缺少完整返回'));
            expect(read.review, isEmpty);
          },
        );
      } finally {
        image.dispose();
        recording.dispose();
        await dir.delete(recursive: true);
      }
    });
  }
  test('DeepSeek 歌曲请求发送真实频谱和本地拍点，修订保留声部、绝对时间与揉弦', () async {
    final wav = renderWave(Score.parse('A4'), 60, Timbre.sine);
    final bar = Measure('第 3 小节', 10, 11, 2, [
      SongNote(0, 10, 11, 81, 81.07, .84, [(10.1, 81.14), (10.8, 81.0)]),
      SongNote(3, 10, 11, 81, 81, .26, []),
      SongNote(1, 9.7, 10.4, 50, 49.96, .78, []),
    ]);
    late Uint8List png;
    await withReply(
      provider: CloudProvider.deepseek,
      result: {
        'edits': [
          {'id': 0, 'midi': 69},
          {'id': 1, 'midi': 0},
        ],
        'downbeatIndices': [1],
      },
      run: () async {
        final reading = await reviewAudioClip(
          provider: CloudProvider.deepseek,
          apiKey: 'test-placeholder',
          wave: wav,
          bar: bar,
          seconds: 1,
          beats: [9.5, 10, 10.5, 11],
          downbeats: [10],
        );
        expect(reading.downbeats, [10.5]);
        expect(reading.notes, hasLength(2));
        final note = reading.notes.singleWhere((n) => n.track == 0);
        expect((note.key, note.start, note.end), (69, 10.0, 11.0));
        expect(note.trace.first.$2, closeTo(69.14, .0001));
        final bass = reading.notes.singleWhere((n) => n.track == 1);
        expect((bass.key, bass.start, bass.end), (50, 10.0, 10.4));
      },
      check: (body) {
        final parts = body['messages'][1]['content'] as List;
        expect(parts, hasLength(2));
        expect(parts.first['text'], contains('"beatSeconds":[0.0,0.5]'));
        final url = UriData.parse(parts.last['image_url']['url']);
        expect(url.mimeType, 'image/png');
        png = url.contentAsBytes();
        expect(jsonEncode(body), isNot(contains('audio/wav')));
      },
    );
    final codec = await ui.instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    try {
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      // At the middle of the recording the brightest spectral band must match
      // the audio (A4), independently of the deliberately wrong local A5 note.
      int intensity(int midi) {
        final y = (394 - (midi - 21 + .5) * 380 / 88).round();
        return pixels!.getUint8((y * image.width + 520) * 4);
      }

      final found = List.generate(
        70,
        (k) => k + 30,
      ).reduce((a, b) => intensity(a) >= intensity(b) ? a : b);
      expect(found, closeTo(69, 1));
      expect(intensity(69), greaterThan(intensity(81) + 80));
    } finally {
      image.dispose();
      codec.dispose();
    }
  });
  test('DeepSeek 对空白响应、输出截断、余额不足以及无效候选拒绝应用', () async {
    final bar = Measure('', 0, 1, 2, [SongNote(0, 0, .5, 69, 69, .5, [])]);
    final wav = renderWave(Score.parse('A4'), 60, Timbre.sine);
    Future<void> checkFailure(
      String hint, {
      int status = 200,
      String? raw,
      String finish = 'stop',
      Map<String, dynamic> result = const {'edits': [], 'downbeatIndices': []},
    }) async {
      await withReply(
        provider: CloudProvider.deepseek,
        status: status,
        rawContent: raw,
        finish: finish,
        result: result,
        run: () => expectLater(
          reviewAudioClip(
            provider: CloudProvider.deepseek,
            apiKey: 'test-placeholder',
            wave: wav,
            bar: bar,
            seconds: 1,
            beats: [0, .5],
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains(hint),
            ),
          ),
        ),
        check: (_) {},
      );
    }

    await checkFailure('空结果', raw: '  ');
    await checkFailure('未完整', finish: 'length');
    await checkFailure('余额', status: 402);
    await checkFailure(
      '无效',
      result: {
        'edits': [
          {'id': 2, 'midi': 69},
        ],
        'downbeatIndices': [],
      },
    );
    await checkFailure(
      '首拍',
      result: {
        'edits': [],
        'downbeatIndices': [1, 0],
      },
    );
    expect(bar.notes.single.key, 69);
  });
  test('旧设置可升级，分开保存两家会话密钥且偏好文件只记录服务选择', () async {
    final temp = await Directory.systemTemp.createTemp('xianyin-settings-');
    try {
      final file = File('${temp.path}/prefs.json');
      await file.writeAsString('{"a4":442.1,"octaves":3}');
      final prefs = PracticeSettings(storageFile: file);
      await prefs.load();
      expect(prefs.provider, CloudProvider.gemini);
      prefs.useSessionKey(CloudProvider.gemini, 'gemini-test-only');
      prefs.useSessionKey(CloudProvider.deepseek, 'deepseek-test-only');
      await prefs.change(cloudProvider: CloudProvider.deepseek);
      expect(prefs.keyFor(CloudProvider.gemini), 'gemini-test-only');
      expect(prefs.keyFor(CloudProvider.deepseek), 'deepseek-test-only');
      expect(jsonDecode(await file.readAsString()), {
        'a4': 442.1,
        'octaves': 3,
        'cloudProvider': 'deepseek',
        'cloudEnabled': false,
        'autoUpdate': true,
        'environmentOnly': [],
      });
      final next = PracticeSettings(storageFile: file);
      await next.load();
      expect(next.provider, CloudProvider.deepseek);
      prefs.useSessionKey(CloudProvider.deepseek, '');
      expect(prefs.keyFor(CloudProvider.gemini), 'gemini-test-only');
      prefs.dispose();
      next.dispose();
    } finally {
      await temp.delete(recursive: true);
    }
  });
  testWidgets('设置页切换复核服务时清空未提交的密钥并显示正确的传输说明', (tester) async {
    final prefs = _MemorySettings();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SettingsPage(settings: prefs)),
        ),
      );
      final toggle = find.byType(SwitchListTile);
      expect(prefs.cloudEnabled, isFalse);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(prefs.cloudEnabled, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(prefs.cloudEnabled, isFalse);
      final entry = find.widgetWithText(TextField, 'Gemini API 密钥');
      await tester.ensureVisible(entry);
      await tester.enterText(entry, 'unsaved-key-test');
      final chip = find.widgetWithText(ChoiceChip, 'DeepSeek');
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(prefs.provider, CloudProvider.deepseek);
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'DeepSeek API 密钥'),
      );
      expect(field.controller!.text, isEmpty);
      expect(find.textContaining('歌曲音频留在设备上'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      prefs.dispose();
    }
  });
  test('越界的云端音符和拒绝的配额都向调用者报告', () async {
    Future<void> attempt() => reviewAudioClip(
      apiKey: 'test-placeholder',
      wave: Uint8List(0),
      bar: const Measure('', 0, 1, 0, []),
      seconds: 1,
    ).then((_) {});
    await withReply(
      result: {
        'notes': [
          {'track': 0, 'on': 0, 'off': 3, 'midi': 60, 'confidence': .5},
        ],
        'downbeats': [],
      },
      run: () => expectLater(
        attempt(),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('超出'),
          ),
        ),
      ),
      check: (_) {},
    );
    await withReply(
      result: {},
      status: 429,
      run: () => expectLater(
        attempt(),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('429'),
          ),
        ),
      ),
      check: (_) {},
    );
  });
}
