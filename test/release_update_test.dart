import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/settings.dart';
import 'package:xianyin/updates.dart';

void main() {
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
          'digest': 'sha256:$hash',
          'size': bytes.length,
          'browser_download_url':
              'https://github.com/$repository/releases/download/$tag/${updateAssetName(abi)}',
        },
    ],
  };
  final name = updateAssetName(Abi.androidArm64);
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
      for (final field in ['state', 'digest', 'size', 'browser_download_url']) {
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
