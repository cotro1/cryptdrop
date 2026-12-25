import 'dart:typed_data';

/// RFC 7748 X25519（纯 Dart 实现，无原生依赖，四端一致）
/// 参考：https://www.rfc-editor.org/rfc/rfc7748.html#section-5
class X25519 {
  static final BigInt _p = (BigInt.one << 255) - BigInt.from(19);
  static final BigInt _a24 = BigInt.from(121665);
  static final Uint8List _basepoint = Uint8List(32)..[0] = 9;

  /// 按 RFC 7748 对 32 字节随机私钥进行 clamp
  static Uint8List clampPrivate(Uint8List random32) {
    if (random32.length != 32) throw ArgumentError('Private key must be 32 bytes');
    final k = Uint8List.fromList(random32);
    k[0] &= 248;
    k[31] &= 127;
    k[31] |= 64;
    return k;
  }

  static Uint8List publicKey(Uint8List clampedPrivate) =>
      exchange(clampedPrivate, _basepoint);

  /// curve25519(k, u)，输入均为 32 字节小端表示
  static Uint8List exchange(Uint8List k, Uint8List u) {
    if (k.length != 32 || u.length != 32) {
      throw ArgumentError('X25519 inputs must be 32 bytes');
    }
    final x1 = _fromLittleEndian(u) % _p;
    BigInt x2 = BigInt.one;
    BigInt z2 = BigInt.zero;
    BigInt x3 = x1;
    BigInt z3 = BigInt.one;
    var swap = 0;

    for (var t = 254; t >= 0; t--) {
      final kt = (k[t >> 3] >> (t & 7)) & 1;
      swap ^= kt;
      if (swap == 1) {
        final tx = x2; x2 = x3; x3 = tx;
        final tz = z2; z2 = z3; z3 = tz;
      }
      swap = kt;

      final a = _mod(x2 + z2);
      final aa = _mod(a * a);
      final b = _mod(x2 - z2);
      final bb = _mod(b * b);
      final e = _mod(aa - bb);
      final c = _mod(x3 + z3);
      final d = _mod(x3 - z3);
      final da = _mod(d * a);
      final cb = _mod(c * b);
      x3 = _mod(da + cb);
      x3 = _mod(x3 * x3);
      z3 = _mod(da - cb);
      z3 = _mod(x1 * _mod(z3 * z3));
      x2 = _mod(aa * bb);
      z2 = _mod(e * _mod(aa + _mod(_a24 * e)));
    }
    if (swap == 1) {
      final tx = x2; x2 = x3; x3 = tx;
      final tz = z2; z2 = z3; z3 = tz;
    }
    final result = _mod(x2 * _modPow(z2, _p - BigInt.from(2)));
    return _toLittleEndian(result);
  }

  static BigInt _mod(BigInt v) => v % _p;

  static BigInt _modPow(BigInt base, BigInt exp) {
    var result = BigInt.one;
    var b = base % _p;
    var e = exp;
    while (e > BigInt.zero) {
      if ((e & BigInt.one) == BigInt.one) result = _mod(result * b);
      b = _mod(b * b);
      e >>= 1;
    }
    return result;
  }

  static BigInt _fromLittleEndian(Uint8List bytes) {
    var v = BigInt.zero;
    for (var i = bytes.length - 1; i >= 0; i--) {
      v = (v << 8) | BigInt.from(bytes[i]);
    }
    return v;
  }

  static Uint8List _toLittleEndian(BigInt v) {
    final out = Uint8List(32);
    var x = v;
    for (var i = 0; i < 32; i++) {
      out[i] = (x & BigInt.from(0xFF)).toInt();
      x >>= 8;
    }
    return out;
  }
}
