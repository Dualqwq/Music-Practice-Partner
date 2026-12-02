import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/settings.dart';
import 'package:xianyin/updates.dart';
import 'package:xianyin/update_proxy.dart';

void main() {
  test('Windows update traffic respects HTTPS proxy and bypass rules', () {
    final git = Uri.https('api.github.com', '/releases/latest');
    expect(
      manualUpdateProxy(git, 'http=plain:8000;https=secure:8888', '<local>'),
      'PROXY secure:8888',
    );
    expect(
      manualUpdateProxy(git, '127.0.0.1:7890', 'localhost;*.github.com'),
      'DIRECT',
    );
    expect(manualUpdateProxy(git, 'http=plain:8000', ''), 'DIRECT');
    expect(manualUpdateProxy(git, 'http://[::1]:8000', ''), 'PROXY [::1]:8000');
  });
  final bytes = utf8.encode('release installer test data');
  final hash = sha256.convert(bytes).toString();
  final old = ReleaseVersion.parse('1.9.1+13');
  final current = ReleaseVersion.parse('1.10.0+14');
  const tag = 'v1.10.0';
  Map<String, dynamic> release() => {
    'tag_name': tag,
    'draft': false,
    'prerelease': false,
    'assets': [
      for (final abi in [Abi.androidArm64, Abi.androidX64, Abi.windowsX64])
        {
          'state': 'uploaded',
          'name': updateAssetName(abi),
          'id': 1700 + abi.hashCode.abs(),
          'url':
              'https://api.github.com/repos/$repository/releases/assets/${1700 + abi.hashCode.abs()}',
          'digest': 'sha256:$hash',
          'size': bytes.length,
          'browser_download_url':
              'https://github.com/$repository/releases/download/$tag/${updateAssetName(abi)}',
        },
    ],
  };
  final name = updateAssetName(Abi.androidArm64);
  test(
    'cleanup removes installed archives and stale partials but retains active downloads',
    () async {
      final dir = await Directory.systemTemp.createTemp('mpp-cleanup-test-');
      addTearDown(() => dir.delete(recursive: true));
      final exe = updateAssetName(Abi.current());
      final obsolete = File('${dir.path}/v1.9.1-$exe');
      final partial = File('${dir.path}/v1.9.1-$exe.123-456.part');
      final stale = File('${dir.path}/v1.10.0-$exe.1-2.part');
      final other = File('${dir.path}/my-score.txt');
      for (final f in [obsolete, partial, stale, other]) {
        await f.writeAsString('test');
      }
      await stale.setLastModified(
        DateTime.now().subtract(const Duration(days: 2)),
      );
      final updater = ReleaseUpdater(current, cacheDirectory: () async => dir);
      await updater.cleanInstalledPackages();
      expect(await obsolete.exists(), isFalse);
      expect(await stale.exists(), isFalse);
      expect(await partial.exists(), isTrue);
      expect(await other.exists(), isTrue);
      updater.dispose();
    },
    skip: !Platform.isWindows && !Platform.isAndroid,
  );
  test(
    'uses the installed architecture and handles two-digit versions and stable tags',
    () {
      expect(current.compareTo(old), greaterThan(0));
      for (final abi in [Abi.androidArm64, Abi.androidX64, Abi.windowsX64]) {
        final asset = ReleasePackage.newer(
          release(),
          old,
          updateAssetName(abi),
        )!;
        expect(asset.url.pathSegments.last, updateAssetName(abi));
        expect(asset.sha, hash);
      }
      expect(ReleasePackage.newer(release(), current, name), isNull);
      expect(
        ReleasePackage.newer(release(), ReleaseVersion.parse('2.0.0'), name),
        isNull,
      );
      expect(
        ReleasePackage.newer(release()..['prerelease'] = true, old, name),
        isNull,
      );
      expect(
        ReleasePackage.newer(release()..['draft'] = true, old, name),
        isNull,
      );
      expect(
        () => ReleaseVersion.parse('v1.10.1-beta.2'),
        throwsFormatException,
      );
    },
  );
  test(
    'requires matching uploaded artifact, official URL, actual size and SHA-256',
    () {
      for (final field in [
        'state',
        'digest',
        'size',
        'id',
        'url',
        'browser_download_url',
      ]) {
        final r = release();
        (r['assets'] as List).first[field] = 'invalid';
        expect(() => ReleasePackage.newer(r, old, name), throwsFormatException);
      }
      expect(
        () => ReleasePackage.newer(release()..['assets'] = [], old, name),
        throwsFormatException,
      );
    },
  );
  test(
    'verified streaming download keeps existing package on interruption or mismatch',
    () async {
      final dir = await Directory.systemTemp.createTemp('mpp-package-test-');
      addTearDown(() => dir.delete(recursive: true));
      final asset = ReleasePackage.newer(release(), old, name)!;
      final file = File('${dir.path}/${asset.filename}');
      List<List<int>> split() => [bytes.sublist(0, 4), bytes.sublist(4)];
      int received = 0;
      await writeVerifiedPackage(
        Stream.fromIterable(split()),
        file,
        asset,
        (b) => received = b,
        () => true,
      );
      expect(received, bytes.length);
      for (final chunks in [
        [bytes.sublist(1)],
        [List.filled(bytes.length, 0)],
        [
          bytes,
          [4],
        ],
      ]) {
        await expectLater(
          writeVerifiedPackage(
            Stream.fromIterable(chunks),
            file,
            asset,
            (_) {},
            () => true,
          ),
          throwsFormatException,
        );
      }
      await expectLater(
        writeVerifiedPackage(
          Stream.fromIterable(split()),
          file,
          asset,
          (_) {},
          () => false,
        ),
        throwsFormatException,
      );
      await expectLater(
        writeVerifiedPackage(
          Stream.error(const SocketException('offline')),
          file,
          asset,
          (_) {},
          () => true,
        ),
        throwsA(isA<SocketException>()),
      );
      expect(await file.readAsBytes(), bytes);
      expect(dir.listSync(), hasLength(1));
    },
  );
  test(
    'disabled automatic update survives restart and does not initiate a check',
    () async {
      final dir = await Directory.systemTemp.createTemp('mpp-settings-test-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/practice.json');
      await file.writeAsString('{"a4":442.0,"octaves":3}');
      final preferences = PracticeSettings(storageFile: file);
      await preferences.load();
      expect(preferences.autoUpdate, isTrue);
      await preferences.change(automaticUpdates: false);
      final next = PracticeSettings(storageFile: file);
      await next.load();
      expect(next.autoUpdate, isFalse);
      expect(next.a4, 442);
      final updater = ReleaseUpdater(current)
        ..setEnabled(false)
        ..checkOnForeground();
      await updater.check(automatic: true);
      expect(updater.stage, UpdateStage.idle);
      updater.dispose();
    },
  );
}
