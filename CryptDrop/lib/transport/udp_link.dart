import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import '../core/crypto_pool.dart';
import '../core/protocol.dart';
import '../core/session.dart';
import 'stun.dart';

/// UDP 打洞 + 可靠 ARQ 通道（同时支持 UDP 直连与信令中继两种底层发送方式）
class CdUdpLink {
  static const List<String> defaultStunServers = [
    'stun.l.google.com:19302',
    'stun1.l.google.com:19302',
    'stun.cloudflare.com:3478',
  ];

  Uint8List sessionId; // 接收端在收到对端 params 后更新为发送端的 sessionId
  final List<String> stunServers;
  final void Function(String) onLog;

  RawDatagramSocket? _socket;
  CdEndpoint? _activePeer;
  Timer? _punchTimer;
  bool _p2pReady = false;
  bool _closed = false;
  Completer<Map<String, dynamic>?>? _stunWaiter;
  Uint8List? _stunTxId;

  CdReliableChannel? _channel;

  /// 对端支持应用层 UDP 分片时，把大包拆成适合互联网 MTU 的小分片发送，
  /// 避免 64KB 巨型 UDP 包被 IP 分片后在公网/路由器上大量丢包。
  bool fragmentOutgoing = false;
  int _nextFragId = 1;
  final Map<int, _RxFragment> _rxFragments = {};
  int _fragCleanupTick = 0;

  // 分片发送队列：一次性同步灌几百个小报文会把内核 UDP 发送缓冲打满并静默丢包，
  // 导致分片永远无法集齐。这里改成小批量、跨事件循环轮询发送（配合调大的 socket 缓冲）。
  final ListQueue<_PendingFrag> _fragQueue = ListQueue<_PendingFrag>();
  Timer? _fragPumpTimer;
  DateTime? _fragBlockedAt;
  static const int _fragBatchSize = 64;
  static const int _maxQueuedFragments = 20000;
  static const Duration _fragBlockedGiveUp = Duration(milliseconds: 2500);

  /// 收到非 ACK 的加密数据包（由可靠通道解码后回调）
  Future<void> Function(int type, Uint8List plaintext)? onDelivered;

  CdUdpLink({
    required this.sessionId,
    this.stunServers = defaultStunServers,
    required this.onLog,
  });

  bool get isP2p => _p2pReady;
  CdEndpoint? get activePeer => _activePeer;

  void setSessionId(Uint8List id) {
    if (id.length != 8) throw ArgumentError('sessionId must be 8 bytes');
    sessionId = id;
  }

  /// 绑定 UDP socket，做 STUN 探测，返回本地候选（公网 + 内网）
  Future<List<String>> start() async {
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _tuneSocketBuffers(_socket!);
    _socket!.listen(_onDatagram, onError: (e) => onLog('UDP 错误: $e'));
    onLog('本地 UDP 端口: ${_socket!.port}');

    final candidates = <String>[];
    final pub = await _discoverPublicEndpoint();
    if (pub != null) {
      final pubAddr = pub['address'] as InternetAddress;
      final pubPort = pub['port'] as int;
      final pubText = '${pubAddr.address}:$pubPort';
      candidates.add(pubText);
      onLog('STUN 公网候选: $pubText');
    } else {
      onLog('STUN 未返回公网候选（可能处于受限网络），将尝试内网/打洞');
    }
    for (final local in await CdStun.localCandidates()) {
      candidates.add('$local:${_socket!.port}');
    }
    return candidates.toSet().toList();
  }

  Future<Map<String, dynamic>?> _discoverPublicEndpoint() async {
    final socket = _socket;
    if (socket == null) return null;
    for (final server in stunServers) {
      final s = server.trim();
      final idx = s.lastIndexOf(':');
      if (idx <= 0) continue;
      final host = s.substring(0, idx);
      final port = int.tryParse(s.substring(idx + 1));
      if (port == null || port < 1 || port > 65535) continue;
      // STUN 服务器通常写域名（stun.l.google.com:19302），InternetAddress() 只接受 IP 字面量，需先解析 DNS
      final InternetAddress addr;
      try {
        final ip = InternetAddress.tryParse(host);
        if (ip != null) {
          addr = ip;
        } else {
          final list = await InternetAddress.lookup(host).timeout(const Duration(seconds: 3));
          final v4 = list.where((a) => a.type == InternetAddressType.IPv4).toList();
          if (v4.isEmpty) continue;
          addr = v4.first;
        }
      } catch (e) {
        onLog('STUN 服务器 $server 解析失败: $e');
        continue;
      }
      final ep = CdEndpoint(addr, port);
      final txId = CdUtil.randomBytes(12);
      _stunTxId = txId;
      _stunWaiter = Completer<Map<String, dynamic>?>();
      try {
        socket.send(CdStun.buildBindingRequest(txId), ep.address, ep.port);
        final result = await _stunWaiter!.future.timeout(const Duration(seconds: 2));
        _stunWaiter = null;
        if (result != null) return result;
      } on TimeoutException {
        _stunWaiter = null;
      } catch (e) {
        _stunWaiter = null;
        onLog('STUN $server 失败: $e');
      }
    }
    return null;
  }

  void _onDatagram(RawSocketEvent event) {
    if (event != RawSocketEvent.read || _closed) return;
    final socket = _socket;
    if (socket == null) return;
    // 一次 read 事件可能对应多个已到达的数据报（尤其是分片/高频小包），必须循环取空，
    // 否则留在内核队列里的分片可能长时间无人读取，导致重组卡住、对端收不到 ACK 超时。
    while (!_closed) {
      final datagram = socket.receive();
      if (datagram == null) break;
      _handleDatagram(datagram);
    }
  }

  void _handleDatagram(Datagram datagram) {
    final data = Uint8List.fromList(datagram.data);
    final sender = CdEndpoint(datagram.address, datagram.port);

    if (_stunWaiter != null && !_stunWaiter!.isCompleted &&
        CdStun.isStunResponse(data, _stunTxId ?? Uint8List(12))) {
      _stunWaiter!.complete(CdStun.parseMappedAddress(data));
      return;
    }

    if (CdUdpFragment.isFragment(data)) {
      _onFragment(data, sender);
      return;
    }
    _handleRawPacket(data, sender);
  }

  void _handleRawPacket(Uint8List data, CdEndpoint sender) {
    final pkt = CdPacket.tryDecode(data);
    if (pkt == null) return;
    for (var i = 0; i < 8; i++) {
      if (pkt.sessionId[i] != sessionId[i]) return;
    }

    if (pkt.type == CdProto.typePunch) {
      if (!_p2pReady) {
        _activate(sender);
        // 回 PONG 与一次 PUNCH，帮助对称 NAT 打开映射
        _sendControl(CdProto.typePong, sender);
        _sendControl(CdProto.typePunch, sender);
      }
      return;
    }
    if (pkt.type == CdProto.typePong) {
      if (!_p2pReady) _activate(sender);
      return;
    }
    _channel?.receiveRaw(data);
  }

  void _onFragment(Uint8List data, CdEndpoint sender) {
    if (data.length < CdUdpFragment.headerLength) return;
    // 分片头里带的 sessionId 必须匹配，防止无关数据占内存
    for (var i = 0; i < 8; i++) {
      if (data[4 + i] != sessionId[i]) return;
    }
    final fragId = _u32(data, 12);
    final index = _u16(data, 16);
    final count = _u16(data, 18);
    if (count == 0 || count > CdUdpFragment.maxFragments || index >= count) return;
    if (data.length > CdUdpFragment.headerLength + CdUdpFragment.maxDataSize) return;

    // 定期清理超时未集齐的分片（丢包/乱序残留）
    if ((++_fragCleanupTick & 31) == 0) {
      final now = DateTime.now();
      _rxFragments.removeWhere((_, f) => now.difference(f.created) > const Duration(seconds: 8));
    }
    var entry = _rxFragments[fragId];
    if (entry == null) {
      if (_rxFragments.length >= 160) {
        // 上限保护：丢掉最早开始重组的那一包
        int? oldestKey;
        DateTime? oldestAt;
        _rxFragments.forEach((k, v) {
          if (oldestAt == null || v.created.isBefore(oldestAt!)) {
            oldestAt = v.created;
            oldestKey = k;
          }
        });
        if (oldestKey != null) _rxFragments.remove(oldestKey);
      }
      entry = _RxFragment(count);
      _rxFragments[fragId] = entry;
    }
    if (entry.count != count || entry.parts[index] != null) return;
    entry.parts[index] = Uint8List.fromList(data.sublist(CdUdpFragment.headerLength));
    entry.received++;
    if (entry.received < count) return;
    _rxFragments.remove(fragId);
    var total = 0;
    for (final part in entry.parts) {
      total += part!.length;
    }
    final full = Uint8List(total);
    var offset = 0;
    for (final part in entry.parts) {
      full.setRange(offset, offset + part!.length, part);
      offset += part.length;
    }
    _handleRawPacket(full, _activePeer ?? sender);
  }

  void _activate(CdEndpoint peer) {
    if (_p2pReady) return;
    _p2pReady = true;
    _activePeer = peer;
    _punchTimer?.cancel();
    onLog('P2P 打洞成功，直连路径: $peer');
    onP2pReady?.call(peer);
  }

  void Function(CdEndpoint)? onP2pReady;

  /// 同时向对端所有候选发送 PUNCH，直到打洞成功或超时
  void startPunching(List<String> peerCandidates) {
    final endpoints = peerCandidates
        .map(CdEndpoint.parse)
        .whereType<CdEndpoint>()
        .toList();
    if (endpoints.isEmpty) {
      onLog('没有可用的对端候选地址');
      return;
    }
    onLog('开始 UDP 打洞，目标: ${endpoints.join(", ")}');
    _punchTimer?.cancel();
    var count = 0;
    _punchTimer = Timer.periodic(const Duration(milliseconds: 100), (t) {
      if (_closed || _p2pReady || count++ >= 100) {
        t.cancel();
        if (!_p2pReady && !_closed) onPunchTimeout?.call();
        return;
      }
      for (final ep in endpoints) {
        _sendControl(CdProto.typePunch, ep);
      }
    });
  }

  void Function()? onPunchTimeout;

  void _sendControl(int type, CdEndpoint ep) {
    final socket = _socket;
    if (socket == null || _closed) return;
    final pkt = CdPacket(type: type, sessionId: sessionId, seq: 0, flags: 0, payload: Uint8List(0));
    socket.send(pkt.encode(), ep.address, ep.port);
  }

  /// 向已激活的 P2P 对端发送一个原始包（大包按对端能力做应用层分片）
  void sendToPeer(Uint8List raw) {
    final socket = _socket;
    final peer = _activePeer;
    if (socket == null || peer == null || _closed) return;
    if (fragmentOutgoing && raw.length > CdUdpFragment.maxDataSize) {
      final fragId = _nextFragId++;
      final datagrams = CdUdpFragment.split(raw, sessionId, fragId);
      if (_fragQueue.length + datagrams.length <= _maxQueuedFragments) {
        for (final d in datagrams) {
          _fragQueue.add(_PendingFrag(d, peer));
        }
        _scheduleFragPump();
      }
      // 队列过载时丢弃本次分片，交给可靠通道重传，避免无限占内存
      return;
    }
    try {
      socket.send(raw, peer.address, peer.port);
    } catch (_) {}
  }

  void _scheduleFragPump() {
    if (_closed || _fragPumpTimer != null || _fragQueue.isEmpty) return;
    _fragPumpTimer = Timer(Duration.zero, _pumpFragments);
  }

  void _pumpFragments() {
    _fragPumpTimer = null;
    if (_closed) {
      _fragQueue.clear();
      return;
    }
    final socket = _socket;
    if (socket == null) return;
    var sent = 0;
    var blocked = false;
    while (_fragQueue.isNotEmpty && sent < _fragBatchSize) {
      final item = _fragQueue.first;
      var ok = false;
      try {
        // 注意：Windows 上内核发送缓冲满时 send 返回 0 而不是抛异常；
        // 早期实现直接吞掉导致整片分片静默丢失、对端永远无法重组（E2E 偶发超时的根因）。
        ok = socket.send(item.datagram, item.peer.address, item.peer.port) == item.datagram.length;
      } catch (_) {
        ok = false;
      }
      if (!ok) {
        blocked = true;
        break;
      }
      _fragQueue.removeFirst();
      sent++;
    }
    if (_fragQueue.isEmpty) {
      _fragBlockedAt = null;
      return;
    }
    if (blocked) {
      final now = DateTime.now();
      _fragBlockedAt ??= now;
      if (now.difference(_fragBlockedAt!) > _fragBlockedGiveUp) {
        // 长时间发不出去（对端不可达等）：丢掉队首这个分片并重置计时，
        // 整包由可靠通道重传，避免队列无限积压。
        _fragQueue.removeFirst();
        _fragBlockedAt = null;
      }
      // 短暂退避等内核缓冲腾空，稍后继续；绝不丢弃正常情况下的分片
      _fragPumpTimer = Timer(const Duration(milliseconds: 2), _pumpFragments);
      return;
    }
    _fragBlockedAt = null;
    if (_fragQueue.isNotEmpty) {
      _fragPumpTimer = Timer(Duration.zero, _pumpFragments);
    }
  }

  /// 尽量把 UDP socket 的收发缓冲调大（Windows/Linux 常量不同，失败就忽略）
  void _tuneSocketBuffers(RawDatagramSocket socket) {
    try {
      final level = Platform.isWindows ? 0xffff : 1;
      final sendOpt = Platform.isWindows ? 0x1001 : 7;
      final recvOpt = Platform.isWindows ? 0x1002 : 8;
      const size = 4 * 1024 * 1024;
      socket.setRawOption(RawSocketOption.fromInt(level, sendOpt, size));
      socket.setRawOption(RawSocketOption.fromInt(level, recvOpt, size));
    } catch (_) {}
  }

  /// 建立加密可靠通道；sendRaw 为底层发包函数（UDP 或 WebSocket 中继）
  CdReliableChannel attachChannel(CdCryptoSession session, void Function(Uint8List) sendRaw) {
    final ch = CdReliableChannel(
      session: session,
      sendRaw: sendRaw,
      onDelivered: (type, plain) async {
        await onDelivered?.call(type, plain);
      },
      onLog: onLog,
    );
    _channel = ch;
    return ch;
  }

  Future<void> close() async {
    _closed = true;
    _fragPumpTimer?.cancel();
    _fragPumpTimer = null;
    _fragBlockedAt = null;
    _fragQueue.clear();
    _punchTimer?.cancel();
    _stunWaiter?.complete(null);
    _channel?.dispose();
    _channel = null;
    try {
      _socket?.close();
    } catch (_) {}
    _socket = null;
  }
}

int _u16(Uint8List b, int o) => (b[o] << 8) | b[o + 1];
int _u32(Uint8List b, int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

void _putU16(Uint8List b, int o, int v) {
  b[o] = (v >> 8) & 0xFF;
  b[o + 1] = v & 0xFF;
}

void _putU32(Uint8List b, int o, int v) {
  b[o] = (v >> 24) & 0xFF;
  b[o + 1] = (v >> 16) & 0xFF;
  b[o + 2] = (v >> 8) & 0xFF;
  b[o + 3] = v & 0xFF;
}

class _PendingFrag {
  final Uint8List datagram;
  final CdEndpoint peer;
  const _PendingFrag(this.datagram, this.peer);
}

class _RxFragment {
  final int count;
  final List<Uint8List?> parts;
  final DateTime created = DateTime.now();
  int received = 0;
  _RxFragment(this.count) : parts = List<Uint8List?>.filled(count, null);
}

/// UDP 应用层分片：把 64KB 的加密包拆成 ~1.2KB 的小 UDP 报文，
/// 避免 IP 分片在公网/路由器/Wi-Fi 上丢一片整包作废。
class CdUdpFragment {
  static const int headerLength = 20;
  static const int maxDataSize = 1200;
  static const int maxFragments = 128;
  static const List<int> magic = [0x43, 0x44, 0x46, 0x31]; // 'CDF1'

  static bool isFragment(Uint8List data) {
    if (data.length < headerLength) return false;
    for (var i = 0; i < 4; i++) {
      if (data[i] != magic[i]) return false;
    }
    return true;
  }

  /// 把 [raw] 按 [maxDataSize] 拆成一组带 20 字节分片头的 UDP 报文
  static List<Uint8List> split(Uint8List raw, Uint8List sessionId, int fragId) {
    if (raw.length <= maxDataSize) return [raw];
    final count = (raw.length + maxDataSize - 1) ~/ maxDataSize;
    if (count > maxFragments) {
      // 理论上不会发生（64KB / 1200 ≈ 55），保底直接发原包
      return [raw];
    }
    final out = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final start = i * maxDataSize;
      final end = start + maxDataSize < raw.length ? start + maxDataSize : raw.length;
      final len = end - start;
      final d = Uint8List(headerLength + len);
      d.setRange(0, 4, magic);
      d.setRange(4, 12, sessionId);
      _putU32(d, 12, fragId & 0xFFFFFFFF);
      _putU16(d, 16, i);
      _putU16(d, 18, count);
      d.setRange(headerLength, headerLength + len, raw, start);
      out.add(d);
    }
    return out;
  }
}

class _Outgoing {
  final Uint8List raw;
  DateTime lastSent;
  int attempts = 0;

  _Outgoing(this.raw) : lastSent = DateTime.now();
}

class _DeliverResult {
  final int type;
  final Uint8List? plain;
  final Object? error;
  const _DeliverResult(this.type, this.plain, this.error);
}

/// 发送端可靠 ARQ（AES-256-GCM 加密 + 累计/选择性 ACK + 滑动窗口重传）
///
/// v1.1.4 起的性能改造：
/// - 大文件自动开启 64 包大窗口（旧版接收端最多容忍 64，保持向前兼容）与 4 字 SACK 掩码；
/// - 加密/解密交给多 isolate 工作池并行执行，发送端按窗口流水线预加密、接收端并行解密按序交付；
/// - 重传超时只在「对端长时间没有任何 ACK 进展」时触发，不再因为单个包重传 12 次就轻易判死；
/// - 接收端解密/写盘有背压，不会因为大文件无限制堆积内存。
class CdReliableChannel {
  static const int legacyWindowSize = 16;
  static const int fastWindowSize = 64;
  static const int maxAhead = 256;
  static const int maxDeliverPipeline = 32;
  static const int ackMaskWords = 4;
  static const Duration idleTimeout = Duration(seconds: 22);

  final CdCryptoSession session;
  final void Function(Uint8List raw) sendRaw;
  final Future<void> Function(int type, Uint8List plaintext) onDelivered;
  final void Function(String) onLog;
  void Function(String)? onFatal;

  int _windowSize = legacyWindowSize;
  int _nextSeq = 1;
  int _expectedSeq = 1;
  final Map<int, _Outgoing> _unacked = {};
  final Map<int, CdPacket> _inBuffer = {};
  final List<Completer<void>> _spaceWaiters = [];
  Timer? _retryTimer;
  Timer? _ackTimer;
  Timer? _ackDebounce;
  bool _disposed = false;
  bool _fatalReported = false;

  int _pendingEncryptions = 0;
  int _deliverPipeline = 0;
  DateTime _lastProgressAt = DateTime.now();
  bool _ackDirty = false;

  CdCryptoPool? _pool;
  Future<void>? _poolSpawn;
  bool _poolUnavailable = false;

  CdReliableChannel({
    required this.session,
    required this.sendRaw,
    required this.onDelivered,
    required this.onLog,
    this.onFatal,
  }) {
    _retryTimer = Timer.periodic(const Duration(milliseconds: 100), (_) => _retransmit());
    _ackTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (_ackDirty) _sendAck();
    });
  }

  int get expectedSeq => _expectedSeq;
  int get inFlight => _unacked.length + _pendingEncryptions;
  int get windowSize => _windowSize;
  bool get poolActive => _pool != null;

  /// 大文件启用大窗口（旧版接收端也能正确处理：其窗口上限正好是 64）
  void enableHighThroughput() {
    _windowSize = fastWindowSize;
  }

  /// 启动并行加密/解密工作池（幂等）。失败时静默回退到主 isolate 加解密。
  Future<void> enablePool() {
    if (_pool != null || _poolUnavailable) return _poolSpawn ?? Future<void>.value();
    _poolSpawn ??= () async {
      try {
        final pool = await CdCryptoPool.trySpawn(session).timeout(const Duration(seconds: 5));
        if (pool == null || pool.workerCount == 0) {
          pool?.dispose();
          _poolUnavailable = true;
        } else if (_disposed) {
          pool.dispose();
        } else {
          _pool = pool;
        }
      } catch (_) {
        _poolUnavailable = true;
      }
    }();
    return _poolSpawn!;
  }

  Future<Uint8List> _seal(int type, int seq, int flags, Uint8List plaintext) {
    final pool = _pool;
    if (pool != null) {
      return pool.encrypt(type: type, seq: seq, flags: flags, plaintext: plaintext);
    }
    final header = CdPacket(
      type: type,
      sessionId: session.sessionId,
      seq: seq,
      flags: flags,
      payload: Uint8List(0),
    );
    return session.encrypt(plaintext, header);
  }

  Future<Uint8List> _open(CdPacket pkt) {
    final pool = _pool;
    if (pool != null) {
      return pool.decrypt(type: pkt.type, seq: pkt.seq, flags: pkt.flags, ciphertext: pkt.payload);
    }
    return session.decrypt(pkt.payload, pkt);
  }

  Future<_DeliverResult> _openSafe(CdPacket pkt) async {
    try {
      final plain = await _open(pkt);
      return _DeliverResult(pkt.type, plain, null);
    } catch (e) {
      return _DeliverResult(pkt.type, null, e);
    }
  }

  /// 发送一条加密消息（type = FILE_CTL 或 DATA），返回分配的 seq。
  ///
  /// 返回时加密任务已经排队，数据会按顺序/并行加密后发出；窗口满时挂起等待 ACK 释放槽位。
  Future<int> send(int type, Uint8List plaintext, {int flags = CdProto.flagNeedAck}) async {
    while (!_disposed && !_fatalReported) {
      if (_unacked.length + _pendingEncryptions < _windowSize) break;
      final waiter = Completer<void>();
      _spaceWaiters.add(waiter);
      try {
        await waiter.future.timeout(const Duration(milliseconds: 400));
      } on TimeoutException {
        _spaceWaiters.remove(waiter);
      }
    }
    if (_disposed) throw StateError('通道已关闭');
    if (_fatalReported) throw StateError('通道已终止');
    final seq = _nextSeq++;
    _pendingEncryptions++;
    unawaited(_encryptAndSend(type, seq, flags, plaintext));
    return seq;
  }

  Future<void> _encryptAndSend(int type, int seq, int flags, Uint8List plaintext) async {
    try {
      final cipher = await _seal(type, seq, flags, plaintext);
      _pendingEncryptions--;
      if (_disposed || _fatalReported) {
        _wakeWaiters();
        return;
      }
      final packet = CdPacket(
        type: type,
        sessionId: session.sessionId,
        seq: seq,
        flags: flags,
        payload: cipher,
      );
      final raw = packet.encode();
      final wasEmpty = _unacked.isEmpty;
      _unacked[seq] = _Outgoing(raw);
      if (wasEmpty) {
        final now = DateTime.now();
        _lastProgressAt = now;
        // 空闲后重新开始发送：旧包的 lastSent 已是过去时间，这里避免一上来就被判定超时/立即重传
      }
      try {
        sendRaw(raw);
      } catch (_) {}
    } catch (e) {
      _pendingEncryptions--;
      if (!_disposed) {
        onLog('加密失败: $e');
        _reportFatal('加密失败: $e');
      }
      _wakeWaiters();
    }
  }

  /// 接收原始数据包（UDP 或经 base64 解码后的中继包）
  void receiveRaw(Uint8List raw) {
    if (_disposed) return;
    final pkt = CdPacket.tryDecode(raw);
    if (pkt == null) return;
    // 丢弃不属于本会话的包（防串包/错误投递）
    for (var i = 0; i < 8; i++) {
      if (pkt.sessionId[i] != session.sessionId[i]) return;
    }

    if (pkt.type == CdProto.typeAck) {
      _handleAck(CdAck.decode(pkt.payload));
      return;
    }
    if (pkt.type != CdProto.typeData && pkt.type != CdProto.typeFileCtl) return;

    if (pkt.seq < _expectedSeq) {
      _scheduleAck(); // 重复包，回 ACK
      return;
    }
    if (pkt.seq >= _expectedSeq + maxAhead) return; // 超出接收窗口，丢弃
    if (_inBuffer.containsKey(pkt.seq)) {
      _scheduleAck();
      return;
    }
    _inBuffer[pkt.seq] = pkt;
    _scheduleAck();
    _drain();
  }

  Future<void> _deliverChain = Future.value();

  void _drain() {
    if (_disposed) return;
    while (_deliverPipeline < maxDeliverPipeline && _inBuffer.containsKey(_expectedSeq)) {
      final pkt = _inBuffer.remove(_expectedSeq)!;
      _expectedSeq++;
      _deliverPipeline++;
      // 先启动并行解密，再按 seq 顺序交付（写文件/进度与解密可以重叠）
      final decryptFuture = _openSafe(pkt);
      _deliverChain = _deliverChain.then((_) async {
        final result = await decryptFuture;
        try {
          if (_disposed) return;
          if (result.error != null) {
            onLog('解密失败（密钥/口令不一致或数据被篡改）: ${result.error}');
            _reportFatal('解密失败：请检查双方口令/密钥是否一致，或数据是否被篡改');
            return;
          }
          await onDelivered(result.type, result.plain!);
        } catch (e) {
          if (!_disposed) {
            onLog('数据处理失败: $e');
            _reportFatal('数据处理失败: $e');
          }
        } finally {
          _deliverPipeline--;
          if (!_disposed) _drain();
        }
      });
      _deliverChain = _deliverChain.catchError((_) {});
    }
  }

  void _scheduleAck() {
    if (_disposed) return;
    _ackDirty = true;
    if (_ackDebounce != null) return;
    _ackDebounce = Timer(const Duration(milliseconds: 2), () {
      _ackDebounce = null;
      if (_ackDirty) _sendAck();
    });
  }

  void _sendAck() {
    if (_disposed) return;
    _ackDirty = false;
    // bit i（第 w 个掩码字）表示 seq = cumulative + 1 + (w * 32 + i) 已收到
    final cumulative = _expectedSeq - 1;
    final words = List<int>.filled(ackMaskWords, 0);
    for (var k = 1; k < ackMaskWords * 32; k++) {
      if (_inBuffer.containsKey(_expectedSeq + k)) {
        words[k >> 5] |= 1 << (k & 31);
      }
    }
    final ack = CdAck(cumulative, words[0], [words[1], words[2], words[3]]);
    final pkt = CdPacket(
      type: CdProto.typeAck,
      sessionId: session.sessionId,
      seq: 0,
      flags: 0,
      payload: ack.encode(),
    );
    try {
      sendRaw(pkt.encode());
    } catch (_) {}
  }

  void _handleAck(CdAck ack) {
    if (_disposed) return;
    final before = _unacked.length;
    _unacked.removeWhere((seq, _) => seq <= ack.cumulative);
    for (var w = 0; w < ack.wordCount; w++) {
      final m = ack.wordAt(w);
      if (m == 0) continue;
      final base = ack.cumulative + 1 + w * 32;
      for (var i = 0; i < 32; i++) {
        if ((m & (1 << i)) != 0) {
          _unacked.remove(base + i);
        }
      }
    }
    if (_unacked.length < before) {
      _lastProgressAt = DateTime.now();
      _wakeWaiters();
    }
  }

  void _wakeWaiters() {
    if (_spaceWaiters.isEmpty) return;
    final waiters = List<Completer<void>>.of(_spaceWaiters);
    _spaceWaiters.clear();
    for (final w in waiters) {
      if (!w.isCompleted) w.complete();
    }
  }

  void _retransmit() {
    if (_disposed || _fatalReported || _unacked.isEmpty) return;
    final now = DateTime.now();
    if (now.difference(_lastProgressAt) > idleTimeout) {
      _reportFatal('传输超时：对端未确认数据包');
      return;
    }
    for (final entry in _unacked.values.toList()) {
      final waitMs = 180 * (1 << (entry.attempts > 3 ? 3 : entry.attempts));
      if (now.difference(entry.lastSent).inMilliseconds >= waitMs) {
        entry.attempts++;
        entry.lastSent = now;
        try {
          sendRaw(entry.raw);
        } catch (_) {}
        if (_disposed || _fatalReported) return;
      }
    }
  }

  void _reportFatal(String msg) {
    if (_disposed || _fatalReported) return;
    _fatalReported = true;
    onFatal?.call(msg);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _retryTimer?.cancel();
    _ackTimer?.cancel();
    _ackDebounce?.cancel();
    _ackDebounce = null;
    _unacked.clear();
    _inBuffer.clear();
    _pool?.dispose();
    _pool = null;
    _wakeWaiters();
  }
}
