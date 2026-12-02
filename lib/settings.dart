import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'audio/device.dart';
import 'cloud/credentials.dart';
import 'cloud/service.dart';

enum ApiKeySource { none, session, encrypted, environment }

class PracticeSettings extends ChangeNotifier {
  PracticeSettings({File? storageFile, CredentialStore? credentials})
    : _storageFile = storageFile,
      _credentials = credentials ?? SystemCredentialStore();
  static final instance = PracticeSettings();
  final File? _storageFile;
  final CredentialStore _credentials;
  double a4 = 440;
  int octaves = 2;
  CloudProvider provider = CloudProvider.gemini;
  bool cloudEnabled = false;
  bool autoUpdate = true;
  final _sessionKeys = <CloudProvider, String>{},
      _saved = <CloudProvider, String>{};
  final _environment = <CloudProvider, String?>{};
  final _unreadable = <CloudProvider>{}, _environmentOnly = <CloudProvider>{};
  var _permit = CloudReviewPermit();
  Future<void> _keyJobs = Future.value(), _writes = Future.value();

  bool environmentOnly(CloudProvider service) =>
      _environmentOnly.contains(service);
  bool hasSaved(CloudProvider service) =>
      _saved.containsKey(service) || _unreadable.contains(service);
  bool unreadable(CloudProvider service) => _unreadable.contains(service);
  bool hasSession(CloudProvider service) => _sessionKeys.containsKey(service);

  String? _envKey(CloudProvider service) => _environment.putIfAbsent(
    service,
    () => _credentials.environment(service),
  );
  ApiKeySource sourceFor(CloudProvider service) {
    if (!environmentOnly(service)) {
      if (hasSession(service)) return ApiKeySource.session;
      if (_saved.containsKey(service)) return ApiKeySource.encrypted;
    }
    return (_envKey(service) ?? '').isNotEmpty
        ? ApiKeySource.environment
        : ApiKeySource.none;
  }

  String keyFor(CloudProvider service) => switch (sourceFor(service)) {
    ApiKeySource.session => _sessionKeys[service]!,
    ApiKeySource.encrypted => _saved[service]!,
    ApiKeySource.environment => _envKey(service)!,
    ApiKeySource.none => '',
  };

  ({String key, CloudReviewPermit permit}) reviewAccess(CloudProvider service) {
    if (!cloudEnabled || service != provider) {
      throw const FormatException('请先在设置中启用所选服务的云端复核');
    }
    return (key: checkedApiKey(service, keyFor(service)), permit: _permit);
  }

  void _revoke() {
    _permit.revoke();
    _permit = CloudReviewPermit();
  }

  void useSessionKey(CloudProvider service, String key) {
    final before = keyFor(service);
    if (key.trim().isEmpty) {
      _sessionKeys.remove(service);
    } else {
      _sessionKeys[service] = checkedApiKey(service, key);
    }
    if (service == provider && before != keyFor(service)) _revoke();
    notifyListeners();
  }

  // Serialize refresh / replacement / removal so a slower read cannot restore
  // a credential that has just been replaced or removed.
  Future<void> _keyJob(Future<void> Function() run) {
    final work = _keyJobs.then((_) => run());
    _keyJobs = work.catchError((Object _) {});
    return work;
  }

  Future<void> refreshKeys() => _keyJob(() async {
    final before = keyFor(provider);
    for (final p in CloudProvider.values) {
      _environment[p] = _credentials.environment(p);
      try {
        final key = await _credentials.read(p);
        if (key == null) {
          _saved.remove(p);
        } else {
          _saved[p] = checkedApiKey(p, key);
        }
        _unreadable.remove(p);
      } catch (_) {
        _saved.remove(p);
        _unreadable.add(p);
      }
    }
    if (before != keyFor(provider)) _revoke();
    notifyListeners();
  });

  Future<void> saveKey(CloudProvider service, String input) =>
      _keyJob(() async {
        final key = checkedApiKey(service, input);
        try {
          await _credentials.write(service, key);
        } catch (_) {
          throw const FormatException('系统未能保存密钥，请检查设备存储后重试');
        }
        final before = keyFor(service);
        _saved[service] = key;
        _sessionKeys.remove(service);
        _unreadable.remove(service);
        if (service == provider && before != keyFor(service)) _revoke();
        notifyListeners();
      });

  Future<void> deleteKey(CloudProvider service) => _keyJob(() async {
    try {
      await _credentials.remove(service);
    } catch (_) {
      throw const FormatException('系统未能移除已保存的密钥，请重试');
    }
    final before = keyFor(service);
    _saved.remove(service);
    _unreadable.remove(service);
    if (service == provider && before != keyFor(service)) _revoke();
    notifyListeners();
  });

  Future<void> useEnvironmentOnly(CloudProvider service, bool value) {
    if (value) {
      _environmentOnly.add(service);
    } else {
      _environmentOnly.remove(service);
    }
    if (service == provider) _revoke();
    return _persist();
  }

  Future<File> _file() async {
    if (_storageFile != null) return _storageFile;
    final dir = Platform.isAndroid
        ? (await AudioDevice.channel.invokeMethod<String>('settingsDir'))!
        : '${Platform.environment['APPDATA'] ?? Directory.current.path}/XianZhun';
    return File('$dir/practice.json');
  }

  Future<void> load() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString()) as Map;
        final ref = data['a4'], span = data['octaves'];
        autoUpdate = data['autoUpdate'] is bool
            ? data['autoUpdate'] as bool
            : true;
        if (ref is num && ref >= 400 && ref <= 480) a4 = ref.toDouble();
        if (span is int && span >= 1 && span <= 4) octaves = span;
        final previous = CloudProvider.values
            .where((p) => p.name == data['cloudProvider'])
            .firstOrNull;
        provider = previous ?? CloudProvider.gemini;
        // An existing service selection keeps the older on-demand workflow.
        cloudEnabled = data['cloudEnabled'] is bool
            ? data['cloudEnabled'] as bool
            : previous != null;
        final envOnly = data['environmentOnly'];
        _environmentOnly.clear();
        if (envOnly is List) {
          _environmentOnly.addAll(
            CloudProvider.values.where((p) => envOnly.contains(p.name)),
          );
        }
      }
    } on FileSystemException {
      // Credentials and preferences have independent lifecycles.
    } on FormatException {
      // Use the defaults if an old preferences file cannot be decoded.
    } on TypeError {
      // Older versions may have written values of a different type.
    }
    await refreshKeys();
  }

  Future<void> change({
    double? reference,
    int? span,
    CloudProvider? cloudProvider,
    bool? cloudReview,
    bool? automaticUpdates,
  }) {
    if (reference != null) {
      if (!reference.isFinite || reference < 400 || reference > 480) {
        throw const FormatException('A4 频率应在 400–480 Hz 之间');
      }
      a4 = (reference * 10).round() / 10;
    }
    if (span != null) octaves = span.clamp(1, 4);
    if ((cloudProvider != null && cloudProvider != provider) ||
        (cloudReview != null && cloudReview != cloudEnabled)) {
      _revoke();
    }
    if (cloudProvider != null) provider = cloudProvider;
    if (cloudReview != null) cloudEnabled = cloudReview;
    if (automaticUpdates != null) autoUpdate = automaticUpdates;
    return _persist();
  }

  Future<void> _persist() {
    notifyListeners();
    final data = jsonEncode({
      'a4': a4,
      'octaves': octaves,
      'cloudProvider': provider.name,
      'cloudEnabled': cloudEnabled,
      'autoUpdate': autoUpdate,
      'environmentOnly': [for (final p in _environmentOnly) p.name],
    });
    final write = _writes.then((_) async {
      final file = await _file();
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.$pid.tmp');
      await temp.writeAsString(data, flush: true);
      await temp.rename(file.path);
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  @override
  void dispose() {
    _permit.revoke();
    super.dispose();
  }
}
