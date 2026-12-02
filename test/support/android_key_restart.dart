// Device-only test entry point. Start twice on the same test installation.
// All test ciphertext lives in its own subdirectory of the app's no-backup area.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:xianyin/cloud/credentials.dart';
import 'package:xianyin/cloud/service.dart';
import 'package:xianyin/settings.dart';

void check(bool ok, String name) {
  if (!ok) throw StateError(name);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var stage = 'locate';
  try {
    const channel = MethodChannel('cn.xianyin/credentials');
    final root = await channel.invokeMethod<String>('directory');
    check(root != null && root.contains('/no_backup/'), 'private directory');
    final dir = Directory('$root/verification-roundtrip');
    final marker = File('${dir.path}/next');
    final settingsFile = File('${dir.path}/prefs.json');
    final vault = SystemCredentialStore(directory: dir);
    final settings = PracticeSettings(
      credentials: vault,
      storageFile: settingsFile,
    );
    await settings.load();
    const ds = CloudProvider.deepseek, gm = CloudProvider.gemini;
    const first = 'fixture-device-d', second = 'fixture-device-g';
    if (!await marker.exists()) {
      stage = 'encrypt';
      await settings.saveKey(ds, first);
      await settings.saveKey(gm, second);
      await settings.change(cloudProvider: ds, cloudReview: true);
      final blob = File('${dir.path}/deepseek.keybin');
      final before = await blob.readAsBytes();
      check(!latin1.decode(before).contains(first), 'ciphertext');
      await settings.saveKey(ds, first);
      check(!listEquals(before, await blob.readAsBytes()), 'fresh nonce');
      check(
        !(await settingsFile.readAsString()).contains('fixture'),
        'preferences',
      );
      await marker.writeAsString('restart', flush: true);
      debugPrint('XIANZ_KEY_QA STORED');
    } else {
      stage = 'persisted-review-mode';
      check(settings.cloudEnabled && settings.provider == ds, 'saved mode');
      stage = 'direct-decryption-d';
      final readD = await vault.read(ds);
      check(readD == first, 'direct D reading');
      stage = 'direct-decryption-g';
      check(await vault.read(gm) == second, 'direct G reading');
      stage = 'restart-source';
      check(
        !settings.unreadable(ds) && !settings.unreadable(gm),
        'source readable',
      );
      check(settings.sourceFor(ds) == ApiKeySource.encrypted, 'D source');
      stage = 'restart-access';
      check(
        settings.reviewAccess(ds).key == first && settings.keyFor(gm) == second,
        'reopened',
      );
      final old = settings.reviewAccess(ds).permit;
      await settings.useEnvironmentOnly(ds, true);
      check(
        settings.keyFor(ds) == (vault.environment(ds) ?? ''),
        'environment',
      );
      var stopped = false;
      try {
        old.check();
      } on FormatException {
        stopped = true;
      }
      check(stopped, 'revoked');
      stage = 'integrity';
      final dsFile = File('${dir.path}/deepseek.keybin');
      final gmFile = File('${dir.path}/gemini.keybin');
      await gmFile.writeAsBytes(await dsFile.readAsBytes());
      var rejected = false;
      try {
        await vault.read(gm);
      } catch (_) {
        rejected = true;
      }
      check(rejected, 'provider binding');
      await settings.saveKey(gm, 'fixture-replaced');
      await settings.deleteKey(ds);
      check(
        await vault.read(ds) == null &&
            await vault.read(gm) == 'fixture-replaced',
        'delete',
      );
      await dir.delete(recursive: true);
      debugPrint('XIANZ_KEY_QA RESTART_OK');
    }
    settings.dispose();
  } catch (e) {
    debugPrint(
      'XIANZ_KEY_QA FAILED $stage ${e.runtimeType} ${e is PlatformException ? e.code : ''}',
    );
  }
  runApp(const SizedBox.shrink());
}
