import 'dart:async';
import 'dart:typed_data';

import 'direct_link.dart';
import 'mqtt_signaling.dart';
import 'signaling.dart';

/// 发送端「傻瓜模式」的混合信令通道：同时开启
/// - 局域网直连（TCP 监听 + UDP 广播信标，同一 Wi-Fi 一键发现）
/// - 公网中继（公共 MQTT 交换握手元数据，异地/跨网络可用）
///
/// 哪条路先接到对端就用哪条，另一条立即关闭。两条都失败才报错。
/// 数据通道统一走 STUN + UDP 打洞直连，失败时经当前选中的通道转发端到端密文。
class CdHybridChannel implements CdSignalingTransport {
  final CdDirectChannel lan;
  final CdMqttSignaling mqtt;
  final void Function(Map<String, dynamic> msg) onMessage;
  final void Function(String status) onStatus;
  void Function(String brokerUrl)? onBrokerReady;

  CdSignalingTransport? _active;
  bool _closed = false;
  bool _lanFailed = false;
  bool _mqttFailed = false;

  CdHybridChannel({
    required this.lan,
    required this.mqtt,
    required this.onMessage,
    required this.onStatus,
    this.onBrokerReady,
  }) {
    lan.onMessage = (m) => _from(lan, m);
    lan.onStatus = (s) => _statusFrom(lan, s);
    mqtt.onMessage = (m) => _from(mqtt, m);
    mqtt.onStatus = (s) => _statusFrom(mqtt, s);
    mqtt.onBrokerReady = (u) {
      if (!_closed) onBrokerReady?.call(u);
    };
    mqtt.onBrokerError = (e) => _statusFrom(mqtt, e);
  }

  @override
  bool get connected => _active?.connected ?? false;

  /// 公网中继实际连上的地址
  String? get activeBrokerUrl => mqtt.activeBrokerUrl;

  /// 当前是否走同一局域网内的 TCP 直连通道（可靠、无 64KB UDP 分片丢包问题）
  bool get lanActive => identical(_active, lan) && lan.connected;

  @override
  Future<void> connect() async {
    _closed = false;
    await Future.wait([
      lan.connect().catchError((_) {}),
      mqtt.connect().catchError((_) {}),
    ]);
  }

  void _from(CdSignalingTransport ch, Map<String, dynamic> m) {
    if (_closed) return;
    final t = m['t'];
    if (t == 'error') {
      if (ch == lan) {
        _lanFailed = true;
      } else {
        _mqttFailed = true;
      }
      // 只有两条路都走不通才让传输失败；否则静默走另一条
      if (_active == null && _lanFailed && _mqttFailed) {
        onMessage({'t': 'error', 'msg': '局域网直连与公网中继均不可用：${m['msg']}'});
      }
      return;
    }
    if (_active == null && t == 'peer') _activate(ch);
    if (_active != ch) return;
    onMessage(m);
  }

  void _activate(CdSignalingTransport winner) {
    _active = winner;
    final loser = winner == lan ? mqtt : lan;
    onStatus(winner == lan ? '已通过局域网直连建立控制通道' : '已通过公共中继建立公网控制通道');
    unawaited(loser.close());
  }

  void _statusFrom(CdSignalingTransport ch, String s) {
    if (_closed) return;
    if (_active == null || _active == ch) onStatus(s);
  }

  @override
  void signal(Map<String, dynamic> data, String to) {
    _active?.signal(data, to);
  }

  @override
  void relay(Uint8List encryptedPacket, String to) {
    _active?.relay(encryptedPacket, to);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await Future.wait([
      lan.close().catchError((_) {}),
      mqtt.close().catchError((_) {}),
    ]);
  }
}
