import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'service.dart';
import 'windows_credentials.dart';

abstract interface class CredentialStore {
  Future<String?> read(CloudProvider provider);
  Future<void> write(CloudProvider provider, String key);
  Future<void> remove(CloudProvider provider);
  String? environment(CloudProvider provider);
}

class SystemCredentialStore implements CredentialStore {
  SystemCredentialStore({Directory? directory}) : _directory = directory;
  final Directory? _directory;
  static const _channel = MethodChannel('cn.xianyin/credentials');
  static int _nextWrite = 0;

  Future<File> _file(CloudProvider provider) async {
    String? base = _directory?.path;
    if (base == null && Platform.isWindows) {
      final home =
          Platform.environment['LOCALAPPDATA'] ??
          Platform.environment['APPDATA'];
      if (home != null && home.isNotEmpty) base = '$home/XianZhun/credentials';
    }
    if (base == null && Platform.isAndroid) {
      base = await _channel.invokeMethod<String>('directory');
    }
    if (base == null) throw const FormatException('此设备的系统密钥存储不可用');
    return File('$base/${provider.name}.keybin');
  }

  @override
  String? environment(CloudProvider provider) {
    final inherited = Platform.environment[provider.keyVariable]?.trim();
    if (inherited != null && inherited.isNotEmpty) return inherited;
    return Platform.isWindows ? windowsEnvironment(provider) : null;
  }

  Future<Uint8List> _crypt(
    CloudProvider provider,
    Uint8List bytes, {
    required bool encrypt,
  }) async {
    if (Platform.isWindows) {
      return windowsProtect(provider, bytes, encrypt: encrypt);
    }
    if (Platform.isAndroid) {
      final result = await _channel.invokeMethod<Uint8List>(
        encrypt ? 'seal' : 'open',
        {'provider': provider.name, 'bytes': bytes},
      );
      if (result != null) return result;
    }
    throw const FormatException('系统密钥存储不可用');
  }

  @override
  Future<String?> read(CloudProvider provider) async {
    final file = await _file(provider);
    late final Uint8List sealed;
    try {
      sealed = await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
    final clear = await _crypt(provider, sealed, encrypt: false);
    try {
      return utf8.decode(clear);
    } finally {
      // DPAPI returns an owned buffer. Android's reply is a read-only view
      // backed by the Flutter engine's platform message.
      if (Platform.isWindows) clear.fillRange(0, clear.length, 0);
    }
  }

  @override
  Future<void> write(CloudProvider provider, String key) async {
    final file = await _file(provider);
    final clear = utf8.encode(key);
    late final Uint8List sealed;
    try {
      sealed = await _crypt(provider, clear, encrypt: true);
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.$pid.${_nextWrite++}.tmp');
    try {
      await temp.writeAsBytes(sealed, flush: true);
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  @override
  Future<void> remove(CloudProvider provider) async {
    final file = await _file(provider);
    try {
      await file.delete();
    } on PathNotFoundException {
      return;
    }
  }
}
