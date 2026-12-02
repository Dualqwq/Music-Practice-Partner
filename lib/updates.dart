import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'update_proxy.dart';

const projectName = 'Music-Practice-Partner';
const repository = 'Dualqwq/Music-Practice-Partner';

class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion(this.major, this.minor, this.patch, [this.build = 0]);
  final int major, minor, patch, build;
  String get name => '$major.$minor.$patch';

  static ReleaseVersion parse(String input) {
    final match = RegExp(
      r'^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:\+(\d+))?$',
    ).firstMatch(input);
    if (match == null) throw const FormatException('发布标签不是正式版本号');
    return ReleaseVersion(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      int.parse(match[4] ?? '0'),
    );
  }

  static Future<ReleaseVersion> installed() async {
    final manifest = await rootBundle.loadString('pubspec.yaml');
    final match = RegExp(
      r'^version:\s*(\S+)',
      multiLine: true,
    ).firstMatch(manifest)!;
    return parse(match[1]!);
  }

  @override
  int compareTo(ReleaseVersion other) {
    for (final pair in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
      (build, other.build),
    ]) {
      final order = pair.$1.compareTo(pair.$2);
      if (order != 0) return order;
    }
    return 0;
  }
}

String updateAssetName(Abi abi) => switch (abi) {
  Abi.windowsX64 => '$projectName-Windows-x64-Setup.exe',
  Abi.androidArm64 => '$projectName-Android-arm64-v8a.apk',
  Abi.androidX64 => '$projectName-Android-x86_64.apk',
  _ => throw const FormatException('此设备架构暂无更新安装包'),
};

class ReleasePackage {
  const ReleasePackage(
    this.tag,
    this.name,
    this.url,
    this.apiUrl,
    this.size,
    this.sha,
  );
  final String tag, name, sha;
  final Uri url, apiUrl;
  final int size;
  String get filename => '$tag-$name';

  static ReleasePackage? newer(
    Map release,
    ReleaseVersion installed,
    String name,
  ) {
    if (release['draft'] != false || release['prerelease'] != false) {
      return null;
    }
    final tag = release['tag_name'] as String;
    if (ReleaseVersion.parse(tag).compareTo(installed) <= 0) return null;
    final asset = (release['assets'] as List)
        .whereType<Map>()
        .where((a) => a['name'] == name && a['state'] == 'uploaded')
        .singleOrNull;
    if (asset == null) throw const FormatException('新版尚未提供本机安装包，请稍后再试');
    final url = Uri.https(
      'github.com',
      '/$repository/releases/download/$tag/$name',
    );
    final digest = RegExp(
      r'^sha256:([0-9a-f]{64})$',
    ).firstMatch(asset['digest']?.toString() ?? '');
    final size = asset['size'];
    final id = asset['id'];
    if (id is! int || id <= 0) throw const FormatException('发布文件缺少有效的附件编号');
    final apiUrl = Uri.https(
      'api.github.com',
      '/repos/$repository/releases/assets/$id',
    );
    if (digest == null ||
        size is! int ||
        size <= 0 ||
        size > 2 * 1024 * 1024 * 1024 ||
        Uri.tryParse(asset['url']?.toString() ?? '') != apiUrl ||
        Uri.tryParse(asset['browser_download_url']?.toString() ?? '') != url) {
      throw const FormatException('发布文件缺少可信的下载地址、大小或 SHA-256 校验值');
    }
    return ReleasePackage(tag, name, url, apiUrl, size, digest[1]!);
  }
}

class _DigestTarget implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// Write with backpressure and publish the file only after both checks succeed.
Future<void> writeVerifiedPackage(
  Stream<List<int>> source,
  File destination,
  ReleasePackage asset,
  void Function(int) onBytes,
  bool Function() active,
) async {
  await destination.parent.create(recursive: true);
  final temp = File(
    '${destination.path}.$pid-${DateTime.now().microsecondsSinceEpoch}.part',
  );
  final writer = await temp.open(mode: FileMode.write),
      digest = _DigestTarget();
  final hash = sha256.startChunkedConversion(digest);
  var total = 0;
  try {
    try {
      await for (final chunk in source) {
        if (!active()) throw const FormatException('更新已取消');
        total += chunk.length;
        if (total > asset.size) throw const FormatException('下载大小超出发布记录');
        await writer.writeFrom(chunk);
        hash.add(chunk);
        onBytes(total);
      }
      await writer.flush();
    } finally {
      hash.close();
      await writer.close();
    }
    if (!active() ||
        total != asset.size ||
        digest.value.toString() != asset.sha) {
      throw const FormatException('安装包校验失败，请重新检查更新');
    }
    await temp.rename(destination.path);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

enum UpdateStage {
  idle,
  checking,
  downloading,
  current,
  ready,
  installing,
  failed,
}

class ReleaseUpdater extends ChangeNotifier {
  ReleaseUpdater(this.installed, {Future<Directory> Function()? cacheDirectory})
    : _cacheDirectory = cacheDirectory ?? _directory;
  final Future<Directory> Function() _cacheDirectory;
  final ReleaseVersion installed;
  static const channel = MethodChannel('cn.xianyin/update');
  static final latest = Uri.https(
    'api.github.com',
    '/repos/$repository/releases/latest',
  );
  UpdateStage stage = UpdateStage.idle;
  String message = '可以随时手动检查。';
  ReleasePackage? package;
  File? _file;
  double progress = 0;
  bool? _enabled;
  bool _automaticJob = false;
  DateTime? _lastCheck;
  int _generation = 0;
  HttpClient? _client;
  bool get busy =>
      stage == UpdateStage.checking ||
      stage == UpdateStage.downloading ||
      stage == UpdateStage.installing;

  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    if (enabled) {
      _lastCheck = null;
      checkOnForeground();
    } else if (_automaticJob &&
        (stage == UpdateStage.checking || stage == UpdateStage.downloading)) {
      _generation++;
      _client?.close(force: true);
      _state(UpdateStage.idle, '已关闭自动更新。');
    }
  }

  void checkOnForeground() {
    if (_enabled != true || busy || stage == UpdateStage.ready) return;
    if (_lastCheck != null &&
        DateTime.now().difference(_lastCheck!) < const Duration(hours: 6)) {
      return;
    }
    unawaited(check(automatic: true));
  }

  void _state(UpdateStage next, String text) {
    stage = next;
    message = text;
    notifyListeners();
  }

  static Future<Directory> _directory() async {
    if (Platform.isAndroid) {
      return Directory((await channel.invokeMethod<String>('directory'))!);
    }
    return Directory(
      '${Platform.environment['LOCALAPPDATA']!}/XianZhun/updates',
    );
  }

  static Future<HttpClientResponse> _get(
    HttpClient client,
    Uri uri, {
    bool metadata = false,
  }) async {
    for (var redirects = 0; redirects <= 5; redirects++) {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      req.followRedirects = false;
      req.headers.set(
        'Accept',
        metadata ? 'application/vnd.github+json' : 'application/octet-stream',
      );
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (!res.isRedirect) return res;
      final location = res.headers.value('location');
      if (location == null) break;
      uri = uri.resolve(location);
      const allowed = {
        'api.github.com',
        'github.com',
        'release-assets.githubusercontent.com',
        'objects.githubusercontent.com',
        'github-releases.githubusercontent.com',
      };
      if (uri.scheme != 'https' ||
          uri.port != 443 ||
          uri.userInfo.isNotEmpty ||
          !allowed.contains(uri.host)) {
        break;
      }
      await res.drain<void>().timeout(const Duration(seconds: 15));
    }
    throw const FormatException('GitHub 返回了不支持的下载重定向');
  }

  static Future<void> _download(
    HttpClient client,
    ReleasePackage asset,
    File file,
    bool Function() active,
    void Function(int) received,
  ) async {
    for (final route in [asset.apiUrl, asset.url]) {
      if (!active()) return;
      try {
        final response = await _get(client, route);
        if (response.statusCode != 200 ||
            response.headers.contentType?.mimeType == 'application/json' ||
            (response.contentLength >= 0 &&
                response.contentLength != asset.size)) {
          throw FormatException('GitHub 未返回完整安装包（HTTP ${response.statusCode}）');
        }
        await writeVerifiedPackage(
          response.timeout(const Duration(seconds: 45)),
          file,
          asset,
          received,
          active,
        );
        return;
      } on FileSystemException {
        rethrow;
      } on Exception {
        if (!active() || route == asset.url) rethrow;
        received(0);
      }
    }
  }

  Future<void> cleanInstalledPackages() async {
    try {
      final dir = await _cacheDirectory();
      if (!await dir.exists()) return;
      final name = updateAssetName(Abi.current());
      final pattern = RegExp(
        r'^(v?[0-9]+\.[0-9]+\.[0-9]+(?:\+[0-9]+)?)-' +
            RegExp.escape(name) +
            r'($|\.\d+-\d+\.part$)',
      );
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is! File) continue;
        final match = pattern.firstMatch(entry.uri.pathSegments.last);
        if (match == null) continue;
        final obsolete = entry.path.endsWith('.part')
            ? DateTime.now().difference(await entry.lastModified()).inDays >= 1
            : ReleaseVersion.parse(match[1]!).compareTo(installed) <= 0;
        if (obsolete) {
          await entry.delete();
        }
      }
    } on Exception {
      /* Windows can still hold the previous installer open. */
    }
  }

  Future<void> check({bool automatic = false}) async {
    if (busy || (automatic && _enabled != true)) return;
    final gen = ++_generation;
    bool active() => gen == _generation;
    _automaticJob = automatic;
    _lastCheck = DateTime.now();
    final client = HttpClient()
      ..findProxy = updateProxyLookup()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = '$projectName/${installed.name}';
    _client = client;
    progress = 0;
    package = null;
    _file = null;
    _state(UpdateStage.checking, '正在查询 GitHub 正式版本…');
    try {
      final res = await _get(client, latest, metadata: true);
      if (!active()) return;
      if (res.statusCode == 404) {
        _state(UpdateStage.idle, '仓库尚未发布正式版本。');
        return;
      }
      if (res.statusCode != 200) {
        throw FormatException('查询发布版本失败（HTTP ${res.statusCode}）');
      }
      final body = BytesBuilder(copy: false);
      await for (final part in res.timeout(const Duration(seconds: 25))) {
        if (body.length + part.length > 2 * 1024 * 1024) {
          throw const FormatException('版本信息过大');
        }
        body.add(part);
      }
      if (!active()) return;
      final asset = ReleasePackage.newer(
        jsonDecode(utf8.decode(body.takeBytes())) as Map,
        installed,
        updateAssetName(Abi.current()),
      );
      if (asset == null) {
        _state(UpdateStage.current, '已是最新正式版本。');
        return;
      }
      final dir = await _cacheDirectory();
      if (!active()) return;
      package = asset;
      final file = File('${dir.path}/${asset.filename}');
      _state(UpdateStage.downloading, '正在下载并校验 ${asset.tag}');
      final cached =
          await file.exists() &&
          await file.length() == asset.size &&
          (await sha256.bind(file.openRead()).single).toString() == asset.sha;
      if (!active()) return;
      if (!cached) {
        await _download(client, asset, file, active, (bytes) {
          final p = bytes / asset.size;
          if (active() && (p < progress || p - progress >= .01)) {
            progress = p;
            notifyListeners();
          }
        });
      }
      if (!active()) return;
      _file = file;
      progress = 1;
      _state(UpdateStage.ready, '${asset.tag} 已下载并通过校验，可以安装。');
    } catch (e) {
      if (active()) {
        _state(
          UpdateStage.failed,
          e is FormatException ? e.message : '未能连接 GitHub 或写入安装包，可稍后重试。',
        );
      }
    } finally {
      client.close(force: true);
      if (active()) {
        _client = null;
        _automaticJob = false;
      }
    }
  }

  Future<void> install() async {
    final file = _file, asset = package;
    if (stage != UpdateStage.ready || file == null || asset == null) return;
    final gen = _generation;
    _state(UpdateStage.installing, '正在打开系统安装程序…');
    try {
      if (!await file.exists() ||
          await file.length() != asset.size ||
          (await sha256.bind(file.openRead()).single).toString() != asset.sha) {
        if (gen == _generation) _state(UpdateStage.failed, '安装包已变更，请重新检查更新。');
        return;
      }
      if (gen != _generation) return;
      if (Platform.isAndroid) {
        await channel.invokeMethod<void>('install', {'path': file.path});
      } else if (Platform.isWindows) {
        final root = File(Platform.resolvedExecutable).parent;
        final portable =
            await File('${root.path}/xianyin-payload.lst').exists() &&
            !await File('${root.path}/unins000.exe').exists();
        await Process.start(file.path, [
          '/SP-',
          if (portable) '/FromPortable=${root.path}',
        ], mode: ProcessStartMode.detached);
      }
      if (gen == _generation) _state(UpdateStage.ready, '已打开系统安装程序，请按提示完成更新。');
    } catch (e) {
      if (gen == _generation) {
        _state(
          UpdateStage.ready,
          e is PlatformException ? e.message ?? '安装未完成，可重试。' : '未能打开安装程序，可重试。',
        );
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _client?.close(force: true);
    super.dispose();
  }
}
