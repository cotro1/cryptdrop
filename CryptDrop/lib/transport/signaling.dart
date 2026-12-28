import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 信令通道抽象：WebSocket 信令服务器（[CdSignaling]）与同局域网 TCP 直连（`CdDirectChannel`）都实现它，
/// 传输状态机 `CdTransfer` 只依赖这个接口，因此可以完全脱离服务器运行。
abstract class CdSignalingTransport {
  bool get connected;

  Future<void> connect();

  void signal(Map<String, dynamic> data, String to);

  void relay(Uint8List encryptedPacket, String to);

  Future<void> close();
}

/// 信令服务器 WebSocket 客户端（只传输握手元数据与密文中继）
class CdSignaling implements CdSignalingTransport {
  final String hostUrl; // e.g. ws://1.2.3.4:8787
  final String room;
  final String peerId;
  final String deviceName;
  final void Function(Map<String, dynamic> msg) onMessage;
  final void Function(String status) onStatus;

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _heartbeat;
  Timer? _reconnect;
  bool _closed = false;
  bool _ready = false;
  int _relaySeq = 0;

  CdSignaling({
    required this.hostUrl,
    required this.room,
    required this.peerId,
    required this.deviceName,
    required this.onMessage,
    required this.onStatus,
  });

  Uri get _uri {
    var base = hostUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (!base.contains('://')) base = 'ws://$base';
    if (base.endsWith('/signaling')) return Uri.parse(base);
    return Uri.parse('$base/signaling');
  }

  /// 只有 WebSocket 握手真正完成后才算已连接
  @override
  bool get connected => _ready && _channel != null;

  @override
  Future<void> connect() async {
    _closed = false;
    _open();
  }

  /// 把底层异常翻译成用户能看懂的提示
  static String _friendly(String msg) {
    final m = msg.toLowerCase();
    if (m.contains('refused') || m.contains('errno = 111') || m.contains('os error: 111')) {
      return '$msg（信令服务器没启动，或地址/端口填错）';
    }
    if (m.contains('timed out') || m.contains('timeout')) {
      return '$msg（连接超时：地址不可达、端口被防火墙拦截，或地址填成了别的设备）';
    }
    if (m.contains('failed host lookup') || m.contains('nodename')) {
      return '$msg（服务器域名无法解析）';
    }
    return msg;
  }

  void _open() {
    if (_closed) return;
    onStatus('正在连接信令服务器 $_uri');
    final IOWebSocketChannel ch;
    try {
      ch = IOWebSocketChannel.connect(
        _uri,
        connectTimeout: const Duration(seconds: 8),
        pingInterval: const Duration(seconds: 20),
      );
    } catch (e) {
      _onDisconnect('无法连接信令服务器: $e');
      return;
    }
    _channel = ch;
    _ready = false;
    _sub?.cancel();
    _sub = ch.stream.listen(
      (raw) {
        if (!identical(_channel, ch)) return;
        try {
          final decoded = jsonDecode(raw as String);
          if (decoded is Map<String, dynamic>) {
            if (decoded['t'] == 'pong') return;
            onMessage(decoded);
          }
        } catch (_) {}
      },
      onError: (e) {
        if (!identical(_channel, ch)) return;
        _onDisconnect('信令连接异常: $e');
      },
      onDone: () {
        if (!identical(_channel, ch)) return;
        _onDisconnect('信令连接已断开');
      },
    );
    // 握手成功前不报“已连接”，也不提前发送 join（sink 会缓冲，但状态会误导用户）
    ch.ready.then((_) {
      if (_closed || !identical(_channel, ch)) return;
      _ready = true;
      send({'t': 'join', 'room': room, 'peer': peerId, 'name': deviceName});
      onStatus('已连接信令服务器，等待对端加入房间 $room');
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
        send({'t': 'ping'});
      });
    }, onError: (e) {
      if (_closed || !identical(_channel, ch)) return;
      _onDisconnect('无法连接信令服务器: $e');
    });
  }

  void _onDisconnect(String msg) {
    if (_closed) return;
    _channel = null;
    _ready = false;
    _sub?.cancel();
    _heartbeat?.cancel();
    onStatus('${_friendly(msg)}，3 秒后重连...');
    _reconnect?.cancel();
    _reconnect = Timer(const Duration(seconds: 3), _open);
  }

  void send(Map<String, dynamic> msg) {
    if (_closed) return;
    try {
      _channel?.sink.add(jsonEncode(msg));
    } catch (_) {}
  }

  @override
  void signal(Map<String, dynamic> data, String to) {
    send({'t': 'signal', 'room': room, 'to': to, 'data': data});
  }

  @override
  void relay(Uint8List encryptedPacket, String to) {
    _relaySeq++;
    send({
      't': 'relay',
      'room': room,
      'to': to,
      'seq': _relaySeq,
      'data': base64.encode(encryptedPacket),
    });
  }

  @override
  Future<void> close() async {
    _closed = true;
    _ready = false;
    send({'t': 'leave'});
    _heartbeat?.cancel();
    _reconnect?.cancel();
    await _sub?.cancel();
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }
}
