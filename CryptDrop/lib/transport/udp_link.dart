import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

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
    final datagram = socket.receive();
    if (datagram == null) return;
    final data = Uint8List.fromList(datagram.data);
    final sender = CdEndpoint(datagram.address, datagram.port);

    if (_stunWaiter != null && !_stunWaiter!.isCompleted &&
        CdStun.isStunResponse(data, _stunTxId ?? Uint8List(12))) {
      _stunWaiter!.complete(CdStun.parseMappedAddress(data));
      return;
    }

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

  /// 向已激活的 P2P 对端发送一个原始包
  void sendToPeer(Uint8List raw) {
    final socket = _socket;
    final peer = _activePeer;
    if (socket == null || peer == null || _closed) return;
    socket.send(raw, peer.address, peer.port);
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

class _Outgoing {
  final Uint8List raw;
  DateTime lastSent;
  int attempts = 0;

  _Outgoing(this.raw) : lastSent = DateTime.now();
}

/// 发送端可靠 ARQ（AES-256-GCM 加密 + 累计/选择性 ACK + 滑动窗口重传）
class CdReliableChannel {
  static const int windowSize = 16;
  static const int maxAttempts = 12;

  final CdCryptoSession session;
  final void Function(Uint8List raw) sendRaw;
  final Future<void> Function(int type, Uint8List plaintext) onDelivered;
  final void Function(String) onLog;
  void Function(String)? onFatal;

  int _nextSeq = 1;
  int _expectedSeq = 1;
  final Map<int, _Outgoing> _unacked = {};
  final Map<int, CdPacket> _inBuffer = {};
  final List<Completer<void>> _spaceWaiters = [];
  Timer? _retryTimer;
  Timer? _ackTimer;
  bool _disposed = false;
  bool _fatalReported = false;

  CdReliableChannel({
    required this.session,
    required this.sendRaw,
    required this.onDelivered,
    required this.onLog,
    this.onFatal,
  }) {
    _retryTimer = Timer.periodic(const Duration(milliseconds: 100), (_) => _retransmit());
    _ackTimer = Timer.periodic(const Duration(milliseconds: 300), (_) => _sendAck());
  }

  int get expectedSeq => _expectedSeq;
  int get inFlight => _unacked.length;

  /// 发送一条加密消息（type = FILE_CTL 或 DATA），返回分配的 seq
  Future<int> send(int type, Uint8List plaintext, {int flags = CdProto.flagNeedAck}) async {
    // 窗口满时挂起等待 ACK 释放槽位（而不是 20ms 轮询空转）
    while (_unacked.length >= windowSize && !_disposed) {
      final waiter = Completer<void>();
      _spaceWaiters.add(waiter);
      try {
        await waiter.future.timeout(const Duration(seconds: 1));
      } on TimeoutException {
        _spaceWaiters.remove(waiter);
      }
    }
    if (_disposed) throw StateError('通道已关闭');
    final seq = _nextSeq++;
    final header = CdPacket(
      type: type,
      sessionId: session.sessionId,
      seq: seq,
      flags: flags,
      payload: Uint8List(0),
    );
    final cipher = await session.encrypt(plaintext, header);
    final packet = CdPacket(
      type: type,
      sessionId: session.sessionId,
      seq: seq,
      flags: flags,
      payload: cipher,
    );
    final raw = packet.encode();
    _unacked[seq] = _Outgoing(raw);
    sendRaw(raw);
    return seq;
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
      _sendAck(); // 重复包，重发 ACK
      return;
    }
    if (pkt.seq >= _expectedSeq + 64) return; // 超出窗口，丢弃

    _inBuffer.putIfAbsent(pkt.seq, () => pkt);
    _sendAck();
    _drain();
  }

  Future<void> _deliverChain = Future.value();

  void _drain() {
    while (_inBuffer.containsKey(_expectedSeq)) {
      final pkt = _inBuffer.remove(_expectedSeq)!;
      _expectedSeq++;
      // 串行解密并按序交付，保证文件块写入顺序正确。
      // 注意：解密抛错必须在闭包内部捕获——then 的 onError 只处理前一个 Future 的错误，
      // 不处理 onValue 自己抛出的异常（否则会变成未处理异常，上层永远收不到失败回调）。
      _deliverChain = _deliverChain.then((_) async {
        if (_disposed) return;
        try {
          final plain = await session.decrypt(pkt.payload, pkt);
          await onDelivered(pkt.type, plain);
        } catch (e) {
          onLog('解密失败（密钥/口令不一致或数据被篡改）: $e');
          onFatal?.call('解密失败：请检查双方口令/密钥是否一致，或数据是否被篡改');
        }
      });
      _deliverChain = _deliverChain.catchError((_) {});
    }
  }

  void _sendAck() {
    if (_disposed) return;
    // bit j 表示 seq = cumulative + 1 + j = _expectedSeq + j
    var mask = 0;
    for (var j = 1; j <= 31; j++) {
      if (_inBuffer.containsKey(_expectedSeq + j)) mask |= 1 << j;
    }
    final ack = CdAck(_expectedSeq - 1, mask);
    final pkt = CdPacket(
      type: CdProto.typeAck,
      sessionId: session.sessionId,
      seq: 0,
      flags: 0,
      payload: ack.encode(),
    );
    sendRaw(pkt.encode());
  }

  void _handleAck(CdAck ack) {
    final before = _unacked.length;
    _unacked.removeWhere((seq, _) => seq <= ack.cumulative);
    for (var i = 0; i < 32; i++) {
      if ((ack.mask & (1 << i)) != 0) _unacked.remove(ack.cumulative + 1 + i);
    }
    if (_unacked.length < before) _notifySpace();
  }

  void _notifySpace() {
    if (_spaceWaiters.isEmpty) return;
    final waiters = List<Completer<void>>.of(_spaceWaiters);
    _spaceWaiters.clear();
    for (final w in waiters) {
      if (!w.isCompleted) w.complete();
    }
  }

  void _retransmit() {
    if (_disposed) return;
    final now = DateTime.now();
    for (final entry in _unacked.values.toList()) {
      final waitMs = 200 * (1 << (entry.attempts > 3 ? 3 : entry.attempts));
      if (now.difference(entry.lastSent).inMilliseconds >= waitMs) {
        if (entry.attempts >= maxAttempts) {
          if (!_fatalReported) {
            _fatalReported = true;
            onFatal?.call('传输超时：对端未确认数据包');
          }
          return;
        }
        entry.attempts++;
        entry.lastSent = now;
        sendRaw(entry.raw);
      }
    }
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _ackTimer?.cancel();
    _unacked.clear();
    _inBuffer.clear();
    _notifySpace();
  }
}
