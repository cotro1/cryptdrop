import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:web_socket_channel/io.dart';

import 'signaling.dart';

/// 公网 P2P 的「零配置信令」：借用公共 MQTT 消息中继（WebSocket）交换极小的握手元数据，
/// 不需要用户自己部署/购买服务器。
///
/// - 主题由「房间码 + 一次性随机令牌」哈希得到（`cryptdrop/v1/<32位hex>`），不可枚举；
/// - 中继只看到公开的握手元数据与（兜底时的）端到端密文，永远看不到密钥和明文；
/// - 数据优先走 STUN + UDP 打洞直连，打洞失败才用本通道转发密文（AES-256-GCM 密文包）。
///
/// 内部自带最小 MQTT 3.1.1（over WebSocket, QoS 0）客户端，无额外依赖。
class CdMqttSignaling implements CdSignalingTransport {
  /// 公共中继列表（按顺序尝试，第一个可用的写进邀请码）
  static const List<String> defaultBrokers = [
    'wss://broker.emqx.io:8084/mqtt',
    'wss://test.mosquitto.org:8081/mqtt',
  ];

  final List<String> brokerUrls;
  final String room;

  /// 一次性随机令牌（邀请码里带），与房间码一起哈希出不可枚举的 MQTT 主题
  final String token;
  final String peerId;
  final String deviceName;

  void Function(Map<String, dynamic> msg) onMessage;
  void Function(String status) onStatus;
  void Function(String brokerUrl)? onBrokerReady;
  void Function(String brokerUrl)? onBrokerError;

  IOWebSocketChannel? _channel;
  StreamSubscription? _sub;
  final List<int> _rx = [];
  int _brokerIndex = 0;
  int _txPacketId = 1;
  String? _activeUrl;
  bool _closed = false;
  bool _mqttConnected = false;
  bool _exhaustedReported = false;
  String? _peer;
  String? _peerName;
  Timer? _presenceTimer;
  Timer? _pingTimer;
  Timer? _connackTimer;
  Timer? _reconnectTimer;
  DateTime _lastInbound = DateTime.now();

  CdMqttSignaling({
    required this.room,
    required this.token,
    required this.peerId,
    required this.deviceName,
    required this.onMessage,
    required this.onStatus,
    this.onBrokerReady,
    this.onBrokerError,
    List<String>? brokers,
  }) : brokerUrls = (brokers == null || brokers.isEmpty) ? List.of(defaultBrokers) : brokers;

  @override
  bool get connected => _mqttConnected && _channel != null;

  /// 实际连上的中继地址（用于生成邀请码）
  String? get activeBrokerUrl => _activeUrl;

  String get topic {
    final h = hex.encode(crypto_pkg.sha256.convert(utf8.encode('cryptdrop-mqtt-v1|$room|$token')).bytes);
    return 'cryptdrop/v1/${h.substring(0, 32)}';
  }

  @override
  Future<void> connect() async {
    _closed = false;
    _brokerIndex = 0;
    _exhaustedReported = false;
    _openNext();
  }

  void _openNext() {
    if (_closed) return;
    if (brokerUrls.isEmpty) {
      const e = '没有可用的公共中继地址';
      onBrokerError?.call(e);
      onMessage({'t': 'error', 'msg': e});
      return;
    }
    final url = brokerUrls[_brokerIndex % brokerUrls.length];
    _activeUrl = url;
    onStatus('正在连接公共中继 ${_shortUrl(url)} …');
    final IOWebSocketChannel ch;
    try {
      ch = IOWebSocketChannel.connect(
        Uri.parse(url),
        protocols: const ['mqtt'],
        connectTimeout: const Duration(seconds: 8),
        pingInterval: const Duration(seconds: 25),
      );
    } catch (e) {
      _onAttemptFailed('$e');
      return;
    }
    _channel = ch;
    _mqttConnected = false;
    _rx.clear();
    _sub?.cancel();
    _sub = ch.stream.listen(
      (raw) {
        if (_closed || !identical(_channel, ch)) return;
        _lastInbound = DateTime.now();
        final bytes = raw is String ? utf8.encode(raw) : (raw as List<int>);
        _feed(bytes);
      },
      onError: (e) {
        if (!identical(_channel, ch)) return;
        _onSocketClosed('公共中继连接异常: $e');
      },
      onDone: () {
        if (!identical(_channel, ch)) return;
        _onSocketClosed('公共中继连接已断开');
      },
    );
    ch.ready.then((_) {
      if (_closed || !identical(_channel, ch)) return;
      _send(_mqttConnectPacket());
      _connackTimer?.cancel();
      _connackTimer = Timer(const Duration(seconds: 6), () {
        if (_closed || !identical(_channel, ch) || _mqttConnected) return;
        _onAttemptFailed('连接超时');
      });
    }, onError: (e) {
      if (_closed || !identical(_channel, ch)) return;
      _onAttemptFailed('$e');
    });
  }

  static String _shortUrl(String url) {
    try {
      final u = Uri.parse(url);
      return '${u.host}${u.hasPort ? ':${u.port}' : ''}';
    } catch (_) {
      return url;
    }
  }

  void _onAttemptFailed(String reason) {
    if (_closed) return;
    _connackTimer?.cancel();
    _dropSocket();
    _brokerIndex++;
    if (_brokerIndex % brokerUrls.length == 0 && _brokerIndex >= brokerUrls.length) {
      // 所有中继都试过一轮还是不行
      final err = '连接公共中继失败：$reason';
      if (!_exhaustedReported) {
        _exhaustedReported = true;
        onBrokerError?.call(err);
        onMessage({'t': 'error', 'msg': err});
      }
      _scheduleReconnect(const Duration(seconds: 5), resetIndex: true);
      return;
    }
    _openNext();
  }

  void _scheduleReconnect(Duration delay, {bool resetIndex = false}) {
    if (_closed) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () {
      if (_closed) return;
      if (resetIndex) _brokerIndex = 0;
      _openNext();
    });
  }

  void _dropSocket() {
    _connackTimer?.cancel();
    _connackTimer = null;
    _presenceTimer?.cancel();
    _presenceTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _mqttConnected = false;
    _rx.clear();
    _sub?.cancel();
    _sub = null;
    final ch = _channel;
    _channel = null;
    try {
      ch?.sink.close();
    } catch (_) {}
  }

  void _onSocketClosed(String reason) {
    if (_closed) return;
    final wasConnected = _mqttConnected;
    _connackTimer?.cancel();
    _dropSocket();
    if (!wasConnected) {
      _onAttemptFailed(reason);
      return;
    }
    onStatus('$reason，正在重连…');
    _scheduleReconnect(const Duration(seconds: 2), resetIndex: false);
  }

  // --------------------------------------------------------------------------
  // MQTT 3.1.1 最小实现（仅 QoS 0 发布/订阅 + 心跳）
  // --------------------------------------------------------------------------

  static List<int> _varint(int n) {
    final out = <int>[];
    var v = n;
    while (true) {
      var b = v % 128;
      v ~/= 128;
      if (v > 0) b |= 0x80;
      out.add(b);
      if (v == 0) break;
    }
    return out;
  }

  void _send(List<int> bytes) {
    try {
      _channel?.sink.add(bytes);
    } catch (_) {}
  }

  List<int> _packet(int header, List<int> body) => [header, ..._varint(body.length), ...body];

  List<int> _mqttConnectPacket() {
    final clientId = utf8.encode('cd${peerId.substring(0, 12)}_${(DateTime.now().microsecondsSinceEpoch & 0xFFFFFFF).toRadixString(36)}');
    final body = <int>[
      0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, // "MQTT"
      0x04, // protocol level 4
      0x02, // clean session
      0x00, 0x1E, // keepalive 30s
      (clientId.length >> 8) & 0xFF, clientId.length & 0xFF, ...clientId,
    ];
    return _packet(0x10, body);
  }

  List<int> _mqttSubscribePacket(String t) {
    final id = _txPacketId++;
    final tb = utf8.encode(t);
    return _packet(0x82, [
      (id >> 8) & 0xFF, id & 0xFF, //
      (tb.length >> 8) & 0xFF, tb.length & 0xFF, ...tb, 0x00, // QoS 0
    ]);
  }

  List<int> _mqttPublishPacket(String t, List<int> payload) {
    final tb = utf8.encode(t);
    return _packet(0x30, [(tb.length >> 8) & 0xFF, tb.length & 0xFF, ...tb, ...payload]);
  }

  void _feed(List<int> chunk) {
    _rx.addAll(chunk);
    while (true) {
      if (_rx.length < 2) return;
      final header = _rx[0];
      var mult = 1;
      var remLen = 0;
      var pos = 1;
      var complete = false;
      for (var i = 0; i < 4; i++) {
        if (pos >= _rx.length) return;
        final b = _rx[pos++];
        remLen += (b & 0x7F) * mult;
        if ((b & 0x80) == 0) {
          complete = true;
          break;
        }
        mult *= 128;
      }
      if (!complete) return;
      final total = pos + remLen;
      if (_rx.length < total) return;
      final body = Uint8List.fromList(_rx.sublist(pos, total));
      _rx.removeRange(0, total);
      _onMqttPacket(header, body);
    }
  }

  void _onMqttPacket(int header, Uint8List body) {
    final type = header >> 4;
    switch (type) {
      case 2: // CONNACK
        if (body.length < 2 || _closed) return;
        final rc = body[1];
        if (rc != 0) {
          _onAttemptFailed('中继拒绝连接（返回码 $rc）');
          return;
        }
        _connackTimer?.cancel();
        _connackTimer = null;
        _mqttConnected = true;
        _exhaustedReported = false;
        _lastInbound = DateTime.now();
        _send(_mqttSubscribePacket(topic));
        _startTimers();
        final url = _activeUrl;
        if (url != null) onBrokerReady?.call(url);
        onStatus('公网通道已就绪（${_shortUrl(url ?? '')}，无需自建服务器）');
        if (_peer == null) _publishPresence();
        break;

      case 3: // PUBLISH
        var p = 0;
        if (body.length < 2) return;
        final tlen = (body[p] << 8) | body[p + 1];
        p += 2;
        if (body.length < p + tlen) return;
        final t = utf8.decode(body.sublist(p, p + tlen), allowMalformed: true);
        p += tlen;
        final qos = (header >> 1) & 3;
        if (qos > 0) {
          if (body.length < p + 2) return;
          final pid = (body[p] << 8) | body[p + 1];
          if (qos == 1) _send([0x40, 0x02, (pid >> 8) & 0xFF, pid & 0xFF]);
          p += 2;
        }
        if (t != topic || p > body.length) return;
        try {
          final decoded = jsonDecode(utf8.decode(body.sublist(p), allowMalformed: true));
          if (decoded is Map<String, dynamic>) _onBrokerMessage(decoded);
        } catch (_) {}
        break;

      case 13: // PINGRESP
        _lastInbound = DateTime.now();
        break;
    }
  }

  void _startTimers() {
    _presenceTimer?.cancel();
    _presenceTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      if (_closed || !_mqttConnected) return;
      if (_peer == null) _publishPresence();
    });
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_closed || !_mqttConnected) return;
      if (DateTime.now().difference(_lastInbound) > const Duration(seconds: 50)) {
        _onSocketClosed('公共中继心跳超时');
        return;
      }
      _send([0xC0, 0x00]);
    });
  }

  void _publishPresence() {
    _publish({'t': 'join', 'room': room, 'peer': peerId, 'name': deviceName});
  }

  void _publish(Map<String, dynamic> m) {
    if (!_mqttConnected || _closed) return;
    try {
      _send(_mqttPublishPacket(topic, utf8.encode(jsonEncode(m))));
    } catch (_) {}
  }

  void _onBrokerMessage(Map<String, dynamic> m) {
    if (_closed) return;
    final t = m['t'];
    switch (t) {
      case 'join':
        final p = m['peer'];
        if (p is! String || p == peerId) return;
        _notePeer(p, m['name'] is String ? m['name'] as String : null);
        break;

      case 'signal':
        final from = m['from'];
        final to = m['to'];
        final data = m['data'];
        if (from is! String || from == peerId) return;
        if (to is! String || to != peerId) return;
        if (data is! Map<String, dynamic>) return;
        _notePeer(from, null);
        onMessage({'t': 'signal', 'from': from, 'data': data});
        break;

      case 'relay':
        final from = m['from'];
        final to = m['to'];
        final data = m['data'];
        if (from is! String || from == peerId) return;
        if (to is! String || to != peerId) return;
        if (data is! String) return;
        _notePeer(from, null);
        onMessage({'t': 'relay', 'data': data});
        break;

      case 'bye':
        final from = m['from'];
        if (from is String && from == _peer) {
          onMessage({'t': 'peer_left'});
        }
        break;
    }
  }

  void _notePeer(String p, String? name) {
    if (_peer != null) {
      if (_peer == p && _peerName == null && name != null) _peerName = name;
      return;
    }
    _peer = p;
    _peerName = name;
    onMessage({'t': 'peer', 'peer': p, 'name': (name == null || name.trim().isEmpty) ? '对方设备' : name.trim()});
  }

  @override
  void signal(Map<String, dynamic> data, String to) {
    _publish({'t': 'signal', 'from': peerId, 'to': to, 'data': data});
  }

  @override
  void relay(Uint8List encryptedPacket, String to) {
    _publish({'t': 'relay', 'from': peerId, 'to': to, 'data': base64.encode(encryptedPacket)});
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _reconnectTimer?.cancel();
    _connackTimer?.cancel();
    if (_mqttConnected) {
      try {
        final peer = _peer;
        if (peer != null) _publish({'t': 'bye', 'from': peerId});
        _send([0xE0, 0x00]);
      } catch (_) {}
    }
    _dropSocket();
  }
}
