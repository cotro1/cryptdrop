import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:cryptography/cryptography.dart';

import 'protocol.dart';
import 'x25519.dart' as x25519_dart;

/// 一端在握手阶段生成的临时参数（通过信令明文交换，均非秘密）
class CdLocalParams {
  final CdKeyMode mode;
  final Uint8List salt; // 16 bytes
  final Uint8List? privateKey; // X25519 clamp 后的 32 字节私钥（仅 ecdh 模式）
  final Uint8List? publicKey; // 32 字节公钥

  CdLocalParams._(this.mode, this.salt, this.privateKey, this.publicKey);

  factory CdLocalParams.create(CdKeyMode mode) {
    final salt = CdUtil.randomBytes(16);
    if (mode == CdKeyMode.ecdh) {
      final priv = x25519_dart.X25519.clampPrivate(CdUtil.randomBytes(32));
      return CdLocalParams._(mode, salt, priv, x25519_dart.X25519.publicKey(priv));
    }
    return CdLocalParams._(mode, salt, null, null);
  }

  Map<String, String> toSignal({String? sessionIdHex}) => {
        'k': 'params',
        'mode': mode.wireName,
        'salt': base64.encode(salt),
        if (publicKey != null) 'pub': base64.encode(publicKey!),
        if (sessionIdHex != null) 'sessionId': sessionIdHex,
      };
}

class CdRemoteParams {
  final CdKeyMode mode;
  final Uint8List salt;
  final Uint8List? publicKey;
  final Uint8List sessionId;

  CdRemoteParams({
    required this.mode,
    required this.salt,
    required this.publicKey,
    required this.sessionId,
  });

  static CdRemoteParams? fromSignal(Map<String, dynamic> data) {
    if (data['k'] != 'params') return null;
    final salt = Uint8List.fromList(base64.decode(data['salt'] as String));
    final pubStr = data['pub'] as String?;
    final sidStr = data['sessionId'] as String?;
    if (sidStr == null || sidStr.length != 16) return null;
    return CdRemoteParams(
      mode: CdKeyModeExt.fromWire(data['mode'] as String? ?? 'password'),
      salt: salt,
      publicKey: pubStr == null ? null : Uint8List.fromList(base64.decode(pubStr)),
      sessionId: Uint8List.fromList(hex.decode(sidStr)),
    );
  }
}

/// 派生出来的会话密钥与加密引擎
class CdCryptoSession {
  final SecretKey _key;
  final Uint8List _sessionNonce;
  final Uint8List sessionId;
  final String fingerprint; // 密钥指纹（展示用，供人工核对）
  final String? sas; // ecdh 模式 6 位安全码
  static final AesGcm _gcm = AesGcm.with256bits();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac(Sha256()), outputLength: 64);
  static final Pbkdf2 _pbkdf2 =
      Pbkdf2(macAlgorithm: Hmac(Sha256()), iterations: 120000, bits: 256);

  CdCryptoSession._(this._key, this._sessionNonce, this.sessionId, this.fingerprint, this.sas);

  /// 双方根据本地参数 + 对端参数派生完全相同的密钥
  static Future<CdCryptoSession> derive({
    required CdLocalParams local,
    required CdRemoteParams remote,
    required String room,
    String password = '',
    String pskBase32 = '',
  }) async {
    if (local.mode != remote.mode) {
      throw StateError('密钥模式不一致：本地 ${local.mode.label}，对端 ${remote.mode.label}');
    }
    final a = local.salt;
    final b = remote.salt;
    final saltConcat = _orderedConcat(a, b);
    List<int> ikm;
    List<int> hkdfSalt;
    List<int> info;
    String? sas;

    switch (local.mode) {
      case CdKeyMode.password:
        if (password.isEmpty) throw StateError('请输入共享口令');
        final stretched = await _pbkdf2.deriveKey(
          secretKey: SecretKey(utf8.encode(password)),
          nonce: utf8.encode('$room|${hex.encode(saltConcat)}'),
        );
        ikm = await stretched.extractBytes();
        hkdfSalt = saltConcat;
        info = utf8.encode('CryptDrop-v1-password');
        break;

      case CdKeyMode.ecdh:
        final peerPub = remote.publicKey;
        if (local.publicKey == null || local.privateKey == null || peerPub == null) {
          throw StateError('X25519 参数不完整');
        }
        final shared = x25519_dart.X25519.exchange(local.privateKey!, peerPub);
        final transcript = sha256Concat(_orderedConcat(local.publicKey!, peerPub), saltConcat);
        ikm = [...shared, ...transcript];
        hkdfSalt = transcript;
        info = utf8.encode('CryptDrop-v1-ecdh');
        final sasDigest = sha256Concat(transcript, utf8.encode('sas'));
        // 按 PROTOCOL.md：SHA256(transcript || "sas") 前 4 字节按大端整数取模 1000000。
        final num = (sasDigest[0] << 24) | (sasDigest[1] << 16) | (sasDigest[2] << 8) | sasDigest[3];
        sas = (num % 1000000).toString().padLeft(6, '0');
        break;

      case CdKeyMode.preshared:
        final psk = CdUtil.decodeBase32(pskBase32);
        if (psk == null || psk.length != 32) {
          throw StateError('预共享密钥无效：需要 52 字符 Base32（32 字节）');
        }
        ikm = psk;
        hkdfSalt = saltConcat;
        info = utf8.encode('CryptDrop-v1-psk');
        break;
    }

    final expanded = await _hkdf.deriveKey(
      secretKey: SecretKey(ikm),
      nonce: hkdfSalt,
      info: info,
    );
    final bytes = await expanded.extractBytes();
    final key = SecretKey(bytes.sublist(0, 32));
    final sessionNonce = Uint8List.fromList(bytes.sublist(32, 36));
    final fingerprint = hex.encode(bytes.sublist(36, 48)).toUpperCase();
    return CdCryptoSession._(key, sessionNonce, remote.sessionId, fingerprint, sas);
  }

  /// 每个包使用唯一 nonce：sessionNonce(4) || 0x01 || seq(4) || 0x00*3
  Uint8List _nonce(int seq) {
    final n = Uint8List(12);
    n.setRange(0, 4, _sessionNonce);
    n[4] = 0x01;
    n[5] = (seq >> 24) & 0xFF;
    n[6] = (seq >> 16) & 0xFF;
    n[7] = (seq >> 8) & 0xFF;
    n[8] = seq & 0xFF;
    return n;
  }

  /// 线上格式 = cipherText || MAC(16B)
  Future<Uint8List> encrypt(List<int> plaintext, CdPacket header) async {
    final box = await _gcm.encrypt(
      plaintext,
      secretKey: _key,
      nonce: _nonce(header.seq),
      aad: header.aad(),
    );
    return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  }

  Future<Uint8List> decrypt(List<int> ciphertext, CdPacket header) async {
    if (ciphertext.length < CdProto.gcmTagLength) {
      throw StateError('密文过短，认证失败');
    }
    final tag = ciphertext.sublist(ciphertext.length - CdProto.gcmTagLength);
    final ct = ciphertext.sublist(0, ciphertext.length - CdProto.gcmTagLength);
    final plain = await _gcm.decrypt(
      SecretBox(ct, nonce: _nonce(header.seq), mac: Mac(tag)),
      secretKey: _key,
      aad: header.aad(),
    );
    return Uint8List.fromList(plain);
  }
}

List<int> sha256Concat(List<int> a, List<int> b) {
  final out = Uint8List(a.length + b.length);
  out.setRange(0, a.length, a);
  out.setRange(a.length, out.length, b);
  return crypto_pkg.sha256.convert(out).bytes;
}

/// 按字典序拼接两个等长数组，保证双方顺序相同
List<int> _orderedConcat(List<int> a, List<int> b) {
  final cmp = _compareBytes(a, b);
  return cmp <= 0 ? [...a, ...b] : [...b, ...a];
}

int _compareBytes(List<int> a, List<int> b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}
