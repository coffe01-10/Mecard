import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 原生端系统密钥库抽象：
/// - Android：通过 MethodChannel 调用系统 AndroidKeyStore（AES-256-GCM 硬件/系统密钥）。
/// - iOS：通过 MethodChannel 调用系统钥匙串（Keychain）。
/// - Windows：通过 FFI 调用系统 DPAPI（`CryptProtectData` / `CryptUnprotectData`）按当前用户凭据加密落盘。
/// - macOS：通过系统 Keychain（`security`）保存。
/// - Linux：优先调用系统 Secret Service（`secret-tool`），不可用时退回会话内存。
abstract final class SecureCredentials {
  static const _channel = MethodChannel('mecard/secure_storage');
  static const _serviceName = 'dev.mecard.mecard';
  static final _memoryFallback = <String, String>{};

  /// 允许单元测试替换存储目录（仅 Windows DPAPI 密文文件使用）。
  @visibleForTesting
  static Future<Directory?> Function()? debugDirectoryProvider;

  static bool get usesPersistentKeychain =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux;

  static String get storageLabel {
    if (Platform.isAndroid) return 'Android 系统密钥库（AndroidKeyStore AES-GCM 加密）';
    if (Platform.isIOS) return 'iOS 系统钥匙串（Keychain）';
    if (Platform.isWindows) return 'Windows 系统凭据保护（DPAPI 当前用户加密）';
    if (Platform.isMacOS) return 'macOS 系统钥匙串（Keychain）';
    if (Platform.isLinux) return 'Linux 系统密钥环（Secret Service）';
    return '当前会话内存';
  }

  static final _macKeySanitizeRe = RegExp(r'[^A-Za-z0-9_.-]');

  static String _macSafeKey(String key) =>
      key.replaceAll(_macKeySanitizeRe, '_');

  static Future<bool> write(String key, String value) async {
    if (value.isEmpty) {
      await delete(key);
      return true;
    }
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await _channel.invokeMethod<void>('write', {
          'key': key,
          'value': value,
        });
        _memoryFallback.remove(key);
        return true;
      }
      if (Platform.isWindows) {
        final encrypted = _WindowsDpapi.protect(utf8.encode(value));
        if (encrypted != null) {
          final file = await _windowsSecretFile(key);
          if (file != null) {
            await file.writeAsBytes(encrypted, flush: true);
            _memoryFallback.remove(key);
            return true;
          }
        }
      }
      if (Platform.isMacOS) {
        // 通过 stdin 的 `security -i` 交互模式写入，避免明文口令暴露在进程命令行参数（ps）中。
        final escaped = value
            .replaceAll(r'\', r'\\')
            .replaceAll('"', r'\"')
            .replaceAll('\n', r'\n')
            .replaceAll('\r', r'\r');
        final safeKey = _macSafeKey(key);
        final proc = await Process.start('security', ['-i']);
        proc.stdin.writeln(
          'add-generic-password -U -s "$_serviceName" -a "$safeKey" -w "$escaped"',
        );
        await proc.stdin.close();
        if (await proc.exitCode == 0) {
          _memoryFallback.remove(key);
          return true;
        }
      }
      if (Platform.isLinux) {
        final proc = await Process.start('secret-tool', [
          'store',
          '--label=Mecard $key',
          'service',
          _serviceName,
          'account',
          key,
        ]);
        proc.stdin.write(value);
        await proc.stdin.close();
        if (await proc.exitCode == 0) {
          _memoryFallback.remove(key);
          return true;
        }
      }
    } catch (_) {
      // 平台密钥服务暂不可用（如无插件单元测试或无密钥环桌面环境）时仅驻留内存，绝不写明文入库。
    }
    _memoryFallback[key] = value;
    return false;
  }

  static Future<String?> read(String key) async {
    if (_memoryFallback.containsKey(key)) return _memoryFallback[key];
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        return await _channel.invokeMethod<String>('read', {'key': key});
      }
      if (Platform.isWindows) {
        final file = await _windowsSecretFile(key);
        if (file == null || !await file.exists()) return null;
        final raw = await file.readAsBytes();
        final plain = _WindowsDpapi.unprotect(raw);
        return plain == null ? null : utf8.decode(plain);
      }
      if (Platform.isMacOS) {
        final safeKey = _macSafeKey(key);
        for (final candidate in [safeKey, if (safeKey != key) key]) {
          final res = await Process.run('security', [
            'find-generic-password',
            '-w',
            '-s',
            _serviceName,
            '-a',
            candidate,
          ]);
          if (res.exitCode == 0) {
            // 仅去除命令行输出末尾的换行符，保留密码本身末尾可能存在的合法空格。
            return (res.stdout as String).replaceFirst(RegExp(r'\r?\n$'), '');
          }
        }
        return null;
      }
      if (Platform.isLinux) {
        final res = await Process.run('secret-tool', [
          'lookup',
          'service',
          _serviceName,
          'account',
          key,
        ]);
        if (res.exitCode == 0) {
          return (res.stdout as String).replaceFirst(RegExp(r'\r?\n$'), '');
        }
        return null;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static Future<void> delete(String key) async {
    _memoryFallback.remove(key);
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await _channel.invokeMethod<void>('delete', {'key': key});
        return;
      }
      if (Platform.isWindows) {
        final file = await _windowsSecretFile(key);
        if (file != null && await file.exists()) {
          await file.delete();
        }
        return;
      }
      if (Platform.isMacOS) {
        final safeKey = _macSafeKey(key);
        for (final candidate in [safeKey, if (safeKey != key) key]) {
          await Process.run('security', [
            'delete-generic-password',
            '-s',
            _serviceName,
            '-a',
            candidate,
          ]);
        }
        return;
      }
      if (Platform.isLinux) {
        await Process.run('secret-tool', [
          'clear',
          'service',
          _serviceName,
          'account',
          key,
        ]);
      }
    } catch (_) {}
  }

  static Future<File?> _windowsSecretFile(String key) async {
    try {
      final dir = debugDirectoryProvider != null
          ? await debugDirectoryProvider!()
          : await getApplicationSupportDirectory();
      if (dir == null) return null;
      await dir.create(recursive: true);
      final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
      return File(p.join(dir.path, 'mecard_cred_$safe.dpapi'));
    } catch (_) {
      return null;
    }
  }
}

final class _CryptoDataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _LocalAllocNative = Pointer<Void> Function(
  Uint32 uFlags,
  IntPtr uBytes,
);
typedef _LocalAllocDart = Pointer<Void> Function(int uFlags, int uBytes);
typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void> hMem);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void> hMem);

typedef _CryptProtectNative = Int32 Function(
  Pointer<_CryptoDataBlob> pDataIn,
  Pointer<Void> szDataDescr,
  Pointer<_CryptoDataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_CryptoDataBlob> pDataOut,
);
typedef _CryptProtectDart = int Function(
  Pointer<_CryptoDataBlob> pDataIn,
  Pointer<Void> szDataDescr,
  Pointer<_CryptoDataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_CryptoDataBlob> pDataOut,
);

typedef _CryptUnprotectNative = Int32 Function(
  Pointer<_CryptoDataBlob> pDataIn,
  Pointer<Pointer<Void>> ppszDataDescr,
  Pointer<_CryptoDataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_CryptoDataBlob> pDataOut,
);
typedef _CryptUnprotectDart = int Function(
  Pointer<_CryptoDataBlob> pDataIn,
  Pointer<Pointer<Void>> ppszDataDescr,
  Pointer<_CryptoDataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_CryptoDataBlob> pDataOut,
);

/// 基于 Windows 原生 `crypt32.dll` DPAPI 加密/解密字节，零第三方插件依赖。
abstract final class _WindowsDpapi {
  static const _lptr = 0x0040;
  static const _uiForbidden = 0x01;

  static DynamicLibrary? _crypt32;
  static DynamicLibrary? _kernel32;
  static _LocalAllocDart? _localAlloc;
  static _LocalFreeDart? _localFree;
  static _CryptProtectDart? _protect;
  static _CryptUnprotectDart? _unprotect;

  static bool _ensureLoaded() {
    if (_protect != null) return true;
    try {
      _kernel32 = DynamicLibrary.open('kernel32.dll');
      _crypt32 = DynamicLibrary.open('crypt32.dll');
      _localAlloc = _kernel32!
          .lookupFunction<_LocalAllocNative, _LocalAllocDart>('LocalAlloc');
      _localFree = _kernel32!.lookupFunction<_LocalFreeNative, _LocalFreeDart>(
        'LocalFree',
      );
      _protect = _crypt32!
          .lookupFunction<_CryptProtectNative, _CryptProtectDart>(
            'CryptProtectData',
          );
      _unprotect = _crypt32!
          .lookupFunction<_CryptUnprotectNative, _CryptUnprotectDart>(
            'CryptUnprotectData',
          );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Uint8List? protect(List<int> plainBytes) {
    if (!_ensureLoaded()) return null;
    final inBlob = _localAlloc!(
      _lptr,
      sizeOf<_CryptoDataBlob>(),
    ).cast<_CryptoDataBlob>();
    final outBlob = _localAlloc!(
      _lptr,
      sizeOf<_CryptoDataBlob>(),
    ).cast<_CryptoDataBlob>();
    final inBuf = _localAlloc!(
      _lptr,
      plainBytes.isEmpty ? 1 : plainBytes.length,
    ).cast<Uint8>();
    try {
      inBuf.asTypedList(plainBytes.length).setAll(0, plainBytes);
      inBlob.ref.cbData = plainBytes.length;
      inBlob.ref.pbData = inBuf;
      final ok = _protect!(
        inBlob,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        _uiForbidden,
        outBlob,
      );
      if (ok == 0) return null;
      final outPtr = outBlob.ref.pbData;
      final length = outBlob.ref.cbData;
      try {
        return Uint8List.fromList(outPtr.asTypedList(length));
      } finally {
        if (outPtr != nullptr) _localFree!(outPtr.cast<Void>());
      }
    } finally {
      _localFree!(inBuf.cast<Void>());
      _localFree!(inBlob.cast<Void>());
      _localFree!(outBlob.cast<Void>());
    }
  }

  static Uint8List? unprotect(List<int> cipherBytes) {
    if (!_ensureLoaded() || cipherBytes.isEmpty) return null;
    final inBlob = _localAlloc!(
      _lptr,
      sizeOf<_CryptoDataBlob>(),
    ).cast<_CryptoDataBlob>();
    final outBlob = _localAlloc!(
      _lptr,
      sizeOf<_CryptoDataBlob>(),
    ).cast<_CryptoDataBlob>();
    final inBuf = _localAlloc!(_lptr, cipherBytes.length).cast<Uint8>();
    try {
      inBuf.asTypedList(cipherBytes.length).setAll(0, cipherBytes);
      inBlob.ref.cbData = cipherBytes.length;
      inBlob.ref.pbData = inBuf;
      final ok = _unprotect!(
        inBlob,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        _uiForbidden,
        outBlob,
      );
      if (ok == 0) return null;
      final outPtr = outBlob.ref.pbData;
      final length = outBlob.ref.cbData;
      try {
        return Uint8List.fromList(outPtr.asTypedList(length));
      } finally {
        if (outPtr != nullptr) _localFree!(outPtr.cast<Void>());
      }
    } finally {
      _localFree!(inBuf.cast<Void>());
      _localFree!(inBlob.cast<Void>());
      _localFree!(outBlob.cast<Void>());
    }
  }
}
