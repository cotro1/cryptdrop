import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 桌面端「傻瓜模式」的本地服务器支持：
/// 优先复用已在跑的信令服务器，否则自动拉起与客户端同目录的内置信令服务，
/// 并挑选最可能被手机访问到的局域网 IPv4 地址写进邀请码。
class CdLocalServer {
  static const int defaultPort = 8787;

  /// 静默守护版（无黑窗）优先，其次是命令行版
  static const List<String> bundleNames = [
    'CryptDrop-SignalingDaemon.exe',
    'CryptDrop-SignalingDaemon',
    'CryptDrop-SignalingServer.exe',
    'CryptDrop-SignalingServer',
  ];

  /// 探测 `GET /health`，返回是否为本项目的信令服务器
  static Future<bool> isHealthy({
    String host = '127.0.0.1',
    int port = defaultPort,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(Uri.parse('http://$host:$port/health')).timeout(timeout);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) return false;
      final body = await resp.transform(utf8.decoder).join().timeout(timeout);
      return body.contains('"ok"');
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 在客户端可执行文件附近（含开发目录回退）查找内置信令服务程序
  static String? findBundledServer() {
    final dirs = <String>[];
    void addDir(Directory d) {
      try {
        if (d.existsSync()) dirs.add(d.path);
      } catch (_) {}
    }

    try {
      final exeDir = File(Platform.resolvedExecutable).parent;
      addDir(exeDir);
      addDir(exeDir.parent);
      addDir(exeDir.parent.parent);
    } catch (_) {}
    try {
      final cwd = Directory.current;
      addDir(cwd);
      final rel = Directory('${cwd.path}${Platform.pathSeparator}release');
      addDir(rel);
      if (rel.existsSync()) {
        final subs = rel.listSync().whereType<Directory>().toList()
          ..sort((a, b) => b.path.compareTo(a.path));
        for (final d in subs) {
          addDir(d);
        }
      }
    } catch (_) {}

    for (final dir in dirs) {
      for (final name in bundleNames) {
        final f = File('$dir${Platform.pathSeparator}$name');
        try {
          if (f.existsSync()) return f.path;
        } catch (_) {}
      }
    }
    return null;
  }

  static Future<int> _freePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final p = s.port;
    await s.close();
    return p;
  }

  /// 确保本机信令服务器可用。
  /// 成功返回 `{url: ws://127.0.0.1:<port>, port: <port>, started: bool}`；
  /// 失败返回 `{error: 原因}`。
  static Future<({String? url, int? port, bool started, String? error})> ensureLocal({
    int preferredPort = defaultPort,
    bool allowStart = true,
  }) async {
    // 1) 已有服务在跑（可能是之前自动启动的、或用户自己开的 GUI/命令行）→ 直接复用
    if (await isHealthy(port: preferredPort)) {
      return (url: 'ws://127.0.0.1:$preferredPort', port: preferredPort, started: false, error: null);
    }
    if (!allowStart) {
      return (url: null, port: null, started: false, error: '本机信令服务器未运行');
    }
    final exe = findBundledServer();
    if (exe == null) {
      return (url: null, port: null, started: false, error: '未找到内置信令服务器（CryptDrop-SignalingDaemon.exe / CryptDrop-SignalingServer.exe）');
    }

    // 2) 优先用默认端口；被别的程序占用则换一个空闲端口
    var port = preferredPort;
    Future<bool> tryStart(int p) async {
      try {
        await Process.start(
          exe,
          ['--host', '0.0.0.0', '--port', '$p'],
          workingDirectory: File(exe).parent.path,
          mode: ProcessStartMode.detached,
        );
      } catch (e) {
        return false;
      }
      final sw = Stopwatch()..start();
      while (sw.elapsed < const Duration(seconds: 15)) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (await isHealthy(port: p)) return true;
      }
      return false;
    }

    if (await tryStart(port)) {
      return (url: 'ws://127.0.0.1:$port', port: port, started: true, error: null);
    }
    try {
      final alt = await _freePort();
      if (alt != port && await tryStart(alt)) {
        return (url: 'ws://127.0.0.1:$alt', port: alt, started: true, error: null);
      }
    } catch (_) {}

    return (url: null, port: null, started: false, error: '内置信令服务器启动失败（可能被防火墙/安全软件拦截）');
  }

  static const _virtualHints = [
    'vethernet',
    'hyper-v',
    'vmware',
    'virtualbox',
    'vbox',
    'virtual',
    'tap',
    'tun',
    'wintun',
    'wireguard',
    'openvpn',
    'zerotier',
    'tailscale',
    'hamachi',
    'radmin',
    'wsl',
    'docker',
    'loopback',
    'bluetooth',
    'npcap',
    'meta',
    'mihomo',
    'clash',
    'sing-box',
    'v2ray',
  ];

  static int _ipScore(String ip, String iface) {
    final name = iface.toLowerCase();
    var score = 0;
    if (name.contains('wi-fi') || name.contains('wifi') || name.contains('wlan') || name.contains('wireless')) {
      score += 30;
    } else if (name.contains('ethernet') || name.contains('以太网') || name.contains('eth') || name.contains('en')) {
      score += 20;
    }
    if (_virtualHints.any((h) => name.contains(h))) score -= 60;
    if (ip.startsWith('192.168.')) {
      score += 15;
    } else if (ip.startsWith('10.')) {
      score += 10;
    } else if (RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) {
      score += 5;
    }
    return score;
  }

  /// 本机局域网 IPv4 列表（按最可能被同一 Wi-Fi/局域网内手机访问到的顺序排序；排除回环/链路本地）
  static Future<List<String>> lanIps() async {
    final scored = <({String ip, int score, String iface})>[];
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (addr.isLoopback || addr.isLinkLocal) continue;
          if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(ip)) continue;
          scored.add((ip: ip, score: _ipScore(ip, iface.name), iface: iface.name));
        }
      }
    } catch (_) {}
    scored.sort((a, b) => b.score.compareTo(a.score));
    final out = <String>[];
    for (final s in scored) {
      if (!out.contains(s.ip)) out.add(s.ip);
    }
    return out;
  }
}
