import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'signaling.dart';

/// 局域网自动发现（去中心化，无任何服务器）：
/// 发送方每 700ms 向 UDP 53539 广播一束信标（房间码 + TCP 直连端口 + 设备名 + 文件大小），
/// 接收方监听同一端口即可列出「附近正在发送文件的设备」，点一下就能连上。
class CdLanDiscovery {
  static const int port = 53539;
  static const String magic = 'CDLAN1';
  static const Duration beaconInterval = Duration(milliseconds: 700);
  static const Duration staleAfter = Duration(seconds: 4);
}

/// 附近一台正在等待接收的设备
class CdLanBeacon {
  final String room;
  final String peer;
  final String name;
  final String host;
  final int port;
  final int size;
  final DateTime seen;

  const CdLanBeacon({
    required this.room,
    required this.peer,
    required this.name,
    required this.host,
    required this.port,
    required this.size,
    required this.seen,
  });

  String get key => '$peer@$host:$port';
}

/// 接收端：监听 UDP 广播，维护「附近设备」列表
class CdLanBrowser {
  RawDatagramSocket? _sock;
  StreamSubscription<RawSocketEvent>? _sub;
  Timer? _prune;
  final Map<String, CdLanBeacon> _found = {};
  void Function()? onChange;
  String? error;

  bool get listening => _sock != null;

  List<CdLanBeacon> get beacons {
    final list = _found.values.toList()..sort((a, b) => b.seen.compareTo(a.seen));
    return list;
  }

  /// 开始监听；端口被占用等失败时返回 false 并记录 [error]
  Future<bool> start({int port = CdLanDiscovery.port}) async {
    if (_sock != null) return true;
    error = null;
    try {
      final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: true);
      sock.broadcastEnabled = true;
      _sock = sock;
      _sub = sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? dg;
        while ((dg = sock.receive()) != null) {
          _onDatagram(dg!);
        }
      }, onError: (_) {});
      _prune = Timer.periodic(const Duration(seconds: 1), (_) => _pruneStale());
      return true;
    } catch (e) {
      error = '无法监听局域网发现端口 $port（可能被占用或被防火墙拦截）: $e';
      _sock = null;
      return false;
    }
  }

  void _onDatagram(Datagram dg) {
    try {
      if (dg.data.length > 2048) return;
      final m = jsonDecode(utf8.decode(dg.data));
      if (m is! Map<String, dynamic> || m['m'] != CdLanDiscovery.magic) return;
      final room = m['room'];
      final peer = m['peer'];
      final port = m['port'];
      if (room is! String || peer is! String || port is! int) return;
      if (room.length != 6 || port <= 0 || port > 65535) return;
      final host = dg.address.address;
      final beacon = CdLanBeacon(
        room: room,
        peer: peer,
        name: (m['name'] as String?)?.trim().isNotEmpty == true ? (m['name'] as String).trim() : '附近设备',
        host: host,
        port: port,
        size: m['size'] is int ? m['size'] as int : 0,
        seen: DateTime.now(),
      );
      final existed = _found.containsKey(beacon.key);
      _found[beacon.key] = beacon;
      if (!existed || _found.length == 1) onChange?.call();
    } catch (_) {}
  }

  void _pruneStale() {
    final now = DateTime.now();
    final before = _found.length;
    _found.removeWhere((_, b) => now.difference(b.seen) > CdLanDiscovery.staleAfter);
    if (_found.length != before) onChange?.call();
  }

  Future<void> stop() async {
    _prune?.cancel();
    _prune = null;
    await _sub?.cancel();
    _sub = null;
    try {
      _sock?.close();
    } catch (_) {}
    _sock = null;
    _found.clear();
  }
}

/// 同局域网直连信令通道（去中心化）：
/// - 发送端：[isSender]=true，监听随机 TCP 端口 + UDP 广播信标，等接收端连上来；
/// - 接收端：连到广播里给出的 `directHost:directPort`，发一条 join 后双方开始握手。
///
/// 线路协议是换行分隔的 JSON，与 WebSocket 信令服务器交付的消息格式完全一致
/// （`peer` / `signal` / `relay` / `error` / `peer_left`），因此传输层无需区分。
class CdDirectChannel implements CdSignalingTransport {
  final bool isSender;
  final String room;
  final String peerId;
  final String deviceName;
  final String? directHost;
  final int? directPort;
  final int discoveryPort;
  final int? size;
  void Function(Map<String, dynamic> msg) onMessage;
  void Function(String status) onStatus;

  ServerSocket? _server;
  RawDatagramSocket? _bcast;
  Timer? _beaconTimer;
  Socket? _socket;
  StreamSubscription<String>? _lines;
  String? _remotePeer;
  bool _closed = false;
  bool _connected = false;
  bool _beaconStopped = false;

  /// 发送端实际监听的 TCP 端口（用于生成 CD2 直连邀请码）
  int? get listenPort => _server?.port;

  CdDirectChannel({
    required this.isSender,
    required this.room,
    required this.peerId,
    required this.deviceName,
    required this.onMessage,
    required this.onStatus,
    this.directHost,
    this.directPort,
    this.discoveryPort = CdLanDiscovery.port,
    this.size,
  });

  @override
  bool get connected => _connected && _socket != null;

  @override
  Future<void> connect() async {
    _closed = false;
    if (isSender) {
      await _startListening();
    } else {
      unawaited(_connectOut());
    }
  }

  Future<void> _startListening() async {
    try {
      final server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      if (_closed) {
        await server.close();
        return;
      }
      _server = server;
      server.listen(_accept, onError: (_) {});
      await _startBeacon(server.port);
      onStatus('已开启局域网直连（无需服务器），等待附近设备点「接收文件」…');
    } catch (e) {
      onStatus('无法开启局域网直连: $e');
      onMessage({'t': 'error', 'msg': '无法开启局域网直连: $e'});
    }
  }

  Future<void> _startBeacon(int tcpPort) async {
    try {
      _bcast = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } catch (_) {
      return;
    }
    final payload = utf8.encode(jsonEncode({
      'm': CdLanDiscovery.magic,
      'room': room,
      'port': tcpPort,
      'peer': peerId,
      'name': deviceName,
      'size': size ?? 0,
    }));
    void sendAll() {
      if (_closed || _beaconStopped) return;
      final sock = _bcast;
      if (sock == null) return;
      try {
        sock.send(payload, InternetAddress('255.255.255.255'), discoveryPort);
      } catch (_) {}
      try {
        // 本机回环：同一台电脑上开两个实例（或测试）也能互相发现
        sock.send(payload, InternetAddress.loopbackIPv4, discoveryPort);
      } catch (_) {}
    }

    _beaconTimer?.cancel();
    _beaconTimer = Timer.periodic(CdLanDiscovery.beaconInterval, (_) => sendAll());
    sendAll();
  }

  void _stopBeacon() {
    _beaconStopped = true;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    try {
      _bcast?.close();
    } catch (_) {}
    _bcast = null;
  }

  void _accept(Socket s) {
    if (_closed) {
      try {
        s.destroy();
      } catch (_) {}
      return;
    }
    if (_socket != null) {
      _sendLine({'t': 'error', 'msg': '已有设备连接，请稍后再试'}, s);
      Timer(const Duration(milliseconds: 300), () {
        try {
          s.destroy();
        } catch (_) {}
      });
      return;
    }
    _attachSocket(s);
  }

  Future<void> _connectOut() async {
    final host = directHost;
    final port = directPort;
    if (host == null || port == null) {
      onMessage({'t': 'error', 'msg': '缺少发送方地址，无法直连'});
      return;
    }
    try {
      onStatus('正在直连发送方 $host:$port …');
      final s = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
      if (_closed) {
        s.destroy();
        return;
      }
      _attachSocket(s);
      _sendLine({'t': 'join', 'room': room, 'peer': peerId, 'name': deviceName});
    } catch (e) {
      if (_closed) return;
      onMessage({'t': 'error', 'msg': '连接发送方失败：对方可能已取消，或两台设备不在同一 Wi-Fi / 局域网'});
    }
  }

  void _attachSocket(Socket s) {
    _socket = s;
    try {
      s.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    _lines?.cancel();
    _lines = s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen(
      _onLine,
      onError: (_) => _onSocketClosed(s),
      onDone: () => _onSocketClosed(s),
      cancelOnError: true,
    );
  }

  void _onSocketClosed(Socket s) {
    if (!identical(_socket, s)) return;
    _socket = null;
    final wasConnected = _connected;
    _connected = false;
    if (_closed) return;
    onStatus('直连已断开');
    if (wasConnected) {
      onMessage({'t': 'peer_left'});
    } else if (!isSender) {
      onMessage({'t': 'error', 'msg': '与发送方的连接已断开'});
    }
  }

  void _onLine(String line) {
    if (_closed || line.isEmpty || line.length > 512 * 1024) return;
    Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) return;
      msg = decoded;
    } catch (_) {
      return;
    }
    switch (msg['t']) {
      case 'join':
        // 发送端收到接收端加入请求
        if (!isSender) return;
        if (msg['room'] != room) {
          _sendLine({'t': 'error', 'msg': '房间码不匹配，请重新选择设备'});
          _closeSocket();
          return;
        }
        _remotePeer = msg['peer'] as String?;
        if (_remotePeer == null) return;
        _connected = true;
        _stopBeacon();
        _sendLine({'t': 'peer', 'peer': peerId, 'name': deviceName});
        onMessage({
          't': 'peer',
          'peer': _remotePeer,
          'name': (msg['name'] as String?) ?? '附近设备',
        });
        break;

      case 'peer':
        // 接收端收到发送端的身份 → 通知传输层开始握手
        if (isSender || _connected) return;
        _connected = true;
        _remotePeer = msg['peer'] as String?;
        onMessage(msg);
        break;

      case 'signal':
      case 'error':
        onMessage(msg);
        break;

      case 'relay':
        // 中继帧：直接交给传输层的加密通道（仍是端到端密文，只是走 TCP 直连通道传输）
        final data = msg['data'];
        if (data is String) onMessage({'t': 'relay', 'data': data});
        break;
    }
  }

  void _sendLine(Map<String, dynamic> msg, [Socket? to]) {
    final s = to ?? _socket;
    if (s == null) return;
    try {
      s.add(utf8.encode('${jsonEncode(msg)}\n'));
    } catch (_) {}
  }

  @override
  void signal(Map<String, dynamic> data, String to) {
    if (_closed) return;
    _sendLine({'t': 'signal', 'from': peerId, 'data': data});
  }

  @override
  void relay(Uint8List encryptedPacket, String to) {
    if (_closed) return;
    _sendLine({'t': 'relay', 'from': peerId, 'data': base64.encode(encryptedPacket)});
  }

  void _closeSocket() {
    final s = _socket;
    _socket = null;
    _connected = false;
    _lines?.cancel();
    _lines = null;
    try {
      s?.destroy();
    } catch (_) {}
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _connected = false;
    _stopBeacon();
    _closeSocket();
    final srv = _server;
    _server = null;
    try {
      await srv?.close();
    } catch (_) {}
  }
}
