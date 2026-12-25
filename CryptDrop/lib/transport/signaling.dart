import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 信令服务器 WebSocket 客户端（只传输握手元数据与密文中继）
class CdSignaling {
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

  bool get connected => _channel != null;

  Future<void> connect() async {
    _closed = false;
    _open();
  }

  void _open() {
    if (_closed) return;
    onStatus('正在连接信令服务器 $_uri');
    try {
      final ch = IOWebSocketChannel.connect(
        _uri,
        connectTimeout: const Duration(seconds: 8),
        pingInterval: const Duration(seconds: 20),
      );
      _channel = ch;
      _sub?.cancel();
      _sub = ch.stream.listen(
        (raw) {
          try {
            final decoded = jsonDecode(raw as String);
            if (decoded is Map<String, dynamic>) {
              if (decoded['t'] == 'pong') return;
              onMessage(decoded);
            }
          } catch (_) {}
        },
        onError: (e) {
          _onDisconnect('信令连接异常: $e');
        },
        onDone: () {
          _onDisconnect('信令连接已断开');
        },
      );
      send({'t': 'join', 'room': room, 'peer': peerId, 'name': deviceName});
      onStatus('已连接信令服务器，等待对端加入房间 $room');
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
        send({'t': 'ping'});
      });
    } catch (e) {
      _onDisconnect('无法连接信令服务器: $e');
    }
  }

  void _onDisconnect(String msg) {
    if (_closed) return;
    _channel = null;
    _sub?.cancel();
    _heartbeat?.cancel();
    onStatus('$msg，3 秒后重连...');
    _reconnect?.cancel();
    _reconnect = Timer(const Duration(seconds: 3), _open);
  }

  void send(Map<String, dynamic> msg) {
    if (_closed) return;
    try {
      _channel?.sink.add(jsonEncode(msg));
    } catch (_) {}
  }

  void signal(Map<String, dynamic> data, String to) {
    send({'t': 'signal', 'room': room, 'to': to, 'data': data});
  }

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

  Future<void> close() async {
    _closed = true;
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
