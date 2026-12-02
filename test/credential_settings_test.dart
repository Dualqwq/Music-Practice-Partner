import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/cloud/credentials.dart';
import 'package:xianyin/cloud/service.dart';
import 'package:xianyin/settings.dart';
import 'package:xianyin/ui/settings_page.dart';

const ds = CloudProvider.deepseek, gem = CloudProvider.gemini;

class _Store implements CredentialStore {
  final saved = <CloudProvider, String>{}, env = <CloudProvider, String>{};
  bool failWrite = false;
  @override
  String? environment(CloudProvider p) => env[p];
  @override
  Future<String?> read(CloudProvider p) async => saved[p];
  @override
  Future<void> write(CloudProvider p, String key) async {
    if (failWrite) throw StateError('unavailable');
    saved[p] = key;
  }

  @override
  Future<void> remove(CloudProvider p) async {
    saved.remove(p);
  }
}

class _WaitingHttp implements HttpClient {
  final opened = Completer<void>(), request = Completer<HttpClientRequest>();
  bool closed = false;
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Future<HttpClientRequest> postUrl(Uri _) {
    opened.complete();
    return request.future;
  }

  @override
  void close({bool force = false}) {
    if (!request.isCompleted && force) {
      closed = true;
      request.completeError(const HttpException('closed'));
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  late File file;
  late _Store store;
  late PracticeSettings prefs;
  setUp(() {
    temporary = Directory.systemTemp.createTempSync('xianyin-key-settings-');
    file = File('${temporary.path}/prefs.json');
    store = _Store()
      ..env[ds] = 'fixture-env-d'
      ..env[gem] = 'fixture-env-g';
    prefs = PracticeSettings(storageFile: file, credentials: store);
  });
  tearDown(() {
    prefs.dispose();
    temporary.deleteSync(recursive: true);
  });

  test('新增和升级设置分别保留离线与按需模式，存储来源独立且优先级明确', () async {
    await prefs.load();
    expect(prefs.cloudEnabled, isFalse);
    expect(() => prefs.reviewAccess(ds), throwsFormatException);
    await file.writeAsString('{"cloudProvider":"deepseek","a4":443.1}');
    await prefs.load();
    expect(prefs.cloudEnabled, isTrue);
    expect(prefs.a4, 443.1);
    expect(prefs.reviewAccess(ds).key, 'fixture-env-d');
    await prefs.saveKey(ds, '  fixture-saved-d  ');
    await prefs.saveKey(gem, 'fixture-saved-g');
    expect(prefs.sourceFor(ds), ApiKeySource.encrypted);
    final old = prefs.reviewAccess(ds).permit;
    prefs.useSessionKey(ds, 'fixture-once');
    expect(old.check, throwsFormatException);
    expect(prefs.keyFor(ds), 'fixture-once');
    await prefs.useEnvironmentOnly(ds, true);
    expect(prefs.keyFor(ds), 'fixture-env-d');
    expect(prefs.keyFor(gem), 'fixture-saved-g');
    expect(prefs.hasSaved(ds), isTrue);

    final restart = PracticeSettings(storageFile: file, credentials: store);
    addTearDown(restart.dispose);
    await restart.load();
    expect(restart.environmentOnly(ds), isTrue);
    expect(restart.environmentOnly(gem), isFalse);
    expect(restart.hasSession(ds), isFalse);
    expect(restart.reviewAccess(ds).key, 'fixture-env-d');
    await restart.useEnvironmentOnly(ds, false);
    expect(restart.reviewAccess(ds).key, 'fixture-saved-d');
    await restart.deleteKey(ds);
    expect(restart.reviewAccess(ds).key, 'fixture-env-d');
    expect(restart.keyFor(gem), 'fixture-saved-g');
    await restart.change(cloudReview: false);
    final raw = file.readAsStringSync();
    expect(raw.contains('fixture'), isFalse);
    expect(jsonDecode(raw)['cloudEnabled'], false);
  });

  test('存储失败保留原密钥，读取损坏可回退环境变量，替换和删除的先后顺序稳定', () async {
    store.saved[ds] = 'existing';
    await prefs.load();
    store.failWrite = true;
    await expectLater(prefs.saveKey(ds, 'replacement'), throwsFormatException);
    expect(prefs.keyFor(ds), 'existing');
    store.failWrite = false;
    await expectLater(prefs.saveKey(ds, 'bad\nheader'), throwsFormatException);
    expect(store.saved[ds], 'existing');
    store.saved[ds] = 'bad\nold';
    await prefs.refreshKeys();
    expect(prefs.unreadable(ds), isTrue);
    expect(prefs.keyFor(ds), 'fixture-env-d');
    await Future.wait([
      prefs.saveKey(ds, 'replacement'),
      prefs.refreshKeys(),
      prefs.deleteKey(ds),
    ]);
    expect(prefs.hasSaved(ds), isFalse);
    expect(prefs.unreadable(ds), isFalse);
    expect(prefs.keyFor(ds), 'fixture-env-d');
  });

  test('关闭云端复核会中止传输，重新开启后旧任务不能继续发送', () async {
    await prefs.load();
    await prefs.change(cloudProvider: ds, cloudReview: true);
    final access = prefs.reviewAccess(ds), http = _WaitingHttp();
    final client = CloudClient(ds, access.key, permit: access.permit);
    var connections = 0;
    await HttpOverrides.runZoned(
      () async {
        final request = client.request(const [CloudPart.text('test')], {}, {});
        final stopped = expectLater(
          request,
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('已停止'),
            ),
          ),
        );
        await http.opened.future;
        await prefs.change(cloudReview: false);
        await stopped;
        expect(http.closed, isTrue);
        expect(() => prefs.reviewAccess(ds), throwsFormatException);
        await prefs.change(cloudReview: true);
        await expectLater(client.request([], {}, {}), throwsFormatException);
        expect(connections, 1);
        final again = prefs.reviewAccess(ds);
        expect(again.permit.check, returnsNormally);
        await prefs.change(cloudProvider: gem);
        expect(again.permit.check, throwsFormatException);
      },
      createHttpClient: (_) {
        connections++;
        return http;
      },
    );
  });

  test('Windows DPAPI 原生密文支持重读、替换与删除，调换服务或修改密文会被拒绝', () async {
    final dir = Directory('${temporary.path}/encrypted');
    final vault = SystemCredentialStore(directory: dir);
    await vault.write(ds, 'fixture-dpapi-one');
    await vault.write(gem, 'fixture-dpapi-two');
    final dsFile = File('${dir.path}/deepseek.keybin'),
        gemFile = File('${dir.path}/gemini.keybin');
    final bytes = await dsFile.readAsBytes();
    expect(latin1.decode(bytes).contains('fixture'), isFalse);
    final second = SystemCredentialStore(directory: dir);
    expect(await second.read(ds), 'fixture-dpapi-one');
    expect(await second.read(gem), 'fixture-dpapi-two');
    await gemFile.writeAsBytes(bytes);
    await expectLater(second.read(gem), throwsFormatException);
    bytes[bytes.length - 1] ^= 1;
    await dsFile.writeAsBytes(bytes);
    await expectLater(second.read(ds), throwsFormatException);
    await second.write(ds, 'fixture-rotated');
    expect(await vault.read(ds), 'fixture-rotated');
    await vault.remove(ds);
    await vault.remove(ds);
    expect(await second.read(ds), isNull);
  }, skip: !Platform.isWindows);

  testWidgets('设置界面掩码输入和加密保存，清除后准确显示环境变量来源', (tester) async {
    final formPrefs = PracticeSettings(storageFile: file, credentials: store);
    addTearDown(formPrefs.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(392, 850);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsPage(settings: formPrefs)),
      ),
    );
    final entry = find.widgetWithText(TextField, 'Gemini API 密钥');
    expect(tester.widget<TextField>(entry).obscureText, isTrue);
    expect(find.textContaining('当前使用环境变量 GEMINI_API_KEY'), findsOneWidget);
    await tester.ensureVisible(entry);
    await tester.enterText(entry, 'fixture-widget');
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, '加密保存');
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(store.saved[gem], 'fixture-widget');
    expect(tester.widget<TextField>(entry).controller!.text, isEmpty);
    expect(find.text('当前使用系统加密保存的密钥'), findsOneWidget);
    final remove = find.text('移除已保存密钥');
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(store.saved.containsKey(gem), isFalse);
    expect(find.textContaining('当前使用环境变量 GEMINI_API_KEY'), findsOneWidget);
    expect(find.text('fixture-widget'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
