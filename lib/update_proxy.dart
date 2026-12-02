import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

final class _InternetProxy extends Struct {
  @Int32()
  external int autoDetect;
  external Pointer<Utf16> autoConfigUrl;
  external Pointer<Utf16> server;
  external Pointer<Utf16> bypass;
}

/// Windows uses either one endpoint or a semicolon-separated endpoint per scheme.
String manualUpdateProxy(Uri url, String servers, String bypass) {
  for (final rule in bypass.toLowerCase().split(RegExp(r'[;\s]+'))) {
    if (rule.isEmpty) continue;
    if (rule == '<local>' && !url.host.contains('.')) return 'DIRECT';
    final pattern = rule.split('*').map(RegExp.escape).join('.*');
    final matcher = RegExp(
      '^$pattern'
      r'$',
    );
    if (matcher.hasMatch(url.host) ||
        matcher.hasMatch('${url.host}:${url.port}')) {
      return 'DIRECT';
    }
  }
  String? shared, selected;
  for (final entry in servers.split(RegExp(r'[;\s]+'))) {
    if (entry.isEmpty) continue;
    final divider = entry.indexOf('=');
    if (divider < 0) {
      shared ??= entry;
    } else if (entry.substring(0, divider).toLowerCase() == url.scheme) {
      selected = entry.substring(divider + 1);
    }
  }
  final value = selected ?? shared;
  if (value == null || value.isEmpty) return 'DIRECT';
  final endpoint = Uri.tryParse(
    value.contains('://') ? value : 'http://$value',
  );
  if (endpoint == null ||
      endpoint.scheme != 'http' ||
      endpoint.host.isEmpty ||
      endpoint.userInfo.isNotEmpty ||
      (endpoint.path.isNotEmpty && endpoint.path != '/') ||
      endpoint.hasQuery ||
      endpoint.hasFragment) {
    return 'DIRECT';
  }
  final host = endpoint.host.contains(':')
      ? '[${endpoint.host}]'
      : endpoint.host;
  return 'PROXY $host:${endpoint.port}';
}

/// Dart reads proxy environment variables. Windows desktop applications also
/// inherit the current user's manual Internet Options proxy via WinHTTP.
String Function(Uri) updateProxyLookup() {
  if (!Platform.isWindows ||
      [
        'https_proxy',
        'HTTPS_PROXY',
        'no_proxy',
        'NO_PROXY',
      ].any((key) => (Platform.environment[key] ?? '').isNotEmpty)) {
    return HttpClient.findProxyFromEnvironment;
  }
  final read = DynamicLibrary.open('winhttp.dll')
      .lookupFunction<
        Int32 Function(Pointer<_InternetProxy>),
        int Function(Pointer<_InternetProxy>)
      >('WinHttpGetIEProxyConfigForCurrentUser');
  final free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('GlobalFree');
  final data = calloc<_InternetProxy>();
  try {
    if (read(data) == 0 || data.ref.server == nullptr) {
      return HttpClient.findProxyFromEnvironment;
    }
    final servers = data.ref.server.toDartString();
    final bypass = data.ref.bypass == nullptr
        ? ''
        : data.ref.bypass.toDartString();
    return (url) => manualUpdateProxy(url, servers, bypass);
  } finally {
    for (final member in [
      data.ref.autoConfigUrl,
      data.ref.server,
      data.ref.bypass,
    ]) {
      if (member != nullptr) free(member.cast());
    }
    calloc.free(data);
  }
}
