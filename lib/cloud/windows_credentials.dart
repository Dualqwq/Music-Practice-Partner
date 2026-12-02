import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'service.dart';

final class _DataBlob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> bytes;
}

// Both DPAPI functions accept a null second argument (optional description).
typedef _CryptNative =
    Int32 Function(
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_DataBlob>,
    );
typedef _Crypt =
    int Function(
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_DataBlob>,
    );

final _crypt32 = DynamicLibrary.open('crypt32.dll');
final _protect = _crypt32.lookupFunction<_CryptNative, _Crypt>(
  'CryptProtectData',
);
final _unprotect = _crypt32.lookupFunction<_CryptNative, _Crypt>(
  'CryptUnprotectData',
);
final _localFree = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)
    >('LocalFree');

Uint8List windowsProtect(
  CloudProvider provider,
  Uint8List bytes, {
  required bool encrypt,
}) {
  if (bytes.isEmpty) throw const FormatException('密钥数据为空');
  return using((arena) {
    Pointer<_DataBlob> blob(List<int> data) {
      final b = arena<_DataBlob>();
      b.ref.length = data.length;
      b.ref.bytes = arena<Uint8>(data.length);
      b.ref.bytes.asTypedList(data.length).setAll(0, data);
      return b;
    }

    final input = blob(bytes);
    final purpose = blob(utf8.encode('cn.xianyin.cloud.v1/${provider.name}'));
    final output = arena<_DataBlob>();
    try {
      // User scope. CRYPTPROTECT_UI_FORBIDDEN keeps this operation noninteractive.
      final ok = (encrypt ? _protect : _unprotect)(
        input,
        nullptr,
        purpose,
        nullptr,
        nullptr,
        1,
        output,
      );
      if (ok == 0) throw const FormatException('Windows 无法处理已加密的密钥');
      return Uint8List.fromList(
        output.ref.bytes.asTypedList(output.ref.length),
      );
    } finally {
      input.ref.bytes
          .asTypedList(input.ref.length)
          .fillRange(0, input.ref.length, 0);
      if (output.ref.bytes != nullptr) {
        output.ref.bytes
            .asTypedList(output.ref.length)
            .fillRange(0, output.ref.length, 0);
        _localFree(output.ref.bytes.cast());
      }
    }
  });
}

final _regGetValue = DynamicLibrary.open('advapi32.dll')
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Utf16>,
        Pointer<Utf16>,
        Uint32,
        Pointer<Uint32>,
        Pointer<Void>,
        Pointer<Uint32>,
      ),
      int Function(
        int,
        Pointer<Utf16>,
        Pointer<Utf16>,
        int,
        Pointer<Uint32>,
        Pointer<Void>,
        Pointer<Uint32>,
      )
    >('RegGetValueW');

// A Start-menu or portable launcher may predate a variable set by the user.
// Query only the selected provider's named value in the two environment keys.
String? windowsEnvironment(CloudProvider provider) => using((arena) {
  final name = provider.keyVariable.toNativeUtf16(allocator: arena);
  for (final (root, path) in const [
    (-2147483647, 'Environment'), // HKEY_CURRENT_USER
    (
      -2147483646,
      r'SYSTEM\CurrentControlSet\Control\Session Manager\Environment',
    ),
  ]) {
    final subkey = path.toNativeUtf16(allocator: arena);
    final size = arena<Uint32>();
    const types = 0x00000006; // RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ
    if (_regGetValue(root, subkey, name, types, nullptr, nullptr, size) != 0 ||
        size.value < 2 ||
        size.value > 131072) {
      continue;
    }
    final capacity = size.value;
    final data = arena<Uint8>(capacity);
    try {
      if (_regGetValue(root, subkey, name, types, nullptr, data.cast(), size) !=
          0) {
        continue;
      }
      final value = data.cast<Utf16>().toDartString().trim();
      if (value.isNotEmpty) return value;
    } finally {
      data.asTypedList(capacity).fillRange(0, capacity, 0);
    }
  }
  return null;
});
