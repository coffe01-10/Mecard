import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;

/// 端到端认证加密（E2EE）：
/// - 密钥派生：PBKDF2-HMAC-SHA256（100,000 次迭代，输出 64 字节 = 32B 加密密钥 + 32B MAC 密钥）
/// - 流加密：RFC 7539 ChaCha20（32B key + 12B nonce + 32-bit block counter）
/// - 完整性校验：Encrypt-then-MAC（HMAC-SHA256，覆盖魔数头 + salt + nonce + 密文）
///
/// 封包二进制布局：`[4B 'MCE1'] [16B salt] [12B nonce] [32B HMAC-SHA256] [N B ciphertext]`
class E2eeCipher {
  E2eeCipher._();

  static const _magic = <int>[0x4D, 0x43, 0x45, 0x31]; // 'MCE1'
  static const _saltLen = 16;
  static const _nonceLen = 12;
  static const _macLen = 32;
  static const _headerLen = 4 + _saltLen + _nonceLen + _macLen;
  static const _defaultIterations = 100000;

  static final _rng = Random.secure();
  static final _keyCache = <String, ({Uint8List encKey, Uint8List macKey})>{};
  static const _maxCacheEntries = 16;

  /// 清空内存密钥缓存并覆写零字节（切换档案、关闭 E2EE 或清空口令时调用）。
  static void clearKeyCache() {
    for (final entry in _keyCache.values) {
      entry.encKey.fillRange(0, entry.encKey.length, 0);
      entry.macKey.fillRange(0, entry.macKey.length, 0);
    }
    _keyCache.clear();
  }

  /// 检测字节流是否携带 Mecard E2EE (`MCE1`) 加密封装头。
  static bool isEncrypted(Uint8List bytes) =>
      bytes.length >= _headerLen &&
      bytes[0] == _magic[0] &&
      bytes[1] == _magic[1] &&
      bytes[2] == _magic[2] &&
      bytes[3] == _magic[3];

  static Uint8List _randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _rng.nextInt(256);
    }
    return out;
  }

  /// SHA-256 轮常量（FIPS 180-4）。
  static final Uint32List _sha256K = Uint32List.fromList(const <int>[
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
  ]);

  static const _sha256Iv = <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ];

  /// 零分配 SHA-256 单块压缩：以 [initState] 为初值压缩 [w][0..15]，结果写入 [outState]。
  /// 全程 32 位掩码与无符号右移，确保 Dart VM 与 Web JS 行为 100% 比特级一致。
  static void _sha256Compress(
    Uint32List initState,
    Uint32List w,
    Uint32List outState,
  ) {
    final k = _sha256K;
    for (var i = 16; i < 64; i++) {
      final w15 = w[i - 15];
      final s0 =
          ((w15 >>> 7) | (w15 << 25)) ^
          ((w15 >>> 18) | (w15 << 14)) ^
          (w15 >>> 3);
      final w2 = w[i - 2];
      final s1 =
          ((w2 >>> 17) | (w2 << 15)) ^ ((w2 >>> 19) | (w2 << 13)) ^ (w2 >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }

    var a = initState[0];
    var b = initState[1];
    var c = initState[2];
    var d = initState[3];
    var e = initState[4];
    var f = initState[5];
    var g = initState[6];
    var h = initState[7];

    for (var i = 0; i < 64; i++) {
      final s1 =
          ((e >>> 6) | (e << 26)) ^
          ((e >>> 11) | (e << 21)) ^
          ((e >>> 25) | (e << 7));
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final t1 = (h + (s1 & 0xffffffff) + ch + k[i] + w[i]) & 0xffffffff;
      final s0 =
          ((a >>> 2) | (a << 30)) ^
          ((a >>> 13) | (a << 19)) ^
          ((a >>> 22) | (a << 10));
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = ((s0 & 0xffffffff) + maj) & 0xffffffff;

      h = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }

    outState[0] = (initState[0] + a) & 0xffffffff;
    outState[1] = (initState[1] + b) & 0xffffffff;
    outState[2] = (initState[2] + c) & 0xffffffff;
    outState[3] = (initState[3] + d) & 0xffffffff;
    outState[4] = (initState[4] + e) & 0xffffffff;
    outState[5] = (initState[5] + f) & 0xffffffff;
    outState[6] = (initState[6] + g) & 0xffffffff;
    outState[7] = (initState[7] + h) & 0xffffffff;
  }

  /// 零分配、预计算 ipad/opad 中间态的 PBKDF2-HMAC-SHA256：
  /// 1) 预先压缩 64B ipad/opad 块，迭代中直接跳过首块，减半 SHA-256 压缩工作量；
  /// 2) 固定复用 Uint32List 寄存器工作区，200,000 次迭代全程 0 次堆分配。
  static ({Uint8List encKey, Uint8List macKey}) _deriveKeys(
    String passphrase,
    Uint8List salt, {
    int iterations = _defaultIterations,
  }) {
    // 缓存键使用 SHA-256 摘要，避免在静态 Map 键中长期滞留明文口令字符串。
    final cacheKey = sha256
        .convert(utf8.encode('$iterations:${base64Encode(salt)}:$passphrase'))
        .toString();
    final cached = _keyCache.remove(cacheKey);
    if (cached != null) {
      _keyCache[cacheKey] = cached;
      return cached;
    }

    final rawPass = utf8.encode(passphrase);
    final keyBlock = Uint8List(64);
    if (rawPass.length > 64) {
      keyBlock.setRange(0, 32, sha256.convert(rawPass).bytes);
    } else {
      keyBlock.setRange(0, rawPass.length, rawPass);
    }

    final iv = Uint32List.fromList(_sha256Iv);
    final w = Uint32List(64);
    final ipadState = Uint32List(8);
    final opadState = Uint32List(8);

    // 预计算 SHA256(key XOR 0x36) 与 SHA256(key XOR 0x5c) 首块中间态
    for (var i = 0; i < 16; i++) {
      final b = i * 4;
      w[i] =
          ((keyBlock[b] ^ 0x36) << 24) |
          ((keyBlock[b + 1] ^ 0x36) << 16) |
          ((keyBlock[b + 2] ^ 0x36) << 8) |
          (keyBlock[b + 3] ^ 0x36);
    }
    _sha256Compress(iv, w, ipadState);

    for (var i = 0; i < 16; i++) {
      final b = i * 4;
      w[i] =
          ((keyBlock[b] ^ 0x5c) << 24) |
          ((keyBlock[b + 1] ^ 0x5c) << 16) |
          ((keyBlock[b + 2] ^ 0x5c) << 8) |
          (keyBlock[b + 3] ^ 0x5c);
    }
    _sha256Compress(iv, w, opadState);
    keyBlock.fillRange(0, 64, 0);

    final innerHash = Uint32List(8);
    final u = Uint32List(8);
    final acc = Uint32List(8);

    Uint8List deriveBlock(int blockIndex) {
      // 首轮：HMAC(pass, salt || INT_BE(blockIndex))
      // 常规 salt 为 16 字节，salt||INT 共 20 字节（含 ipad 共 84B = 672 bit），单块即可完成。
      if (salt.length <= 51) {
        final msgLen = salt.length + 4;
        final totalBits = (64 + msgLen) * 8;
        final padded = Uint8List(64);
        padded.setRange(0, salt.length, salt);
        padded[salt.length] = (blockIndex >>> 24) & 0xff;
        padded[salt.length + 1] = (blockIndex >>> 16) & 0xff;
        padded[salt.length + 2] = (blockIndex >>> 8) & 0xff;
        padded[salt.length + 3] = blockIndex & 0xff;
        padded[msgLen] = 0x80;
        for (var i = 0; i < 14; i++) {
          final b = i * 4;
          w[i] =
              (padded[b] << 24) |
              (padded[b + 1] << 16) |
              (padded[b + 2] << 8) |
              padded[b + 3];
        }
        w[14] = 0;
        w[15] = totalBits;
        _sha256Compress(ipadState, w, innerHash);

        for (var j = 0; j < 8; j++) {
          w[j] = innerHash[j];
        }
        w[8] = 0x80000000;
        w[9] = 0;
        w[10] = 0;
        w[11] = 0;
        w[12] = 0;
        w[13] = 0;
        w[14] = 0;
        w[15] = 768; // (64 + 32) * 8
        _sha256Compress(opadState, w, u);
      } else {
        // 兼容任意超长 salt
        final saltBlock = Uint8List(salt.length + 4)
          ..setRange(0, salt.length, salt)
          ..[salt.length] = (blockIndex >>> 24) & 0xff
          ..[salt.length + 1] = (blockIndex >>> 16) & 0xff
          ..[salt.length + 2] = (blockIndex >>> 8) & 0xff
          ..[salt.length + 3] = blockIndex & 0xff;
        final first = Hmac(sha256, rawPass).convert(saltBlock).bytes;
        for (var j = 0; j < 8; j++) {
          final b = j * 4;
          u[j] =
              (first[b] << 24) |
              (first[b + 1] << 16) |
              (first[b + 2] << 8) |
              first[b + 3];
        }
      }

      for (var j = 0; j < 8; j++) {
        acc[j] = u[j];
      }

      // 主循环：每次仅做 2 次单块压缩（inner 96B + outer 96B），零堆分配
      for (var i = 1; i < iterations; i++) {
        w[0] = u[0];
        w[1] = u[1];
        w[2] = u[2];
        w[3] = u[3];
        w[4] = u[4];
        w[5] = u[5];
        w[6] = u[6];
        w[7] = u[7];
        w[8] = 0x80000000;
        w[9] = 0;
        w[10] = 0;
        w[11] = 0;
        w[12] = 0;
        w[13] = 0;
        w[14] = 0;
        w[15] = 768;
        _sha256Compress(ipadState, w, innerHash);

        w[0] = innerHash[0];
        w[1] = innerHash[1];
        w[2] = innerHash[2];
        w[3] = innerHash[3];
        w[4] = innerHash[4];
        w[5] = innerHash[5];
        w[6] = innerHash[6];
        w[7] = innerHash[7];
        w[8] = 0x80000000;
        w[9] = 0;
        w[10] = 0;
        w[11] = 0;
        w[12] = 0;
        w[13] = 0;
        w[14] = 0;
        w[15] = 768;
        _sha256Compress(opadState, w, u);

        acc[0] ^= u[0];
        acc[1] ^= u[1];
        acc[2] ^= u[2];
        acc[3] ^= u[3];
        acc[4] ^= u[4];
        acc[5] ^= u[5];
        acc[6] ^= u[6];
        acc[7] ^= u[7];
      }

      final out = Uint8List(32);
      for (var j = 0; j < 8; j++) {
        final v = acc[j];
        final b = j * 4;
        out[b] = (v >>> 24) & 0xff;
        out[b + 1] = (v >>> 16) & 0xff;
        out[b + 2] = (v >>> 8) & 0xff;
        out[b + 3] = v & 0xff;
      }
      return out;
    }

    final result = (encKey: deriveBlock(1), macKey: deriveBlock(2));
    ipadState.fillRange(0, 8, 0);
    opadState.fillRange(0, 8, 0);
    innerHash.fillRange(0, 8, 0);
    u.fillRange(0, 8, 0);
    acc.fillRange(0, 8, 0);
    w.fillRange(0, 64, 0);

    _keyCache[cacheKey] = result;
    if (_keyCache.length > _maxCacheEntries) {
      final oldest = _keyCache.remove(_keyCache.keys.first);
      if (oldest != null) {
        oldest.encKey.fillRange(0, oldest.encKey.length, 0);
        oldest.macKey.fillRange(0, oldest.macKey.length, 0);
      }
    }
    return result;
  }

  /// 对明文字节进行端到端认证加密；[passphrase] 不能为空。
  /// 直接写入最终输出缓冲并以分块流式计算 HMAC，避免大备份 3–4× 内存峰值。
  static Uint8List encrypt(
    Uint8List plaintext,
    String passphrase, {
    int iterations = _defaultIterations,
  }) {
    if (passphrase.isEmpty) {
      throw const FormatException('端到端加密口令不能为空');
    }
    final salt = _randomBytes(_saltLen);
    final nonce = _randomBytes(_nonceLen);
    final (:encKey, :macKey) = _deriveKeys(
      passphrase,
      salt,
      iterations: iterations,
    );

    final out = Uint8List(_headerLen + plaintext.length);
    out.setRange(0, 4, _magic);
    out.setRange(4, 4 + _saltLen, salt);
    out.setRange(4 + _saltLen, 4 + _saltLen + _nonceLen, nonce);
    _chacha20XorInto(encKey, nonce, 1, plaintext, out, _headerLen);

    final ciphertextView = Uint8List.sublistView(out, _headerLen);
    final mac = _computeMac(macKey, salt, nonce, ciphertextView);
    out.setRange(4 + _saltLen + _nonceLen, _headerLen, mac);
    return out;
  }

  /// 异步认证加密：在原生平台卸载到后台 Isolate 执行 PBKDF2 与流加密，避免阻塞 UI 渲染线程。
  static Future<Uint8List> encryptAsync(
    Uint8List plaintext,
    String passphrase, {
    int iterations = _defaultIterations,
  }) {
    if (passphrase.isEmpty) {
      return Future<Uint8List>.error(const FormatException('端到端加密口令不能为空'));
    }
    if (kIsWeb) {
      return Future<Uint8List>.value(
        encrypt(plaintext, passphrase, iterations: iterations),
      );
    }
    return compute(_encryptWorker, (
      bytes: plaintext,
      passphrase: passphrase,
      iterations: iterations,
    ));
  }

  /// 若检测到 `MCE1` 加密头则使用 [passphrase] 校验 MAC 并解密；非加密明文直接原样返回以兼容旧数据。
  static Uint8List decryptIfEncrypted(
    Uint8List input,
    String passphrase, {
    int iterations = _defaultIterations,
  }) {
    if (!isEncrypted(input)) return input;
    return decrypt(input, passphrase, iterations: iterations);
  }

  /// 严格解密 `MCE1` 密文并做常量时间 HMAC 校验，口令错误或篡改时抛出 [FormatException]。
  static Uint8List decrypt(
    Uint8List input,
    String passphrase, {
    int iterations = _defaultIterations,
  }) {
    if (!isEncrypted(input)) {
      throw const FormatException('数据未采用 Mecard E2EE 格式封装');
    }
    if (passphrase.isEmpty) {
      throw const FormatException('远端数据已启用端到端加密，请在 WebDAV 设置中填写加密口令');
    }
    final salt = Uint8List.sublistView(input, 4, 4 + _saltLen);
    final nonce = Uint8List.sublistView(
      input,
      4 + _saltLen,
      4 + _saltLen + _nonceLen,
    );
    final expectedMac = Uint8List.sublistView(
      input,
      4 + _saltLen + _nonceLen,
      _headerLen,
    );
    final ciphertext = Uint8List.sublistView(input, _headerLen);
    final (:encKey, :macKey) = _deriveKeys(
      passphrase,
      salt,
      iterations: iterations,
    );
    final actualMac = _computeMac(macKey, salt, nonce, ciphertext);
    if (!_constantTimeEquals(expectedMac, actualMac)) {
      throw const FormatException('端到端解密失败：加密口令错误或远端数据已被篡改');
    }
    return _chacha20Xor(encKey, nonce, 1, ciphertext);
  }

  /// 异步严格解密：在原生平台卸载到后台 Isolate，防止批量下载媒体或大备份时阻塞主线程。
  static Future<Uint8List> decryptAsync(
    Uint8List input,
    String passphrase, {
    int iterations = _defaultIterations,
  }) {
    if (!isEncrypted(input)) {
      return Future<Uint8List>.error(
        const FormatException('数据未采用 Mecard E2EE 格式封装'),
      );
    }
    if (passphrase.isEmpty) {
      return Future<Uint8List>.error(
        const FormatException('远端数据已启用端到端加密，请在 WebDAV 设置中填写加密口令'),
      );
    }
    if (kIsWeb) {
      return Future<Uint8List>.sync(
        () => decrypt(input, passphrase, iterations: iterations),
      );
    }
    return compute(_decryptWorker, (
      bytes: input,
      passphrase: passphrase,
      iterations: iterations,
    ));
  }

  static Uint8List _computeMac(
    Uint8List macKey,
    Uint8List salt,
    Uint8List nonce,
    Uint8List ciphertext,
  ) {
    // 分块流式 HMAC，避免再次分配与密文等大的连续字节缓冲。
    Digest? digest;
    final outSink = ChunkedConversionSink<Digest>.withCallback((chunks) {
      digest = chunks.single;
    });
    final macSink = Hmac(sha256, macKey).startChunkedConversion(outSink);
    macSink.add(_magic);
    macSink.add(salt);
    macSink.add(nonce);
    const chunkSize = 256 * 1024;
    for (var offset = 0; offset < ciphertext.length; offset += chunkSize) {
      final end = offset + chunkSize < ciphertext.length
          ? offset + chunkSize
          : ciphertext.length;
      macSink.add(Uint8List.sublistView(ciphertext, offset, end));
    }
    macSink.close();
    return Uint8List.fromList(digest!.bytes);
  }

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static int _readU32LE(Uint8List data, int offset) =>
      data[offset] |
      (data[offset + 1] << 8) |
      (data[offset + 2] << 16) |
      (data[offset + 3] << 24);

  /// RFC 7539 ChaCha20 流密码异或（支持任意长度输入）。
  static Uint8List _chacha20Xor(
    Uint8List key,
    Uint8List nonce,
    int initialCounter,
    Uint8List input,
  ) {
    final out = Uint8List(input.length);
    _chacha20XorInto(key, nonce, initialCounter, input, out, 0);
    return out;
  }

  /// 将 ChaCha20 异或结果直接写入目标缓冲 `out[outOffset..]`；
  /// 全部 16 个状态字在寄存器局部变量中完成 20 轮混合，消除循环内 Uint32List 索引读写开销。
  static void _chacha20XorInto(
    Uint8List key,
    Uint8List nonce,
    int initialCounter,
    Uint8List input,
    Uint8List out,
    int outOffset,
  ) {
    const s0 = 0x61707865;
    const s1 = 0x3320646e;
    const s2 = 0x79622d32;
    const s3 = 0x6b206574;
    final s4 = _readU32LE(key, 0);
    final s5 = _readU32LE(key, 4);
    final s6 = _readU32LE(key, 8);
    final s7 = _readU32LE(key, 12);
    final s8 = _readU32LE(key, 16);
    final s9 = _readU32LE(key, 20);
    final s10 = _readU32LE(key, 24);
    final s11 = _readU32LE(key, 28);
    final s13 = _readU32LE(nonce, 0);
    final s14 = _readU32LE(nonce, 4);
    final s15 = _readU32LE(nonce, 8);

    final keystream = Uint8List(64);
    final ksView = ByteData.sublistView(keystream);

    var counter = initialCounter;
    var offset = 0;
    final len = input.length;
    while (offset < len) {
      final s12 = counter & 0xffffffff;
      var x0 = s0, x1 = s1, x2 = s2, x3 = s3;
      var x4 = s4, x5 = s5, x6 = s6, x7 = s7;
      var x8 = s8, x9 = s9, x10 = s10, x11 = s11;
      var x12 = s12, x13 = s13, x14 = s14, x15 = s15;

      for (var r = 0; r < 10; r++) {
        // 列轮
        x0 = (x0 + x4) & 0xffffffff;
        x12 ^= x0;
        x12 = ((x12 << 16) | (x12 >>> 16)) & 0xffffffff;
        x8 = (x8 + x12) & 0xffffffff;
        x4 ^= x8;
        x4 = ((x4 << 12) | (x4 >>> 20)) & 0xffffffff;
        x0 = (x0 + x4) & 0xffffffff;
        x12 ^= x0;
        x12 = ((x12 << 8) | (x12 >>> 24)) & 0xffffffff;
        x8 = (x8 + x12) & 0xffffffff;
        x4 ^= x8;
        x4 = ((x4 << 7) | (x4 >>> 25)) & 0xffffffff;

        x1 = (x1 + x5) & 0xffffffff;
        x13 ^= x1;
        x13 = ((x13 << 16) | (x13 >>> 16)) & 0xffffffff;
        x9 = (x9 + x13) & 0xffffffff;
        x5 ^= x9;
        x5 = ((x5 << 12) | (x5 >>> 20)) & 0xffffffff;
        x1 = (x1 + x5) & 0xffffffff;
        x13 ^= x1;
        x13 = ((x13 << 8) | (x13 >>> 24)) & 0xffffffff;
        x9 = (x9 + x13) & 0xffffffff;
        x5 ^= x9;
        x5 = ((x5 << 7) | (x5 >>> 25)) & 0xffffffff;

        x2 = (x2 + x6) & 0xffffffff;
        x14 ^= x2;
        x14 = ((x14 << 16) | (x14 >>> 16)) & 0xffffffff;
        x10 = (x10 + x14) & 0xffffffff;
        x6 ^= x10;
        x6 = ((x6 << 12) | (x6 >>> 20)) & 0xffffffff;
        x2 = (x2 + x6) & 0xffffffff;
        x14 ^= x2;
        x14 = ((x14 << 8) | (x14 >>> 24)) & 0xffffffff;
        x10 = (x10 + x14) & 0xffffffff;
        x6 ^= x10;
        x6 = ((x6 << 7) | (x6 >>> 25)) & 0xffffffff;

        x3 = (x3 + x7) & 0xffffffff;
        x15 ^= x3;
        x15 = ((x15 << 16) | (x15 >>> 16)) & 0xffffffff;
        x11 = (x11 + x15) & 0xffffffff;
        x7 ^= x11;
        x7 = ((x7 << 12) | (x7 >>> 20)) & 0xffffffff;
        x3 = (x3 + x7) & 0xffffffff;
        x15 ^= x3;
        x15 = ((x15 << 8) | (x15 >>> 24)) & 0xffffffff;
        x11 = (x11 + x15) & 0xffffffff;
        x7 ^= x11;
        x7 = ((x7 << 7) | (x7 >>> 25)) & 0xffffffff;

        // 对角轮
        x0 = (x0 + x5) & 0xffffffff;
        x15 ^= x0;
        x15 = ((x15 << 16) | (x15 >>> 16)) & 0xffffffff;
        x10 = (x10 + x15) & 0xffffffff;
        x5 ^= x10;
        x5 = ((x5 << 12) | (x5 >>> 20)) & 0xffffffff;
        x0 = (x0 + x5) & 0xffffffff;
        x15 ^= x0;
        x15 = ((x15 << 8) | (x15 >>> 24)) & 0xffffffff;
        x10 = (x10 + x15) & 0xffffffff;
        x5 ^= x10;
        x5 = ((x5 << 7) | (x5 >>> 25)) & 0xffffffff;

        x1 = (x1 + x6) & 0xffffffff;
        x12 ^= x1;
        x12 = ((x12 << 16) | (x12 >>> 16)) & 0xffffffff;
        x11 = (x11 + x12) & 0xffffffff;
        x6 ^= x11;
        x6 = ((x6 << 12) | (x6 >>> 20)) & 0xffffffff;
        x1 = (x1 + x6) & 0xffffffff;
        x12 ^= x1;
        x12 = ((x12 << 8) | (x12 >>> 24)) & 0xffffffff;
        x11 = (x11 + x12) & 0xffffffff;
        x6 ^= x11;
        x6 = ((x6 << 7) | (x6 >>> 25)) & 0xffffffff;

        x2 = (x2 + x7) & 0xffffffff;
        x13 ^= x2;
        x13 = ((x13 << 16) | (x13 >>> 16)) & 0xffffffff;
        x8 = (x8 + x13) & 0xffffffff;
        x7 ^= x8;
        x7 = ((x7 << 12) | (x7 >>> 20)) & 0xffffffff;
        x2 = (x2 + x7) & 0xffffffff;
        x13 ^= x2;
        x13 = ((x13 << 8) | (x13 >>> 24)) & 0xffffffff;
        x8 = (x8 + x13) & 0xffffffff;
        x7 ^= x8;
        x7 = ((x7 << 7) | (x7 >>> 25)) & 0xffffffff;

        x3 = (x3 + x4) & 0xffffffff;
        x14 ^= x3;
        x14 = ((x14 << 16) | (x14 >>> 16)) & 0xffffffff;
        x9 = (x9 + x14) & 0xffffffff;
        x4 ^= x9;
        x4 = ((x4 << 12) | (x4 >>> 20)) & 0xffffffff;
        x3 = (x3 + x4) & 0xffffffff;
        x14 ^= x3;
        x14 = ((x14 << 8) | (x14 >>> 24)) & 0xffffffff;
        x9 = (x9 + x14) & 0xffffffff;
        x4 ^= x9;
        x4 = ((x4 << 7) | (x4 >>> 25)) & 0xffffffff;
      }

      ksView.setUint32(0, (x0 + s0) & 0xffffffff, Endian.little);
      ksView.setUint32(4, (x1 + s1) & 0xffffffff, Endian.little);
      ksView.setUint32(8, (x2 + s2) & 0xffffffff, Endian.little);
      ksView.setUint32(12, (x3 + s3) & 0xffffffff, Endian.little);
      ksView.setUint32(16, (x4 + s4) & 0xffffffff, Endian.little);
      ksView.setUint32(20, (x5 + s5) & 0xffffffff, Endian.little);
      ksView.setUint32(24, (x6 + s6) & 0xffffffff, Endian.little);
      ksView.setUint32(28, (x7 + s7) & 0xffffffff, Endian.little);
      ksView.setUint32(32, (x8 + s8) & 0xffffffff, Endian.little);
      ksView.setUint32(36, (x9 + s9) & 0xffffffff, Endian.little);
      ksView.setUint32(40, (x10 + s10) & 0xffffffff, Endian.little);
      ksView.setUint32(44, (x11 + s11) & 0xffffffff, Endian.little);
      ksView.setUint32(48, (x12 + s12) & 0xffffffff, Endian.little);
      ksView.setUint32(52, (x13 + s13) & 0xffffffff, Endian.little);
      ksView.setUint32(56, (x14 + s14) & 0xffffffff, Endian.little);
      ksView.setUint32(60, (x15 + s15) & 0xffffffff, Endian.little);

      final blockLen = (len - offset) < 64 ? (len - offset) : 64;
      final base = outOffset + offset;
      for (var i = 0; i < blockLen; i++) {
        out[base + i] = input[offset + i] ^ keystream[i];
      }
      offset += blockLen;
      counter++;
    }
  }
}

Uint8List _encryptWorker(
  ({Uint8List bytes, String passphrase, int iterations}) input,
) => E2eeCipher.encrypt(
  input.bytes,
  input.passphrase,
  iterations: input.iterations,
);

Uint8List _decryptWorker(
  ({Uint8List bytes, String passphrase, int iterations}) input,
) => E2eeCipher.decrypt(
  input.bytes,
  input.passphrase,
  iterations: input.iterations,
);
