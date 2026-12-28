import 'dart:math';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart' as crypto_pkg;

/// CryptDrop 协议常量与数据包编解码（见 docs/PROTOCOL.md）
class CdProto {
  static const List<int> magic = [0x43, 0x44, 0x44, 0x31]; // 'CDD1'
  static const int headerLength = 20;
  static const int maxPlainChunk = 64000;
  static const int maxCipherPayload = 65535;
  static const int gcmTagLength = 16;

  // 帧类型
  static const int typeData = 0x01;
  static const int typeAck = 0x02;
  static const int typePunch = 0x03;
  static const int typePong = 0x04;
  static const int typeClose = 0x05;
  static const int typeFileCtl = 0x06;

  // 标志位
  static const int flagNeedAck = 0x01;
  static const int flagFirst = 0x02;
  static const int flagLast = 0x04;

  /// v1.1.4 对端能力标记（通过 hello 信令交换；旧版对端会忽略）：
  /// - frag：支持 UDP 应用层分片
  /// - hiwin：支持大窗口流水线发送
  /// - pool：支持多 isolate 加解密工作池
  static const List<String> capsV2 = ['frag', 'hiwin', 'pool'];
}

class CdPacket {
  final int type;
  final Uint8List sessionId; // 8 bytes
  final int seq;
  final int flags;
  final Uint8List payload;

  const CdPacket({
    required this.type,
    required this.sessionId,
    required this.seq,
    required this.flags,
    required this.payload,
  });

  /// 构造头（20 字节），控制帧（PUNCH/PONG/ACK/CLOSE）payload 最大 8 字节
  Uint8List encode() {
    if (payload.length > CdProto.maxCipherPayload) {
      throw ArgumentError('Payload too large: ${payload.length}');
    }
    final out = Uint8List(CdProto.headerLength + payload.length);
    out.setRange(0, 4, CdProto.magic);
    out[4] = type;
    out.setRange(5, 13, sessionId);
    _writeU32BE(out, 13, seq);
    _writeU16BE(out, 17, payload.length);
    out[19] = flags;
    out.setRange(20, out.length, payload);
    return out;
  }

  static CdPacket? tryDecode(Uint8List raw) {
    if (raw.length < CdProto.headerLength) return null;
    for (var i = 0; i < 4; i++) {
      if (raw[i] != CdProto.magic[i]) return null;
    }
    final len = _readU16BE(raw, 17);
    if (raw.length != CdProto.headerLength + len) return null;
    return CdPacket(
      type: raw[4],
      sessionId: Uint8List.sublistView(raw, 5, 13),
      seq: _readU32BE(raw, 13),
      flags: raw[19],
      payload: Uint8List.sublistView(raw, 20),
    );
  }

  /// AAD = sessionId(8) || type(1) || seq(4) || flags(1)
  Uint8List aad() {
    final out = Uint8List(14);
    out.setRange(0, 8, sessionId);
    out[8] = type;
    _writeU32BE(out, 9, seq);
    out[13] = flags;
    return out;
  }
}

/// ACK payload：累计确认序号(4) + 选择性确认位掩码（1~4 个 32 位字，向后兼容旧版 8 字节 ACK）
///
/// 第 w 个掩码字的 bit i 表示 seq = cumulative + 1 + (w * 32 + i) 已收到。
/// 旧版实现只读写第一个掩码字（32 位），大窗口模式下会附带更多字来扩大 SACK 覆盖范围。
class CdAck {
  final int cumulative; // 已按序收到的最大 seq
  final int mask; // 第一个 32 位掩码字：bit i 表示 cumulative + 1 + i 已收到
  final List<int> extraMasks; // 后续掩码字（最多 3 个）

  const CdAck(this.cumulative, this.mask, [this.extraMasks = const <int>[]]);

  int get wordCount => 1 + extraMasks.length;

  int wordAt(int index) => index == 0 ? mask : (index <= extraMasks.length ? extraMasks[index - 1] : 0);

  Uint8List encode() {
    var words = 1;
    for (var i = 0; i < extraMasks.length; i++) {
      if (extraMasks[i] != 0) words = i + 2;
    }
    final out = Uint8List(4 + words * 4);
    _writeU32BE(out, 0, cumulative);
    _writeU32BE(out, 4, mask);
    for (var i = 1; i < words; i++) {
      _writeU32BE(out, 4 + i * 4, extraMasks[i - 1]);
    }
    return out;
  }

  static CdAck decode(Uint8List bytes) {
    if (bytes.length < 8) return const CdAck(0, 0);
    final cumulative = _readU32BE(bytes, 0);
    final mask = _readU32BE(bytes, 4);
    final extra = <int>[];
    // 向后兼容：旧版 ACK 只有 8 字节；新版最多 4 个掩码字（20 字节），多余字节忽略
    final totalWords = ((bytes.length - 4) ~/ 4).clamp(1, 4);
    for (var i = 1; i < totalWords; i++) {
      extra.add(_readU32BE(bytes, 4 + i * 4));
    }
    return CdAck(cumulative, mask, extra);
  }
}

class CdUtil {
  static final Random _rng = Random.secure();

  static Uint8List randomBytes(int n) {
    final b = Uint8List(n);
    for (var i = 0; i < n; i++) {
      b[i] = _rng.nextInt(256);
    }
    return b;
  }

  static String randomHex(int bytes) => hex.encode(randomBytes(bytes));

  static String randomBase32(int bytes) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final src = randomBytes(bytes);
    final out = StringBuffer();
    var buffer = 0;
    var bitsLeft = 0;
    for (final v in src) {
      buffer = (buffer << 8) | v;
      bitsLeft += 8;
      while (bitsLeft >= 5) {
        out.write(alphabet[(buffer >> (bitsLeft - 5)) & 31]);
        bitsLeft -= 5;
      }
    }
    if (bitsLeft > 0) {
      out.write(alphabet[(buffer << (5 - bitsLeft)) & 31]);
    }
    return out.toString();
  }

  static Uint8List? decodeBase32(String input) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final clean = input.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '').replaceAll(RegExp(r'=+$'), '');
    var buffer = 0;
    var bitsLeft = 0;
    final out = <int>[];
    for (final ch in clean.codeUnits) {
      final idx = alphabet.indexOf(String.fromCharCode(ch));
      if (idx < 0) return null;
      buffer = (buffer << 5) | idx;
      bitsLeft += 5;
      if (bitsLeft >= 8) {
        out.add((buffer >> (bitsLeft - 8)) & 0xFF);
        bitsLeft -= 8;
      }
    }
    return Uint8List.fromList(out);
  }

  /// 6 位房间码，排除易混淆字符
  static String generateRoom() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return String.fromCharCodes(List.generate(6, (_) => chars.codeUnitAt(_rng.nextInt(chars.length))));
  }

  static String normalizeRoom(String s) =>
      s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// 把用户输入的信令地址整理成 `ws://host[:port][/path]` 或 `wss://...`；
  /// 空或不合法返回空串。`http(s)://` 自动转成 `ws(s)://`。
  static String normalizeServerUrl(String input) {
    var s = input.trim();
    if (s.isEmpty) return '';
    s = s.replaceFirst(RegExp(r'^https://', caseSensitive: false), 'wss://');
    s = s.replaceFirst(RegExp(r'^http://', caseSensitive: false), 'ws://');
    if (!s.contains('://')) s = 'ws://$s';
    s = s.replaceAll(RegExp(r'\s+'), '');
    s = s.replaceAll(RegExp(r'/+$'), '');
    final u = Uri.tryParse(s);
    if (u == null || u.host.isEmpty) return '';
    if (u.scheme != 'ws' && u.scheme != 'wss') return '';
    final port = u.hasPort ? ':${u.port}' : '';
    final path = u.path == '/' ? '' : u.path;
    return '${u.scheme}://${u.host}$port$path';
  }

  static String sha256Hex(List<int> data) => hex.encode(crypto_pkg.sha256.convert(data).bytes);

  static String prettySize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String prettySpeed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '--';
    return '${prettySize(bytesPerSecond.round())}/s';
  }

  static String prettyDuration(int seconds) {
    if (seconds <= 0) return '0s';
    if (seconds < 60) return '${seconds}s';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    if (m < 60) return '${m}m${s.toString().padLeft(2, '0')}s';
    final h = m ~/ 60;
    return '${h}h${(m % 60).toString().padLeft(2, '0')}m';
  }

  static const _reservedNames = <String>{
    'con', 'prn', 'aux', 'nul', //
    'com1', 'com2', 'com3', 'com4', 'com5', 'com6', 'com7', 'com8', 'com9',
    'lpt1', 'lpt2', 'lpt3', 'lpt4', 'lpt5', 'lpt6', 'lpt7', 'lpt8', 'lpt9',
  };

  /// 把对端提供的文件名净化成单段安全文件名：
  /// 不含路径分隔符/控制字符/保留字符，不以点或空格结尾，避开 Windows 保留设备名。
  /// 接收端必须对 offer 里的 name 调用它，绝不能直接拼路径。
  static String safeFileName(String? name, {String fallback = 'file.bin'}) {
    var cleaned = (name ?? '')
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Windows 会静默吃掉结尾的点和空格，先去掉，避免不同平台落盘名不一致。
    cleaned = cleaned.replaceAll(RegExp(r'[. ]+$'), '');
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      cleaned = fallback;
    }
    final stem = cleaned.split('.').first.toLowerCase();
    if (_reservedNames.contains(stem)) {
      cleaned = '_$cleaned';
    }
    // 单个文件名组件通常限制 255 字节，留点余量；超长时保留扩展名。
    const maxUnits = 120;
    if (cleaned.length > maxUnits) {
      final dot = cleaned.lastIndexOf('.');
      final ext = dot > 0 && cleaned.length - dot <= 16 ? cleaned.substring(dot) : '';
      cleaned = cleaned.substring(0, maxUnits - ext.length) + ext;
    }
    return cleaned;
  }
}

int _readU16BE(Uint8List b, int o) => (b[o] << 8) | b[o + 1];
int _readU32BE(Uint8List b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

void _writeU16BE(Uint8List b, int o, int v) {
  b[o] = (v >> 8) & 0xFF;
  b[o + 1] = v & 0xFF;
}

void _writeU32BE(Uint8List b, int o, int v) {
  b[o] = (v >> 24) & 0xFF;
  b[o + 1] = (v >> 16) & 0xFF;
  b[o + 2] = (v >> 8) & 0xFF;
  b[o + 3] = v & 0xFF;
}

enum CdKeyMode { password, ecdh, preshared }

extension CdKeyModeExt on CdKeyMode {
  String get label {
    switch (this) {
      case CdKeyMode.password:
        return '房间码 + 口令';
      case CdKeyMode.ecdh:
        return 'X25519 扫码配对';
      case CdKeyMode.preshared:
        return '预共享密钥';
    }
  }

  String get wireName {
    switch (this) {
      case CdKeyMode.password:
        return 'password';
      case CdKeyMode.ecdh:
        return 'ecdh';
      case CdKeyMode.preshared:
        return 'preshared';
    }
  }

  static CdKeyMode fromWire(String s) {
    switch (s) {
      case 'ecdh':
        return CdKeyMode.ecdh;
      case 'preshared':
        return CdKeyMode.preshared;
      default:
        return CdKeyMode.password;
    }
  }
}

/// 传输状态
enum CdLinkType { none, punching, p2pUdp, relay }

enum CdTransferState {
  idle,
  connecting,
  handshaking,
  waitingAccept,
  transferring,
  verifying,
  success,
  failed,
  cancelled,
}

class CdProgress {
  final CdTransferState state;
  final CdLinkType link;
  final String message;
  final int transferred;
  final int total;
  final String? fileName;
  final String? sas;
  final String? qrPayload;
  final double speedBps;
  final int? etaSeconds;

  const CdProgress({
    required this.state,
    required this.link,
    required this.message,
    this.transferred = 0,
    this.total = 0,
    this.fileName,
    this.sas,
    this.qrPayload,
    this.speedBps = 0,
    this.etaSeconds,
  });

  double get ratio => total <= 0 ? 0 : (transferred / total).clamp(0.0, 1.0);
}
