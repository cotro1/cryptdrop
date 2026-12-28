import 'protocol.dart';

const String _leadTrim = r'''^[\s"'“”‘’「」【】<>()（）。，,;；]+''';
const String _trailTrim = r'''[\s"'“”‘’「」【】<>()（）。，,;；]+$''';

/// 「傻瓜模式」邀请码，三种都只携带公开连接信息，不含任何密钥/口令：
///
/// - `CD1 <6位房间码> <信令服务器地址>`，形如 `CD1 8F3K2Q ws://192.168.0.105:8787`
///   （自建/公共 CryptDrop 信令服务器，可打洞/中继）
/// - `CD2 <6位房间码> <host:port>`，形如 `CD2 8F3K2Q 192.168.0.105:51234`
///   （局域网 TCP 直连发送方，**不需要任何服务器**）
/// - `CD3 <6位房间码> <一次性令牌> <公共中继 wss://...>`，形如
///   `CD3 8F3K2Q 7c1f9a20b3d4e5f6 wss://broker.emqx.io:8084/mqtt`
///   （**公网互传、零配置**：经公共消息中继交换握手元数据，数据优先 UDP 打洞直连，
///   打洞失败才用该中继转发端到端密文）
///
/// 快速模式固定使用 X25519 临时 ECDH，握手后界面会展示 6 位安全码供双方核对。
class CdInvite {
  final String room;

  /// CD1：信令服务器地址；CD3：公共中继地址
  final String? serverUrl;

  /// CD3：公共中继连接成功时实际使用的地址
  final String? brokerUrl;

  /// CD3：生成公网会合主题用的一次性随机令牌
  final String? token;

  /// CD2：局域网直连发送方地址
  final String? host;
  final int? port;

  const CdInvite({required this.room, this.serverUrl, this.brokerUrl, this.token, this.host, this.port});

  bool get isDirect => host != null && port != null;
  bool get isMqtt => brokerUrl != null;

  static String build({required String room, required String serverUrl}) {
    final r = CdUtil.normalizeRoom(room);
    final s = CdUtil.normalizeServerUrl(serverUrl);
    return 'CD1 $r $s';
  }

  static String buildDirect({required String room, required String host, required int port}) {
    final r = CdUtil.normalizeRoom(room);
    return 'CD2 $r $host:$port';
  }

  static String buildMqtt({required String room, required String token, required String brokerUrl}) {
    final r = CdUtil.normalizeRoom(room);
    final b = CdUtil.normalizeServerUrl(brokerUrl);
    return 'CD3 $r $token $b';
  }

  /// 宽松解析：接受任意空白/竖线分隔、大小写前缀、多余引号或句末标点、省略 `ws://` 的地址。
  static CdInvite? tryParse(String text) {
    var cleaned = text.trim();
    if (cleaned.isEmpty) return null;
    // 去掉常见包裹符号/句末标点（聊天软件里复制可能带上）
    cleaned = cleaned.replaceAll(RegExp(_leadTrim), '');
    cleaned = cleaned.replaceAll(RegExp(_trailTrim), '');
    cleaned = cleaned.replaceAll('\u3000', ' ').replaceAll('\r', ' ').replaceAll('\n', ' ');
    final parts = cleaned.split(RegExp(r'[\s|]+')).where((e) => e.isNotEmpty).toList();
    if (parts.length < 3) return null;
    final kind = parts.first.toUpperCase();
    if (kind != 'CD1' && kind != 'CD2' && kind != 'CD3') return null;
    final room = CdUtil.normalizeRoom(parts[1]);
    if (room.length != 6) return null;

    if (kind == 'CD1') {
      final serverUrl = CdUtil.normalizeServerUrl(parts.sublist(2).join());
      if (serverUrl.isEmpty) return null;
      return CdInvite(room: room, serverUrl: serverUrl);
    }

    if (kind == 'CD3') {
      if (parts.length < 4) return null;
      final token = parts[2];
      if (!RegExp(r'^[0-9a-fA-F]{8,64}$').hasMatch(token)) return null;
      final brokerUrl = CdUtil.normalizeServerUrl(parts.sublist(3).join());
      if (brokerUrl.isEmpty) return null;
      return CdInvite(room: room, token: token, brokerUrl: brokerUrl, serverUrl: brokerUrl);
    }

    // CD2：host:port，也接受 `host port` 分开写
    var host = '';
    int? port;
    final joined = parts.sublist(2).join();
    if (joined.contains(':')) {
      final idx = joined.lastIndexOf(':');
      host = joined.substring(0, idx);
      port = int.tryParse(joined.substring(idx + 1));
    } else if (parts.length >= 4) {
      host = parts[2];
      port = int.tryParse(parts[3]);
    }
    if (host.isEmpty || host.contains('/') || port == null || port <= 0 || port > 65535) return null;
    return CdInvite(room: room, host: host, port: port);
  }
}
