import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/invite.dart';
import 'core/local_server.dart';
import 'core/protocol.dart';
import 'transport/direct_link.dart';
import 'transport/mqtt_signaling.dart';
import 'transport/transfer.dart';
import 'ui/app_strings.dart';
import 'ui/app_theme.dart';
import 'ui/cd_icons.dart';
import 'ui/chrome.dart';
import 'ui/terminal_intro.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final prefs = await SharedPreferences.getInstance();
    CdThemeStore.instance.restore(
      uiStyle: prefs.getString('uiStyle'),
      palette: prefs.getString('palette'),
      legacy: prefs.getString('introTheme'),
    );
    CdLangStore.instance.applyCode(prefs.getString('lang'));
  } catch (_) {}
  runApp(const CryptDropApp());
}

class CryptDropApp extends StatefulWidget {
  const CryptDropApp({super.key, this.showIntro});

  /// null = 桌面端自动播放终端开机动画；false 跳过（测试/移动端）；true 强制播放
  final bool? showIntro;

  @override
  State<CryptDropApp> createState() => _CryptDropAppState();
}

class _CryptDropAppState extends State<CryptDropApp> {
  @override
  void initState() {
    super.initState();
    _restorePrefs();
  }

  Future<void> _restorePrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted) return;
      CdThemeStore.instance.restore(
        uiStyle: p.getString('uiStyle'),
        palette: p.getString('palette'),
        legacy: p.getString('introTheme'),
      );
      CdLangStore.instance.applyCode(p.getString('lang'));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[CdThemeStore.instance, CdLangStore.instance]),
      builder: (context, _) {
        final theme = CdThemeStore.instance.value;
        final strings = CdStrings(CdLangStore.instance.value);
        final td = cdBuildTheme(theme);
        return CdI18n(
          s: strings,
          child: MaterialApp(
            title: 'CryptDrop',
            debugShowCheckedModeBanner: false,
            theme: td,
            darkTheme: td,
            themeMode: ThemeMode.dark,
            home: CdIntroGate(enabled: widget.showIntro, child: const HomePage()),
          ),
        );
      },
    );
  }
}

/// 主界面内部视图：欢迎首页 / 传输文件 / 接收文件 / 设置 / 传输会话。
enum _CdPanel { home, send, receive, settings, session }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  // 桌面端可默认连本机；Android 上 127.0.0.1 是手机自己，必须由用户填服务器地址
  final _serverCtrl = TextEditingController(text: Platform.isAndroid ? '' : 'ws://127.0.0.1:8787');
  final _roomCtrl = TextEditingController(text: CdUtil.generateRoom());
  final _passwordCtrl = TextEditingController();
  final _pskCtrl = TextEditingController();
  final _deviceNameCtrl = TextEditingController(text: _defaultDeviceName());

  SharedPreferences? _prefs;
  CdTransfer? _transfer;
  CdProgress _progress = CdProgress(
    state: CdTransferState.idle,
    link: CdLinkType.none,
    message: cdT('点「传输文件」或「接收文件」即可，无需任何配置', 'Just pick Transfer Files or Receive Files — no setup needed'),
  );
  final List<String> _logs = [];
  bool _busy = false;
  bool _advancedOpen = false;
  bool _acceptDialogShown = false;
  String? _selectedFile;
  int? _selectedFileSize;
  String? _saveDir;
  String? _savedPath;
  CdKeyMode _mode = CdKeyMode.ecdh;
  bool _isSender = true;
  bool _obscurePassword = true;

  /// 高级设置里手动填过信令服务器：快速模式也优先尊重它（点「改回自动」可清除）
  bool _manualServer = false;

  /// 傻瓜模式：当前发送邀请码、房间码、可切换的本机 IP 候选
  String? _quickInvite;
  String? _quickRoom;
  bool _quickFlow = false;
  List<String> _quickIps = const <String>[];
  int _quickIpIndex = 0;
  int _quickPort = 0;

  /// 本次快速传输是局域网直连（真），还是经服务器/公共中继（假）
  bool _quickDirect = false;

  /// 公共中继迟迟连不上时，用于回退展示 CD2 局域网直连邀请码
  Timer? _quickInviteFallbackTimer;

  /// 每次开始传输递增；旧会话迟到的回调（进度/日志/弹窗）据此丢弃，避免串台
  int _runId = 0;

  _CdPanel _panel = _CdPanel.home;
  late final AnimationController _entrance;

  static String _defaultDeviceName() {
    try {
      return '${Platform.localHostname} (${Platform.operatingSystem})';
    } catch (_) {
      return 'CryptDrop';
    }
  }

  @override
  void initState() {
    super.initState();
    _entrance = AnimationController(vsync: this, duration: const Duration(milliseconds: 950));
    _entrance.forward();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _prefs = p);
    final savedServer = p.getString('server')?.trim() ?? '';
    if (savedServer.isNotEmpty) _serverCtrl.text = savedServer;
    _manualServer = p.getBool('manualServer') ?? false;
    _roomCtrl.text = p.getString('room') ?? _roomCtrl.text;
    _deviceNameCtrl.text = p.getString('deviceName') ?? _deviceNameCtrl.text;
    _pskCtrl.text = p.getString('psk') ?? '';
    final modeName = p.getString('mode');
    if (modeName != null) {
      _mode = CdKeyModeExt.fromWire(modeName);
    }
  }

  Future<void> _savePrefs() async {
    final p = _prefs;
    if (p == null) return;
    await p.setString('server', _serverCtrl.text.trim());
    await p.setBool('manualServer', _manualServer);
    await p.setString('room', CdUtil.normalizeRoom(_roomCtrl.text));
    await p.setString('deviceName', _deviceNameCtrl.text.trim());
    await p.setString('psk', _pskCtrl.text.trim());
    await p.setString('mode', _mode.wireName);
  }

  void _log(String s) {
    final now = DateTime.now();
    final time = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    if (!mounted) return;
    setState(() {
      _logs.insert(0, '[$time] $s');
      if (_logs.length > 120) _logs.removeLast();
    });
  }

  Future<bool> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(withData: false, allowMultiple: false);
    if (result == null || result.files.isEmpty) return false;
    final path = result.files.single.path;
    if (path == null) return false;
    int? size;
    try {
      size = await File(path).length();
    } catch (_) {}
    if (!mounted) return true;
    setState(() {
      _selectedFile = path;
      _selectedFileSize = size;
    });
    return true;
  }

  Future<void> _pickSaveDir() async {
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null) return;
    setState(() => _saveDir = dir);
  }

  // ---------------------------------------------------------------------------
  // 视图切换与重置
  // ---------------------------------------------------------------------------

  bool get _sendActive => _quickFlow && _isSender && (_busy || _quickInvite != null || _progress.state != CdTransferState.idle);
  bool get _receiveActive => _quickFlow && !_isSender && (_busy || _progress.state != CdTransferState.idle);

  void _backHome() {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _panel = _CdPanel.home);
  }

  void _resetSession() {
    _quickInviteFallbackTimer?.cancel();
    _quickInviteFallbackTimer = null;
    _runId++;
    if (!mounted) return;
    setState(() {
      _busy = false;
      _acceptDialogShown = false;
      _quickFlow = false;
      _quickInvite = null;
      _quickIps = const <String>[];
      _quickIpIndex = 0;
      _quickPort = 0;
      _quickDirect = false;
      _savedPath = null;
      _progress = CdProgress(
        state: CdTransferState.idle,
        link: CdLinkType.none,
        message: cdT('点「传输文件」或「接收文件」即可，无需任何配置', 'Just pick Transfer Files or Receive Files — no setup needed'),
      );
    });
  }

  void _resetAndGo(_CdPanel target) {
    _resetSession();
    if (!mounted) return;
    setState(() => _panel = target);
  }

  void _openSend() {
    if (_busy) {
      setState(() => _panel = _CdPanel.session);
      return;
    }
    _resetSession();
    setState(() => _panel = _CdPanel.send);
  }

  void _openReceive() {
    if (_busy) {
      setState(() => _panel = _CdPanel.session);
      return;
    }
    _resetSession();
    setState(() => _panel = _CdPanel.receive);
  }

  void _openSettings() {
    if (_busy) return;
    _resetSession();
    setState(() => _panel = _CdPanel.settings);
  }

  // ---------------------------------------------------------------------------
  // 傻瓜模式：一键发送 / 一键接收（局域网直连 + 公网中继，零配置）
  // ---------------------------------------------------------------------------

  /// 选文件 → 同时开启「局域网直连」与「公网中继」→ 生成邀请码 → 等待对方
  Future<void> _quickSend() async {
    if (_busy) return;
    final picked = await _pickFile();
    if (!picked || !mounted) return;
    final room = CdUtil.generateRoom();
    final token = CdUtil.randomHex(8);
    setState(() {
      _mode = CdKeyMode.ecdh;
      _isSender = true;
      _passwordCtrl.clear();
      _pskCtrl.clear();
      _roomCtrl.text = room;
      _quickFlow = true;
      _quickDirect = true;
      _quickRoom = room;
      _quickInvite = null;
      _quickIps = const <String>[];
      _quickIpIndex = 0;
      _quickPort = 0;
      _panel = _CdPanel.send;
    });
    await _start(
      quick: true,
      direct: true,
      usePublic: true,
      mqttToken: token,
      onBrokerReady: (url) {
        if (!mounted || !_busy || !_quickFlow || !_isSender || _quickRoom != room) return;
        unawaited(_setPublicInvite(room, token, url));
      },
    );
    if (!mounted || !_busy) return;
    // 公网中继 12 秒还没就绪：给出局域网直连邀请码 CD2 兜底（同 Wi-Fi 可直接粘贴/扫码）
    _quickInviteFallbackTimer?.cancel();
    _quickInviteFallbackTimer = Timer(const Duration(seconds: 12), () {
      if (!mounted || !_busy || !_quickFlow || !_isSender || _quickInvite != null) return;
      unawaited(_setLocalFallbackInvite(room));
    });
  }

  Future<void> _setPublicInvite(String room, String token, String brokerUrl) async {
    if (!mounted || !_quickFlow || !_isSender || _quickRoom != room) return;
    setState(() {
      _quickInvite = CdInvite.buildMqtt(room: room, token: token, brokerUrl: brokerUrl);
      _quickIps = const <String>[];
      _quickIpIndex = 0;
    });
  }

  Future<void> _setLocalFallbackInvite(String room) async {
    final port = _transfer?.directListenPort ?? 0;
    if (port <= 0) return;
    final ips = await CdLocalServer.lanIps();
    if (!mounted || !_quickFlow || !_isSender || _quickRoom != room) return;
    final host = ips.isNotEmpty ? ips.first : '127.0.0.1';
    setState(() {
      _quickIps = ips;
      _quickIpIndex = 0;
      _quickPort = port;
      _quickInvite = CdInvite.buildDirect(room: room, host: host, port: port);
    });
  }

  /// 接收文件：点了附近一台设备
  Future<void> _beginReceiveBeacon(CdLanBeacon beacon) async {
    if (_busy) return;
    setState(() {
      _mode = CdKeyMode.ecdh;
      _isSender = false;
      _passwordCtrl.clear();
      _pskCtrl.clear();
      _roomCtrl.text = beacon.room;
      _quickFlow = true;
      _quickDirect = true;
      _quickRoom = beacon.room;
      _quickInvite = null;
      _quickIps = const <String>[];
      _quickIpIndex = 0;
    });
    await _start(quick: true, direct: true, directHost: beacon.host, directPort: beacon.port);
  }

  /// 接收文件：粘贴了邀请码（CD3 公网 / CD2 局域网 / CD1 服务器）
  Future<void> _beginReceiveInvite(CdInvite inv) async {
    if (_busy) return;
    setState(() {
      _mode = CdKeyMode.ecdh;
      _isSender = false;
      _passwordCtrl.clear();
      _pskCtrl.clear();
      _roomCtrl.text = inv.room;
      _quickFlow = true;
      _quickRoom = inv.room;
      _quickInvite = null;
      _quickIps = const <String>[];
      _quickIpIndex = 0;
      if (inv.isMqtt) {
        _quickDirect = false;
      } else if (inv.isDirect) {
        _quickDirect = true;
      } else {
        _quickDirect = false;
        _serverCtrl.text = inv.serverUrl!;
        if (Platform.isAndroid || Platform.isIOS) _manualServer = true;
      }
    });
    if (inv.isMqtt) {
      await _start(quick: true, mqttUrl: inv.brokerUrl, mqttToken: inv.token ?? '');
    } else if (inv.isDirect) {
      await _start(quick: true, direct: true, directHost: inv.host, directPort: inv.port);
    } else {
      await _start(quick: true);
    }
  }

  /// 换本机另一个网卡地址重新生成 CD2 局域网直连邀请码（直连监听 0.0.0.0，所有本机 IP 都可达）
  void _rotateQuickIp() {
    if (_quickIps.length < 2 || _quickRoom == null || _quickPort <= 0) return;
    setState(() {
      _quickIpIndex = (_quickIpIndex + 1) % _quickIps.length;
      _quickInvite = CdInvite.buildDirect(room: _quickRoom!, host: _quickIps[_quickIpIndex], port: _quickPort);
    });
  }

  void _resetAutoServer() {
    setState(() {
      _manualServer = false;
      _serverCtrl.text = Platform.isAndroid ? '' : 'ws://127.0.0.1:8787';
    });
    _savePrefs();
  }

  // ---------------------------------------------------------------------------
  // 手动模式（高级设置）
  // ---------------------------------------------------------------------------

  Future<void> _start({
    bool quick = false,
    bool direct = false,
    String? directHost,
    int? directPort,
    String? mqttUrl,
    bool usePublic = false,
    String? mqttToken,
    void Function(String brokerUrl)? onBrokerReady,
  }) async {
    final useMqtt = usePublic || (mqttUrl != null && mqttUrl.isNotEmpty);
    var server = '';
    if (!direct && !useMqtt) {
      server = CdUtil.normalizeServerUrl(_serverCtrl.text);
      if (server.isEmpty) {
        _showSnack(Platform.isAndroid
            ? cdT('请先填写信令服务器地址，例如 ws://192.168.1.10:8787（或改用一键「传输文件 / 接收文件」）',
                'Enter a signaling server first, e.g. ws://192.168.1.10:8787 (or use Transfer / Receive Files)')
            : cdT('请先填写信令服务器地址（或改用一键「传输文件 / 接收文件」）',
                'Enter a signaling server first (or use Transfer / Receive Files)'));
        return;
      }
      _serverCtrl.text = server;
      // 桌面端：填的是本机地址且服务器未运行时，自动拉起内置信令服务器
      if (!Platform.isAndroid && !Platform.isIOS) {
        final u = Uri.tryParse(server);
        final h = u?.host ?? '';
        if (u != null && (h == '127.0.0.1' || h == 'localhost')) {
          final port = u.hasPort ? u.port : CdLocalServer.defaultPort;
          if (!await CdLocalServer.isHealthy(port: port)) {
            final ens = await CdLocalServer.ensureLocal(preferredPort: port);
            if (ens.started) {
              _log(cdT('已自动启动本机信令服务器（端口 ${ens.port}）', 'Started local signaling server (port ${ens.port})'));
            }
          }
        }
      }
    }
    final room = CdUtil.normalizeRoom(_roomCtrl.text);
    if (room.length != 6) {
      _showSnack(cdT('房间码必须是 6 位字母数字', 'Room code must be 6 letters or digits'));
      return;
    }
    _roomCtrl.text = room;
    if (_isSender && _selectedFile == null) {
      _showSnack(cdT('请先选择要发送的文件', 'Choose a file to send first'));
      return;
    }
    if (_mode == CdKeyMode.password && _passwordCtrl.text.isEmpty) {
      _showSnack(cdT('请输入共享口令', 'Enter the shared passphrase'));
      return;
    }
    if (_mode == CdKeyMode.preshared && CdUtil.decodeBase32(_pskCtrl.text)?.length != 32) {
      _showSnack(cdT('预共享密钥需为 32 字节（52 位 Base32）', 'Pre-shared key must be 32 bytes (52 Base32 characters)'));
      return;
    }
    if (!quick) {
      _quickFlow = false;
      _quickInvite = null;
      _quickDirect = false;
      _quickInviteFallbackTimer?.cancel();
      _quickInviteFallbackTimer = null;
      await _savePrefs();
    } else if (!direct && !useMqtt) {
      await _savePrefs();
    }
    if (!mounted) return;
    final token = ++_runId;
    setState(() {
      _busy = true;
      _acceptDialogShown = false;
      _savedPath = null;
      _logs.clear();
      _progress = CdProgress(
        state: CdTransferState.connecting,
        link: CdLinkType.none,
        message: cdT('初始化...', 'Starting...'),
      );
    });
    final useBrokers = useMqtt
        ? (mqttUrl != null && mqttUrl.isNotEmpty
            ? <String>[mqttUrl]
            : (direct ? CdMqttSignaling.defaultBrokers : const <String>[]))
        : const <String>[];
    final transfer = CdTransfer(
      mode: _mode,
      serverUrl: server,
      direct: direct,
      directHost: directHost,
      directPort: directPort,
      brokerUrls: useBrokers,
      mqttToken: mqttToken ?? '',
      onBrokerReady: onBrokerReady,
      room: room,
      password: _passwordCtrl.text,
      pskBase32: _pskCtrl.text.trim(),
      isSender: _isSender,
      filePath: _selectedFile,
      saveDir: Platform.isAndroid ? null : _saveDir,
      saveToPublicDownloads: Platform.isAndroid,
      deviceName: _deviceNameCtrl.text.trim().isEmpty ? _defaultDeviceName() : _deviceNameCtrl.text.trim(),
      onProgress: (p) {
        if (!mounted || token != _runId) return;
        setState(() => _progress = p);
        if (p.state == CdTransferState.waitingAccept && !_isSender && !_acceptDialogShown) {
          _acceptDialogShown = true;
          _showAcceptDialog(p, _transfer?.remoteDeviceName);
        }
        if (p.state == CdTransferState.success ||
            p.state == CdTransferState.failed ||
            p.state == CdTransferState.cancelled) {
          if (_busy) setState(() => _busy = false);
        }
      },
      onLog: (s) {
        if (token == _runId) _log(s);
      },
      onFileSaved: (path) {
        if (!mounted || token != _runId) return;
        setState(() => _savedPath = path);
        _log(cdT('文件已保存: $path', 'Saved: $path'));
      },
    );
    _transfer = transfer;
    final modeLabel = useMqtt
        ? (direct
            ? cdT('公网中继+局域网直连（零配置）', 'public relay + LAN direct (zero-config)')
            : cdT('公网中继（零配置）', 'public relay (zero-config)'))
        : direct
            ? cdT('局域网直连（无服务器）', 'LAN direct (no server)')
            : cdT('信令服务器 $server', 'signaling server $server');
    _log(cdT(
      '启动传输：${_modeTitle(_mode)}，角色 ${_isSender ? "发送" : "接收"}，房间 $room，$modeLabel',
      'Start transfer: ${_modeTitle(_mode)}, role ${_isSender ? "sender" : "receiver"}, room $room, $modeLabel',
    ));
    try {
      await transfer.start();
    } catch (e) {
      if (!mounted || token != _runId) return;
      _log(cdT('启动失败: $e', 'Failed to start: $e'));
      setState(() {
        _busy = false;
        _progress = CdProgress(
          state: CdTransferState.failed,
          link: CdLinkType.none,
          message: cdT('启动失败: $e', 'Failed to start: $e'),
        );
      });
    }
  }

  Future<void> _manualStart() async {
    await _start();
    if (!mounted) return;
    if (_busy) setState(() => _panel = _CdPanel.session);
  }

  Future<void> _stop() async {
    final t = _transfer;
    _runId++; // 让这个会话后续回调全部失效
    _quickInviteFallbackTimer?.cancel();
    _quickInviteFallbackTimer = null;
    setState(() {
      _busy = false;
      _transfer = null;
      _quickInvite = null;
      _quickDirect = false;
      _progress = CdProgress(
        state: CdTransferState.cancelled,
        link: _progress.link,
        message: cdT('已取消', 'Cancelled'),
        transferred: _progress.transferred,
        total: _progress.total,
        fileName: _progress.fileName,
      );
    });
    await t?.cancel();
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  String _modeTitle(CdKeyMode m) {
    switch (m) {
      case CdKeyMode.password:
        return cdT('房间码 + 口令', 'Room + Passphrase');
      case CdKeyMode.ecdh:
        return cdT('X25519 扫码配对', 'X25519 QR Pairing');
      case CdKeyMode.preshared:
        return cdT('预共享密钥', 'Pre-shared Key');
    }
  }

  String _stateHeadline(CdStrings s, CdProgress p) {
    switch (p.state) {
      case CdTransferState.idle:
        return s.t('准备就绪', 'Ready');
      case CdTransferState.connecting:
        return s.t('正在建立安全通道…', 'Establishing secure channel…');
      case CdTransferState.handshaking:
        return s.t('正在握手协商密钥…', 'Negotiating keys…');
      case CdTransferState.waitingAccept:
        return s.t('等待对方接受…', 'Waiting for the receiver to accept…');
      case CdTransferState.transferring:
        return s.t('正在传输…', 'Transferring…');
      case CdTransferState.verifying:
        return s.t('正在校验文件…', 'Verifying file…');
      case CdTransferState.success:
        return s.t('传输完成', 'Transfer Complete');
      case CdTransferState.failed:
        return s.t('传输失败', 'Transfer Failed');
      case CdTransferState.cancelled:
        return s.t('已取消', 'Cancelled');
    }
  }

  Future<void> _showAcceptDialog(CdProgress p, String? senderName) async {
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final st = ctx.s;
        Widget kv(String k, String v) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(
                    width: 70,
                    child: Text(k, style: TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: 0.5))),
                  ),
                  Expanded(
                    child: Text(v, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            );
        return AlertDialog(
          backgroundColor: cs.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: cs.primary.withValues(alpha: 0.28))),
          titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
          contentPadding: const EdgeInsets.fromLTRB(24, 4, 24, 6),
          actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
          title: Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.14), shape: BoxShape.circle),
                child: CdIcon(CdGlyph.receive, color: cs.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(st.t('接收文件请求', 'Incoming File'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (senderName != null && senderName.isNotEmpty) kv(st.t('发送方', 'From'), senderName),
              kv(st.t('文件名', 'File'), p.fileName ?? st.t('未知', 'Unknown')),
              kv(st.t('大小', 'Size'), CdUtil.prettySize(p.total)),
              kv(st.t('链接', 'Link'), p.link == CdLinkType.p2pUdp ? st.t('P2P 直连', 'P2P direct') : st.t('端到端加密中继', 'E2E relay')),
              const SizedBox(height: 8),
              Text(
                st.t('接收后会自动校验整文件 SHA-256，再保存到本机。', 'The whole file is verified with SHA-256 before saving.'),
                style: TextStyle(fontSize: 12, height: 1.5, color: cs.onSurface.withValues(alpha: 0.58)),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(st.t('拒绝', 'Decline'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(st.t('接受并保存', 'Accept & Save'))),
          ],
        );
      },
    );
    if (accepted == true) {
      await _transfer?.acceptFile();
    } else {
      await _transfer?.rejectFile();
    }
  }

  Future<void> _showHelp() async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final st = ctx.s;
        Widget h(String t) => Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 5),
              child: Text(t, style: TextStyle(fontWeight: FontWeight.w800, color: cs.primary, fontSize: 13.5, letterSpacing: 0.3)),
            );
        Widget p(String t) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(t, style: TextStyle(fontSize: 13, height: 1.55, color: cs.onSurface.withValues(alpha: 0.82))),
            );
        return AlertDialog(
          backgroundColor: cs.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: cs.primary.withValues(alpha: 0.28))),
          titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 4),
          contentPadding: const EdgeInsets.fromLTRB(24, 4, 24, 6),
          title: Row(
            children: <Widget>[
              CdIcon(CdGlyph.book, color: cs.primary),
              const SizedBox(width: 10),
              Text(st.t('怎么用', 'How to Use'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  h(st.t('一键传输（推荐）', 'One-tap transfer (recommended)')),
                  p(st.t('1. 发送方点「传输文件」选择文件，无需配置任何服务器。', '1. The sender taps Transfer Files and picks a file — no server setup.')),
                  p(st.t('2. 同一 Wi-Fi：接收方点「接收文件」，在「附近设备」里点一下发送方即可。', '2. Same Wi-Fi: the receiver taps Receive Files and taps the sender under Nearby Devices.')),
                  p(st.t('3. 异地 / 公网：把邀请码（CD3 开头）或二维码发给对方，对方在「接收文件」里粘贴。', '3. Remote: send the invite code (starts with CD3) or QR, and paste it under Receive Files.')),
                  p(st.t('4. 收到请求后点「接受并保存」，文件校验 SHA-256 后保存到本机。', '4. Accept the prompt — the file is verified with SHA-256 and saved locally.')),
                  h(st.t('手动模式（设置 → 高级设置）', 'Manual mode (Settings → Advanced)')),
                  p(st.t('1. 两端填同一个信令服务器地址和同一个 6 位房间码。', '1. Both sides use the same signaling server and the same 6-digit room code.')),
                  p(st.t('2. 两端选同一种加密方式：X25519 核对 6 位安全码；房间码 + 口令输入相同口令；预共享密钥把 52 位密钥离线告诉对方。', '2. Pick the same key mode on both sides: X25519 compares a 6-digit safety code; Room + Passphrase uses the same passphrase; Pre-shared Key shares a 52-char key out of band.')),
                  p(st.t('3. 一端选「发送文件」并选文件，另一端选「接收文件」，再点「开始加密传输」。', '3. One side sends a file, the other receives, then tap Start Secure Transfer.')),
                  h(st.t('安全提示', 'Security notes')),
                  p(st.t('密钥只在两端本地派生，服务器只转发密文；传输中断会删除半成品，不会留下 .part 文件。', 'Keys are derived locally on both ends; servers only relay ciphertext. Interrupted transfers delete partial files — no .part left behind.')),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(st.t('知道了', 'Got it'))),
          ],
        );
      },
    );
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _showSnack('${cdT('已复制', 'Copied')} · $label');
  }

  @override
  void dispose() {
    _runId++;
    _transfer?.cancel();
    _entrance.dispose();
    _serverCtrl.dispose();
    _roomCtrl.dispose();
    _passwordCtrl.dispose();
    _pskCtrl.dispose();
    _deviceNameCtrl.dispose();
    _quickInviteFallbackTimer?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // 总布局：静态主题背景 + 内部视图切换（淡入淡出 + 轻微滑动缩放）
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = CdThemeStore.instance.value;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: CdBackdrop(
        theme: theme,
        child: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 420),
            reverseDuration: const Duration(milliseconds: 300),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (Widget child, Animation<double> animation) {
              final slide = Tween<Offset>(begin: const Offset(0, 0.035), end: Offset.zero).animate(animation);
              final scale = Tween<double>(begin: 0.985, end: 1.0).animate(animation);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(position: slide, child: ScaleTransition(scale: scale, child: child)),
              );
            },
            child: KeyedSubtree(
              key: ValueKey<_CdPanel>(_panel),
              child: _buildPanel(context, cs),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanel(BuildContext context, ColorScheme cs) {
    switch (_panel) {
      case _CdPanel.home:
        return _buildWelcome(context, cs);
      case _CdPanel.send:
        return _buildSendPanel(context, cs);
      case _CdPanel.receive:
        return _buildReceivePanel(context, cs);
      case _CdPanel.settings:
        return _buildSettingsPanel(context, cs);
      case _CdPanel.session:
        return _buildSessionPanel(context, cs);
    }
  }

  // ---------------------------------------------------------------------------
  // 欢迎首页：大标题 + 三个按钮
  // ---------------------------------------------------------------------------

  Widget _buildWelcome(BuildContext context, ColorScheme cs) {
    final s = context.s;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final compact = constraints.maxWidth < 520;
            return AnimatedBuilder(
              animation: _entrance,
              builder: (BuildContext context, Widget? _) {
                Widget reveal(double start, Widget child, {double dy = 20}) {
                  final span = 1 - start;
                  final t = span <= 0 ? 1.0 : ((_entrance.value - start) / span).clamp(0.0, 1.0);
                  final e = Curves.easeOutCubic.transform(t);
                  return Opacity(
                    opacity: e,
                    child: Transform.translate(offset: Offset(0, (1 - e) * dy), child: child),
                  );
                }

                final btnW = compact ? double.infinity : 372.0;
                final t = cdThemeOf(context);
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      reveal(0.0, CdEmblemBadge(theme: t, size: compact ? 44 : 58), dy: 26),
                      SizedBox(height: compact ? 14 : 20),
                      reveal(0.06, CdLogoTitle(fontSize: compact ? 40 : 64), dy: 26),
                      SizedBox(height: compact ? 14 : 20),
                      reveal(
                        0.22,
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            s.t('端到端加密  ·  点对点极速文件传输', 'END-TO-END ENCRYPTED  ·  PEER-TO-PEER FILE TRANSFER'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: compact ? 11.5 : 12.5,
                              letterSpacing: compact ? 1.4 : 2.4,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface.withValues(alpha: 0.72),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: compact ? 40 : 58),
                      reveal(
                        0.36,
                        CdActionButton(
                          label: s.t('传输文件', 'Transfer Files'),
                          icon: CdGlyph.send,
                          kind: CdActionKind.primary,
                          width: btnW,
                          height: compact ? 60 : 66,
                          fontSize: 17,
                          trailing: true,
                          onPressed: _openSend,
                        ),
                      ),
                      const SizedBox(height: 14),
                      reveal(
                        0.48,
                        CdActionButton(
                          label: s.t('接收文件', 'Receive Files'),
                          icon: CdGlyph.receive,
                          kind: CdActionKind.outline,
                          width: btnW,
                          height: compact ? 58 : 62,
                          fontSize: 16.5,
                          onPressed: _openReceive,
                        ),
                      ),
                      const SizedBox(height: 14),
                      reveal(
                        0.60,
                        CdActionButton(
                          label: s.t('设置', 'Settings'),
                          icon: CdGlyph.settings,
                          kind: CdActionKind.ghost,
                          width: compact ? btnW : 240,
                          height: 50,
                          fontSize: 14.5,
                          onPressed: _openSettings,
                        ),
                      ),
                      SizedBox(height: compact ? 40 : 56),
                      reveal(
                        0.74,
                        Text(
                          'v$kCdVersion  ·  E2EE  ·  AES-256-GCM',
                          style: cdMonoStyle(
                            fontSize: 10.5,
                            color: cs.onSurface.withValues(alpha: 0.34),
                            letterSpacing: 1.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 面板通用外框（顶部返回 + 图标 + 标题 + 可滚动内容）
  // ---------------------------------------------------------------------------

  Widget _panelScaffold(
    BuildContext context, {
    required String title,
    required CdGlyph icon,
    VoidCallback? onBack,
    required Widget child,
    double maxWidth = 680,
  }) {
    final s = context.s;
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  if (onBack != null)
                    CdRoundButton(icon: CdGlyph.back, tooltip: s.t('返回', 'Back'), onPressed: onBack)
                  else
                    const SizedBox(width: 42, height: 42),
                  const SizedBox(width: 10),
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.14),
                      shape: cdSharpFrame(cdThemeOf(context)) ? BoxShape.rectangle : BoxShape.circle,
                      borderRadius: cdSharpFrame(cdThemeOf(context)) ? BorderRadius.circular(cdThemeOf(context).controlRadius + 3) : null,
                      border: Border.all(color: cs.primary.withValues(alpha: 0.30)),
                    ),
                    child: CdIcon(icon, size: 18, color: cs.primary),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heroBadge(ColorScheme cs, CdGlyph icon) {
    final t = cdThemeOf(context);
    final sharp = cdSharpFrame(t);
    return Container(
      width: 84,
      height: 84,
      decoration: BoxDecoration(
        shape: sharp ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: sharp ? BorderRadius.circular(t.cardRadius + 10) : null,
        gradient: RadialGradient(
          colors: <Color>[cs.primary.withValues(alpha: 0.28), cs.primary.withValues(alpha: 0.04)],
        ),
        border: Border.all(color: cs.primary.withValues(alpha: 0.55), width: 1.2),
        boxShadow: <BoxShadow>[
          if (t.id != 'mono') BoxShadow(color: cs.primary.withValues(alpha: 0.28), blurRadius: 30, spreadRadius: -4),
        ],
      ),
      child: Center(child: CdIcon(icon, size: 38, color: cs.primary)),
    );
  }

  // ---------------------------------------------------------------------------
  // 传输文件面板
  // ---------------------------------------------------------------------------

  Widget _buildSendPanel(BuildContext context, ColorScheme cs) {
    final s = context.s;
    final active = _sendActive;
    return _panelScaffold(
      context,
      title: s.t('传输文件', 'Transfer Files'),
      icon: CdGlyph.send,
      onBack: active && _busy ? null : _backHome,
      child: active ? _buildActiveBody(context, cs, quickMode: true) : _buildSendIdle(context, cs),
    );
  }

  Widget _buildSendIdle(BuildContext context, ColorScheme cs) {
    final s = context.s;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _heroBadge(cs, CdGlyph.send),
              const SizedBox(height: 22),
              Text(
                s.t('选择一个文件，生成安全邀请码', 'Pick a file. Get a secure invite.'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: 0.3),
              ),
              const SizedBox(height: 10),
              Text(
                s.t(
                  '同一 Wi-Fi 下，对方点「接收文件」会自动发现你；异地时把邀请码或二维码发给对方即可。全程端到端加密，文件不经过服务器。',
                  'On the same Wi-Fi the receiver discovers you automatically. Anywhere else, send them the invite code or QR. End-to-end encrypted — your file never touches a server.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, height: 1.6, color: cs.onSurface.withValues(alpha: 0.68)),
              ),
              const SizedBox(height: 26),
              CdActionButton(
                label: s.t('选择文件', 'Choose File'),
                icon: CdGlyph.folder,
                kind: CdActionKind.primary,
                width: double.infinity,
                height: 60,
                fontSize: 17,
                trailing: true,
                onPressed: _busy ? null : _quickSend,
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  CdPill(label: s.t('任意大小', 'Any size'), icon: CdGlyph.infinite),
                  CdPill(label: s.t('SHA-256 校验', 'SHA-256 verified'), icon: CdGlyph.verified),
                  CdPill(label: s.t('局域网直连优先', 'LAN direct first'), icon: CdGlyph.lan),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 接收文件面板
  // ---------------------------------------------------------------------------

  Widget _buildReceivePanel(BuildContext context, ColorScheme cs) {
    final s = context.s;
    final active = _receiveActive;
    return _panelScaffold(
      context,
      title: s.t('接收文件', 'Receive Files'),
      icon: CdGlyph.receive,
      onBack: active && _busy ? null : _backHome,
      child: active
          ? _buildActiveBody(context, cs, quickMode: true)
          : _ReceivePicker(onBeacon: _beginReceiveBeacon, onInvite: _beginReceiveInvite),
    );
  }

  // ---------------------------------------------------------------------------
  // 传输会话面板（手动模式启动后）
  // ---------------------------------------------------------------------------

  Widget _buildSessionPanel(BuildContext context, ColorScheme cs) {
    final s = context.s;
    return _panelScaffold(
      context,
      title: s.t('加密传输', 'Secure Transfer'),
      icon: CdGlyph.shield,
      onBack: _busy ? null : () => _resetAndGo(_CdPanel.settings),
      child: _buildActiveBody(context, cs),
    );
  }

  // ---------------------------------------------------------------------------
  // 会话进行中 / 结束后的统一视图
  // ---------------------------------------------------------------------------

  Widget _buildActiveBody(BuildContext context, ColorScheme cs, {bool quickMode = false}) {
    final s = context.s;
    final p = _progress;
    final busy = _busy;
    final quickSend = quickMode && _quickFlow && _isSender;
    final quickRecv = quickMode && _quickFlow && !_isSender;
    final children = <Widget>[];

    if (quickSend && busy && _quickInvite != null) {
      children.add(_buildInviteBox(context, cs));
      children.add(const SizedBox(height: 14));
    } else if (quickSend && busy) {
      children.add(_buildPreparingCard(context, cs));
      children.add(const SizedBox(height: 14));
    }
    if (quickRecv && busy) {
      children.add(_buildWaitingBanner(context, cs));
      children.add(const SizedBox(height: 14));
    }
    children.add(_buildStatusCard(context, cs));

    if (p.sas != null && p.qrPayload != null) {
      children.add(const SizedBox(height: 14));
      children.add(_buildSasCard(context, cs));
    }
    if (_savedPath != null) {
      children.add(const SizedBox(height: 12));
      children.add(_buildSavedCard(context, cs));
    }

    children.add(const SizedBox(height: 16));
    if (busy) {
      children.add(
        CdActionButton(
          label: s.t('取消传输', 'Cancel Transfer'),
          icon: CdGlyph.stop,
          kind: CdActionKind.danger,
          width: double.infinity,
          height: 52,
          onPressed: _stop,
        ),
      );
    } else {
      final primaryLabel = quickMode
          ? (_isSender ? s.t('再传一个文件', 'Send Another File') : s.t('再收一个文件', 'Receive Another File'))
          : s.t('返回设置', 'Back to Settings');
      final primaryIcon = quickMode
          ? (_isSender ? CdGlyph.send : CdGlyph.receive)
          : CdGlyph.settings;
      final backBtn = CdActionButton(
        label: s.t('返回首页', 'Back to Home'),
        icon: CdGlyph.home,
        kind: CdActionKind.ghost,
        width: double.infinity,
        height: 52,
        fontSize: 14,
        onPressed: () => _resetAndGo(_CdPanel.home),
      );
      final againBtn = CdActionButton(
        label: primaryLabel,
        icon: primaryIcon,
        kind: CdActionKind.primary,
        width: double.infinity,
        height: 52,
        fontSize: 15,
        onPressed: () => _resetAndGo(quickMode ? (_isSender ? _CdPanel.send : _CdPanel.receive) : _CdPanel.settings),
      );
      children.add(
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints c) {
            if (c.maxWidth < 430) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[againBtn, const SizedBox(height: 10), backBtn],
              );
            }
            return Row(
              children: <Widget>[
                Expanded(child: backBtn),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: againBtn),
              ],
            );
          },
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Widget _buildPreparingCard(BuildContext context, ColorScheme cs) {
    final s = context.s;
    return CdGlass(
      highlight: true,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(s.t('正在开启安全通道…', 'Opening a secure channel…'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 4),
                Text(
                  s.t(
                    '正在启动局域网直连并连接公网中继…同一 Wi-Fi 的接收方已经能在「附近设备」里看到你。',
                    'Starting LAN direct link and public relay… a receiver on the same Wi-Fi can already see you under Nearby Devices.',
                  ),
                  style: TextStyle(fontSize: 12, height: 1.5, color: cs.onSurface.withValues(alpha: 0.6)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWaitingBanner(BuildContext context, ColorScheme cs) {
    final s = context.s;
    final downloads = Platform.isAndroid ? s.t('系统「下载/CryptDrop」', 'Downloads/CryptDrop') : s.t('下载目录', 'your Downloads folder');
    final body = _quickDirect
        ? s.t(
            '正在连接发送方…连上后收到请求会弹出确认框，点「接受并保存」，文件会自动校验并保存到$downloads。',
            'Connecting to the sender… accept the prompt when it appears; the file is verified and saved to $downloads.',
          )
        : s.t(
            '正在通过公共中继寻找发送方…收到请求后会弹出确认框，点「接受并保存」，文件会自动校验并保存到$downloads。',
            'Finding the sender through the public relay… accept the prompt when it appears; the file is verified and saved to $downloads.',
          );
    return CdGlass(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(s.t('等待发送方…', 'Waiting for the sender…'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 4),
                Text(body, style: TextStyle(fontSize: 12, height: 1.5, color: cs.onSurface.withValues(alpha: 0.62))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInviteBox(BuildContext context, ColorScheme cs) {
    final s = context.s;
    final invite = _quickInvite!;
    final isPublicInvite = invite.startsWith('CD3');
    final deep = Color.lerp(cs.surface, Colors.black, 0.28)!;
    const qrSize = 122.0;

    final codeBox = Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: BoxDecoration(
        color: deep.withValues(alpha: 0.80),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.primary.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              CdIcon(CdGlyph.qr, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  s.t('把邀请码发给对方', 'Share this invite code'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.4, color: cs.primary),
                ),
              ),
              TextButton.icon(
                onPressed: () => _copy(invite, s.t('邀请码', 'invite code')),
                icon: const CdIcon(CdGlyph.copy, size: 15),
                label: Text(s.t('复制', 'Copy')),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            invite,
            style: cdMonoStyle(fontSize: 14.5, weight: FontWeight.w700, letterSpacing: 0.4, height: 1.5, color: cs.onSurface),
          ),
          const SizedBox(height: 10),
          Text(
            s.t(
              '异地：发给对方（微信 / 短信），让对方在「接收文件」里粘贴；同一 Wi-Fi：对方在「附近设备」点一下即可。',
              'Remote: send it via any chat app, then paste it in Receive Files. Same Wi-Fi: just tap you under Nearby Devices.',
            ),
            style: TextStyle(fontSize: 12, height: 1.5, color: cs.onSurface.withValues(alpha: 0.58)),
          ),
        ],
      ),
    );

    final qr = Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: <BoxShadow>[BoxShadow(color: cs.primary.withValues(alpha: 0.30), blurRadius: 24, spreadRadius: -4)],
      ),
      child: QrImageView(data: invite, size: qrSize, backgroundColor: Colors.white),
    );

    return CdGlass(
      highlight: true,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              if (c.maxWidth >= 500) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: codeBox),
                    const SizedBox(width: 14),
                    qr,
                  ],
                );
              }
              return Column(
                children: <Widget>[
                  Center(child: qr),
                  const SizedBox(height: 14),
                  codeBox,
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          if (_quickIps.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    s.t('对方连不上？换个本机地址：', "Can't connect? Try another local address:"),
                    style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.62)),
                  ),
                  TextButton(
                    onPressed: _rotateQuickIp,
                    child: Text(s.t(
                      '换地址（${_quickIpIndex + 1}/${_quickIps.length} · ${_quickIps[_quickIpIndex]}）',
                      'Switch (${_quickIpIndex + 1}/${_quickIps.length} · ${_quickIps[_quickIpIndex]})',
                    )),
                  ),
                ],
              ),
            ),
          if (!isPublicInvite)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  CdIcon(CdGlyph.warning, size: 15, color: cs.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      s.t(
                        '公网中继暂不可用：当前邀请码为局域网直连（CD2），仅同一 Wi-Fi / 局域网可用。',
                        'Public relay unavailable — this invite is LAN-only (CD2) and works on the same Wi-Fi only.',
                      ),
                      style: TextStyle(fontSize: 11.5, height: 1.45, color: cs.error),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            s.t(
              '邀请码只含房间码与中继地址，不含密钥；握手后双方会显示 6 位安全码，可核对防中间人。',
              'The invite contains only a room code and relay address — never keys. After the handshake both sides show a 6-digit safety code to compare.',
            ),
            style: TextStyle(fontSize: 11.5, height: 1.5, color: cs.onSurface.withValues(alpha: 0.46)),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(BuildContext context, ColorScheme cs) {
    final s = context.s;
    final p = _progress;
    final linkLabel = switch (p.link) {
      CdLinkType.p2pUdp => s.t('P2P 直连', 'P2P Direct'),
      CdLinkType.relay => s.t('端到端加密中继', 'E2E Relay'),
      CdLinkType.punching => s.t('正在打洞', 'Traversing NAT'),
      CdLinkType.none => s.t('未连接', 'Not Connected'),
    };
    final stateColor = switch (p.state) {
      CdTransferState.success => const Color(0xFF3DDC97),
      CdTransferState.failed => cs.error,
      CdTransferState.cancelled => const Color(0xFFFFB000),
      _ => cs.primary,
    };
    final icon = switch (p.state) {
      CdTransferState.success => CdGlyph.verified,
      CdTransferState.failed => CdGlyph.error,
      CdTransferState.cancelled => CdGlyph.cancel,
      CdTransferState.transferring => CdGlyph.swap,
      CdTransferState.verifying => CdGlyph.verifyDoc,
      _ => CdGlyph.shield,
    };
    final headline = _stateHeadline(s, p);
    final showRate = p.speedBps > 0 && (p.state == CdTransferState.transferring || p.state == CdTransferState.verifying);
    final eta = (p.etaSeconds != null && p.etaSeconds! > 0 && p.state == CdTransferState.transferring)
        ? ' · ${s.t('剩余', 'left')} ${CdUtil.prettyDuration(p.etaSeconds!)}'
        : '';
    return CdGlass(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: stateColor.withValues(alpha: 0.14),
                  border: Border.all(color: stateColor.withValues(alpha: 0.42)),
                ),
                child: CdIcon(icon, size: 20, color: stateColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(headline, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, letterSpacing: 0.2)),
                    const SizedBox(height: 3),
                    Text(
                      p.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, height: 1.4, color: cs.onSurface.withValues(alpha: 0.56)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CdPill(label: linkLabel, color: stateColor),
            ],
          ),
          if (p.total > 0) ...<Widget>[
            const SizedBox(height: 16),
            CdProgressBar(value: p.ratio, color: stateColor),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Text(
                  '${CdUtil.prettySize(p.transferred.clamp(0, p.total))} / ${CdUtil.prettySize(p.total)}',
                  style: cdMonoStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.82), weight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  '${(p.ratio * 100).toStringAsFixed(1)}%${showRate ? '  ·  ${CdUtil.prettySpeed(p.speedBps)}$eta' : ''}',
                  style: cdMonoStyle(fontSize: 12, color: cs.primary, weight: FontWeight.w700),
                ),
              ],
            ),
            if (p.fileName != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: <Widget>[
                    CdIcon(CdGlyph.file, size: 14, color: cs.onSurface.withValues(alpha: 0.55)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        p.fileName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.62)),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildSasCard(BuildContext context, ColorScheme cs) {
    final s = context.s;
    final p = _progress;
    final fp = _transfer?.fingerprint;
    return CdGlass(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
            child: QrImageView(data: p.qrPayload!, size: 92, backgroundColor: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  s.t('X25519 配对安全码（双方核对一致）', 'X25519 pairing code (must match on both sides)'),
                  style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.6)),
                ),
                const SizedBox(height: 4),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: SelectableText(
                        p.sas!,
                        style: cdMonoStyle(
                          fontSize: 30,
                          weight: FontWeight.w800,
                          letterSpacing: 5,
                          color: cs.primary,
                          shadows: <Shadow>[Shadow(color: cs.primary.withValues(alpha: 0.45), blurRadius: 14)],
                        ),
                      ),
                    ),
                    CdRoundButton(
                      icon: CdGlyph.copy,
                      tooltip: s.t('复制安全码', 'Copy safety code'),
                      size: 36,
                      onPressed: () => _copy(p.sas!, s.t('安全码', 'safety code')),
                    ),
                  ],
                ),
                if (fp != null && fp.length >= 16) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    '${s.t('密钥指纹', 'Key fingerprint')}: ${fp.substring(0, 16)}',
                    style: cdMonoStyle(fontSize: 10.5, color: cs.onSurface.withValues(alpha: 0.45), letterSpacing: 0.6),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedCard(BuildContext context, ColorScheme cs) {
    final s = context.s;
    return CdGlass(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: <Widget>[
          CdIcon(CdGlyph.checkCircle, color: cs.primary, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: SelectableText(
              '${s.t('已保存到', 'Saved to')}  $_savedPath',
              style: cdMonoStyle(fontSize: 11.5, color: cs.onSurface.withValues(alpha: 0.78)),
            ),
          ),
          CdRoundButton(
            icon: CdGlyph.copy,
            tooltip: s.t('复制保存路径', 'Copy path'),
            size: 34,
            onPressed: () => _copy(_savedPath!, s.t('保存路径', 'save path')),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 设置面板
  // ---------------------------------------------------------------------------

  Widget _buildSettingsPanel(BuildContext context, ColorScheme cs) {
    final s = context.s;
    final look = CdThemeStore.instance.value;
    final lang = CdLangStore.instance.value;
    return _panelScaffold(
      context,
      title: s.t('设置', 'Settings'),
      icon: CdGlyph.settings,
      onBack: _backHome,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          CdGlass(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                CdSectionTitle(s.t('界面风格（背景与图标画法）', 'UI Style (backdrop & icon strokes)'), icon: CdGlyph.palette),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final perRow = c.maxWidth >= 560 ? 4 : (c.maxWidth >= 300 ? 2 : 1);
                    final itemWidth = ((c.maxWidth - 10 * (perRow - 1)) / perRow).clamp(116.0, 186.0);
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: CdUiStyle.all
                          .map((st) => _LookCard(
                                theme: CdLook(st, look.palette),
                                width: itemWidth,
                                titleZh: st.nameZh,
                                titleEn: st.nameEn,
                                selected: st.id == look.style.id,
                                onTap: () => CdThemeStore.instance.selectStyle(st),
                              ))
                          .toList(),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          CdGlass(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                CdSectionTitle(s.t('配色（可任意搭配）', 'Color (mix & match)'), icon: CdGlyph.palette),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final perRow = c.maxWidth >= 560 ? 4 : (c.maxWidth >= 300 ? 2 : 1);
                    final itemWidth = ((c.maxWidth - 10 * (perRow - 1)) / perRow).clamp(96.0, 168.0);
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: CdPalette.all
                          .map((pal) => _LookCard(
                                theme: CdLook(look.style, pal),
                                width: itemWidth,
                                showDots: true,
                                selected: pal.id == look.palette.id,
                                onTap: () => CdThemeStore.instance.select(pal),
                              ))
                          .toList(),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          CdGlass(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                CdSectionTitle(s.t('语言', 'Language'), icon: CdGlyph.translate),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _ChoiceTile(
                        label: '简体中文',
                        sub: 'ZH',
                        selected: lang == CdLang.zh,
                        onTap: () => CdLangStore.instance.select(CdLang.zh),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ChoiceTile(
                        label: 'English',
                        sub: 'EN',
                        selected: lang == CdLang.en,
                        onTap: () => CdLangStore.instance.select(CdLang.en),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          CdGlass(
            padding: EdgeInsets.zero,
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                onExpansionChanged: (bool v) => setState(() => _advancedOpen = v),
                trailing: AnimatedRotation(
                  turns: _advancedOpen ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  child: CdIcon(CdGlyph.chevron, size: 20, color: cs.primary.withValues(alpha: 0.85)),
                ),
                leading: CdIcon(CdGlyph.settings, color: cs.primary, size: 20),
                title: Text(
                  s.t('高级设置（手动模式）', 'Advanced (Manual Mode)'),
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    s.t('自定义加密模式 / 手动填服务器与房间码 / 保存目录 / 设备名', 'Custom key mode, signaling server, room code, save folder, device name'),
                    style: TextStyle(fontSize: 11.5, color: cs.onSurface.withValues(alpha: 0.5)),
                  ),
                ),
                shape: const Border(),
                collapsedShape: const Border(),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildConfigBody(cs),
                  const Divider(height: 26),
                  _buildActionBody(cs),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          _buildLogsCard(cs),
          const SizedBox(height: 14),
          CdGlass(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(
              children: <Widget>[
                CdIcon(CdGlyph.help, color: cs.primary, size: 19),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'CryptDrop v$kCdVersion',
                    style: cdMonoStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7), weight: FontWeight.w600, letterSpacing: 0.8),
                  ),
                ),
                CdActionButton(
                  label: s.t('怎么用', 'How to Use'),
                  icon: CdGlyph.book,
                  kind: CdActionKind.ghost,
                  height: 42,
                  fontSize: 13,
                  onPressed: _showHelp,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _subTitleStyle(ColorScheme cs) => TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: cs.onSurface);

  TextStyle _hintStyle(ColorScheme cs) => TextStyle(fontSize: 12, height: 1.5, color: cs.onSurface.withValues(alpha: 0.56));

  Widget _buildConfigBody(ColorScheme cs) {
    final s = context.s;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(s.t('1. 加密模式', '1. Key Mode'), style: _subTitleStyle(cs)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: CdKeyMode.values.map((m) {
            final selected = _mode == m;
            return ChoiceChip(
              label: Text(_modeTitle(m)),
              selected: selected,
              showCheckmark: false,
              onSelected: _busy ? null : (bool v) => setState(() => _mode = m),
              backgroundColor: cs.surface.withValues(alpha: 0.6),
              selectedColor: cs.primary.withValues(alpha: 0.20),
              side: BorderSide(color: cs.primary.withValues(alpha: selected ? 0.9 : 0.22)),
              labelStyle: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? cs.primary : cs.onSurface.withValues(alpha: 0.78),
              ),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              visualDensity: VisualDensity.compact,
            );
          }).toList(),
        ),
        if (_mode == CdKeyMode.password) ...<Widget>[
          const SizedBox(height: 14),
          TextField(
            controller: _passwordCtrl,
            enabled: !_busy,
            obscureText: _obscurePassword,
            decoration: InputDecoration(
              labelText: s.t('共享口令（双方一致，建议 12 位以上）', 'Shared passphrase (same on both sides, 12+ chars recommended)'),
              prefixIcon: const CdIcon(CdGlyph.key),
              suffixIcon: IconButton(
                tooltip: _obscurePassword ? s.t('显示口令', 'Show passphrase') : s.t('隐藏口令', 'Hide passphrase'),
                onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                icon: CdIcon(_obscurePassword ? CdGlyph.eye : CdGlyph.eyeOff),
              ),
            ),
          ),
        ],
        if (_mode == CdKeyMode.preshared) ...<Widget>[
          const SizedBox(height: 14),
          TextField(
            controller: _pskCtrl,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: s.t('预共享密钥（52 位 Base32）', 'Pre-shared key (52 Base32 chars)'),
              prefixIcon: const CdIcon(CdGlyph.keyPsk),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    tooltip: s.t('复制密钥', 'Copy key'),
                    onPressed: _pskCtrl.text.isEmpty ? null : () => _copy(_pskCtrl.text.trim(), s.t('预共享密钥', 'pre-shared key')),
                    icon: const CdIcon(CdGlyph.copy, size: 18),
                  ),
                  IconButton(
                    tooltip: s.t('生成新密钥', 'Generate new key'),
                    onPressed: _busy ? null : () => setState(() => _pskCtrl.text = CdUtil.randomBase32(32)),
                    icon: const CdIcon(CdGlyph.rotate, size: 20),
                  ),
                ],
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        if (_mode == CdKeyMode.ecdh)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              s.t(
                '双方核对 6 位安全码（或扫对方屏幕上的二维码）确认无中间人；无需预置口令。',
                'Compare the 6-digit safety code (or scan the QR on the other screen) to rule out a man-in-the-middle. No pre-shared secret needed.',
              ),
              style: _hintStyle(cs),
            ),
          ),
        const Divider(height: 28),
        Text(s.t('2. 信令与房间', '2. Signaling & Room'), style: _subTitleStyle(cs)),
        const SizedBox(height: 10),
        TextField(
          controller: _serverCtrl,
          enabled: !_busy,
          keyboardType: TextInputType.url,
          autocorrect: false,
          onChanged: (_) => _manualServer = true,
          decoration: InputDecoration(
            labelText: s.t('信令服务器（ws:// 或 wss://）', 'Signaling server (ws:// or wss://)'),
            hintText: Platform.isAndroid ? 'ws://192.168.1.10:8787' : 'ws://127.0.0.1:8787',
            helperText: _manualServer
                ? s.t('已启用手动服务器（快速模式也会用它）；点右侧按钮可改回自动探测本机', 'Manual server enabled (also used by quick mode); tap the button to reset to auto')
                : s.t('自动模式：电脑端点「传输文件」会自动启动本机信令服务器', 'Auto: Transfer Files starts the local signaling server automatically on desktop'),
            helperMaxLines: 2,
            prefixIcon: const CdIcon(CdGlyph.server),
            suffixIcon: _manualServer
                ? IconButton(
                    tooltip: s.t('改回自动（自动启动本机服务器）', 'Reset to auto (start local server)'),
                    onPressed: _busy ? null : _resetAutoServer,
                    icon: const CdIcon(CdGlyph.rotate),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _roomCtrl,
                enabled: !_busy,
                maxLength: 6,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: s.t('6 位房间码', '6-digit room code'),
                  counterText: '',
                  prefixIcon: const CdIcon(CdGlyph.door),
                ),
                inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]'))],
              ),
            ),
            const SizedBox(width: 8),
            CdRoundButton(
              icon: CdGlyph.shuffle,
              tooltip: s.t('随机房间码', 'Random room code'),
              onPressed: _busy ? null : () => setState(() => _roomCtrl.text = CdUtil.generateRoom()),
            ),
            const SizedBox(width: 6),
            CdRoundButton(
              icon: CdGlyph.copy,
              tooltip: s.t('复制房间码', 'Copy room code'),
              onPressed: () => _copy(CdUtil.normalizeRoom(_roomCtrl.text), s.t('房间码', 'room code')),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _deviceNameCtrl,
          enabled: !_busy,
          decoration: InputDecoration(
            labelText: s.t('设备名称（对端可见）', 'Device name (shown to peer)'),
            prefixIcon: const CdIcon(CdGlyph.devices),
          ),
        ),
      ],
    );
  }

  Widget _buildActionBody(ColorScheme cs) {
    final s = context.s;
    final selectedName = _selectedFile?.split(Platform.pathSeparator).last;
    final selectedLabel = _selectedFile == null
        ? s.t('选择要发送的文件', 'Choose a file to send')
        : '${s.t('已选', 'Selected')}: $selectedName${_selectedFileSize == null ? '' : '  (${CdUtil.prettySize(_selectedFileSize!)})'}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(s.t('3. 选择角色与文件', '3. Role & File'), style: _subTitleStyle(cs)),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _ChoiceTile(
                label: s.t('发送文件', 'Send Files'),
                icon: CdGlyph.send,
                selected: _isSender,
                onTap: _busy ? null : () => setState(() => _isSender = true),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ChoiceTile(
                label: s.t('接收文件', 'Receive Files'),
                icon: CdGlyph.receive,
                selected: !_isSender,
                onTap: _busy ? null : () => setState(() => _isSender = false),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_isSender)
          CdActionButton(
            label: selectedLabel,
            icon: CdGlyph.folder,
            kind: CdActionKind.ghost,
            width: double.infinity,
            height: 50,
            fontSize: 13.5,
            onPressed: _busy ? null : _pickFile,
          )
        else if (Platform.isAndroid)
          CdActionButton(
            label: s.t('保存位置：系统「下载/CryptDrop」', 'Save to: Downloads/CryptDrop'),
            icon: CdGlyph.save,
            kind: CdActionKind.ghost,
            width: double.infinity,
            height: 50,
            fontSize: 13.5,
            onPressed: null,
          )
        else
          CdActionButton(
            label: _saveDir == null ? s.t('保存位置：默认下载目录', 'Save to: default Downloads folder') : '${s.t('保存位置', 'Save to')}: $_saveDir',
            icon: CdGlyph.save,
            kind: CdActionKind.ghost,
            width: double.infinity,
            height: 50,
            fontSize: 13.5,
            onPressed: _busy ? null : _pickSaveDir,
          ),
        const SizedBox(height: 14),
        CdActionButton(
          label: _busy ? s.t('传输进行中…', 'Transfer in progress…') : s.t('开始加密传输', 'Start Secure Transfer'),
          icon: CdGlyph.play,
          kind: CdActionKind.primary,
          width: double.infinity,
          height: 52,
          fontSize: 15,
          onPressed: _busy ? null : _manualStart,
        ),
      ],
    );
  }

  Widget _buildLogsCard(ColorScheme cs) {
    final s = context.s;
    final deep = Color.lerp(cs.surface, Colors.black, 0.30)!;
    return CdGlass(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          CdSectionTitle(
            s.t('运行日志', 'Activity Log'),
            icon: CdGlyph.terminal,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextButton(
                  onPressed: _logs.isEmpty ? null : () => _copy(_logs.reversed.join('\n'), s.t('日志', 'log')),
                  child: Text(s.t('复制', 'Copy')),
                ),
                TextButton(
                  onPressed: _logs.isEmpty ? null : () => setState(() => _logs.clear()),
                  child: Text(s.t('清空', 'Clear')),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(
            height: 176,
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: deep.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.primary.withValues(alpha: 0.16)),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                _logs.isEmpty ? s.t('暂无日志', 'No activity yet') : _logs.join('\n'),
                style: cdMonoStyle(
                  fontSize: 11,
                  height: 1.55,
                  color: _logs.isEmpty ? cs.onSurface.withValues(alpha: 0.35) : cs.onSurface.withValues(alpha: 0.78),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 接收文件：附近设备 + 邀请码输入
// -----------------------------------------------------------------------------

class _ReceivePicker extends StatefulWidget {
  const _ReceivePicker({required this.onBeacon, required this.onInvite});

  final ValueChanged<CdLanBeacon> onBeacon;
  final ValueChanged<CdInvite> onInvite;

  @override
  State<_ReceivePicker> createState() => _ReceivePickerState();
}

class _ReceivePickerState extends State<_ReceivePicker> {
  final CdLanBrowser _browser = CdLanBrowser();
  final TextEditingController _inviteCtrl = TextEditingController();
  String? _err;
  String? _browseError;
  bool _starting = true;

  @override
  void initState() {
    super.initState();
    _browser.onChange = () {
      if (mounted) setState(() {});
    };
    _startBrowser();
  }

  Future<void> _startBrowser() async {
    final ok = await _browser.start();
    if (!mounted) return;
    setState(() {
      _starting = false;
      _browseError = ok ? null : _browser.error;
    });
  }

  @override
  void dispose() {
    _browser.onChange = null;
    _browser.stop();
    _inviteCtrl.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text?.trim() ?? '';
    if (t.isNotEmpty && mounted) {
      setState(() {
        _inviteCtrl.text = t;
        _err = null;
      });
    }
  }

  void _submit() {
    final inv = CdInvite.tryParse(_inviteCtrl.text);
    if (inv == null) {
      setState(() => _err = cdT(
            '邀请码格式不对，应形如：\nCD3 8F3K2Q 7c1f9a20b3d4e5f6 wss://broker.emqx.io:8084/mqtt',
            'Invalid invite code. Expected something like:\nCD3 8F3K2Q 7c1f9a20b3d4e5f6 wss://broker.emqx.io:8084/mqtt',
          ));
      return;
    }
    widget.onInvite(inv);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final cs = Theme.of(context).colorScheme;
    final beacons = _browser.beacons;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            CdIcon(CdGlyph.scan, size: 17, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.t('同一 Wi-Fi 的附近设备', 'Nearby devices on this Wi-Fi'),
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, letterSpacing: 0.5),
              ),
            ),
            if (_starting)
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
            else if (_browser.listening)
              CdPill(label: s.t('搜索中', 'Scanning'), icon: CdGlyph.scan),
          ],
        ),
        const SizedBox(height: 10),
        if (beacons.isNotEmpty)
          ...beacons.map((CdLanBeacon b) => _buildBeaconTile(context, b))
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surface.withValues(alpha: 0.62),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.primary.withValues(alpha: 0.16)),
            ),
            child: Row(
              children: <Widget>[
                CdIcon(CdGlyph.broadcast, color: cs.primary.withValues(alpha: 0.7), size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _starting
                        ? s.t('正在搜索附近正在发送文件的设备…', 'Looking for nearby senders…')
                        : s.t(
                            '还没发现附近设备。请让对方点「传输文件」并保持界面打开（两台设备需在同一个 Wi-Fi）；或者用下方邀请码经公网连接。',
                            'No nearby devices yet. Ask the sender to tap Transfer Files and keep it open (same Wi-Fi), or use an invite code below.',
                          ),
                    style: TextStyle(fontSize: 12.5, height: 1.55, color: cs.onSurface.withValues(alpha: 0.66)),
                  ),
                ),
              ],
            ),
          ),
        if (_browseError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_browseError!, style: TextStyle(fontSize: 11.5, color: cs.error)),
          ),
        const SizedBox(height: 20),
        Row(
          children: <Widget>[
            Expanded(child: _divider(cs)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                s.t('或粘贴邀请码', 'OR PASTE AN INVITE'),
                style: cdMonoStyle(fontSize: 10, letterSpacing: 1.6, color: cs.onSurface.withValues(alpha: 0.42), weight: FontWeight.w600),
              ),
            ),
            Expanded(child: _divider(cs, reverse: true)),
          ],
        ),
        const SizedBox(height: 16),
        CdSectionTitle(s.t('异地 / 公网：粘贴对方邀请码', 'Remote / Internet: paste an invite code'), icon: CdGlyph.link),
        const SizedBox(height: 10),
        TextField(
          controller: _inviteCtrl,
          minLines: 1,
          maxLines: 3,
          keyboardType: TextInputType.url,
          autocorrect: false,
          style: cdMonoStyle(fontSize: 13, color: cs.onSurface, weight: FontWeight.w500),
          decoration: InputDecoration(
            hintText: 'CD3 8F3K2Q 7c1f9a20b3d4e5f6 wss://broker.emqx.io:8084/mqtt',
            errorText: _err,
            errorMaxLines: 3,
            prefixIcon: const CdIcon(CdGlyph.qr, size: 20),
          ),
          onChanged: (_) {
            if (_err != null) setState(() => _err = null);
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: CdActionButton(
                label: s.t('粘贴', 'Paste'),
                icon: CdGlyph.paste,
                kind: CdActionKind.ghost,
                height: 50,
                fontSize: 14,
                onPressed: _paste,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: CdActionButton(
                label: s.t('用邀请码连接', 'Connect with Invite'),
                icon: CdGlyph.link,
                kind: CdActionKind.primary,
                height: 50,
                fontSize: 14.5,
                onPressed: _submit,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          s.t(
            '邀请码只含房间码和连接地址，不含密钥；连上后双方会显示 6 位安全码，可核对防中间人。',
            'The invite holds only a room code and address — never keys. After connecting, both sides show a 6-digit safety code to compare.',
          ),
          style: TextStyle(fontSize: 11.5, height: 1.5, color: cs.onSurface.withValues(alpha: 0.46)),
        ),
      ],
    );
  }

  Widget _divider(ColorScheme cs, {bool reverse = false}) {
    final colors = <Color>[cs.primary.withValues(alpha: 0.0), cs.primary.withValues(alpha: 0.24)];
    return Container(
      height: 1,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: reverse ? colors.reversed.toList() : colors),
      ),
    );
  }

  Widget _buildBeaconTile(BuildContext context, CdLanBeacon b) {
    final s = context.s;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => widget.onBeacon(b),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: cs.surface.withValues(alpha: 0.82),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.primary.withValues(alpha: 0.22)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary.withValues(alpha: 0.14)),
                  child: CdIcon(CdGlyph.send, size: 17, color: cs.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      const SizedBox(height: 2),
                      Text(
                        '${b.size > 0 ? CdUtil.prettySize(b.size) : s.t('文件', 'File')}  ·  ${b.host}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: cs.onSurface.withValues(alpha: 0.55)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                CdPill(label: s.t('接收', 'Receive'), icon: CdGlyph.forward, filled: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 设置页小组件：主题色板 / 单选磁贴
// -----------------------------------------------------------------------------

/// 设置页外观卡片：风格卡（外形语言预览）与配色卡（颜色圆点预览）共用。
class _LookCard extends StatefulWidget {
  const _LookCard({
    required this.theme,
    required this.width,
    required this.selected,
    required this.onTap,
    this.titleZh,
    this.titleEn,
    this.showDots = false,
  });

  final CdLook theme;
  final double width;
  final bool selected;
  final VoidCallback onTap;

  /// 覆盖卡片标题（风格卡显示风格名，默认显示配色名）。
  final String? titleZh;
  final String? titleEn;

  /// 配色卡：底部加主色/强调色圆点。
  final bool showDots;

  @override
  State<_LookCard> createState() => _LookCardState();
}

class _LookCardState extends State<_LookCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final sel = widget.selected;
    final hov = _hover;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          width: widget.width,
          padding: const EdgeInsets.fromLTRB(11, 10, 11, 11),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                Color.lerp(t.bg, t.primary, sel ? 0.20 : (hov ? 0.12 : 0.07))!,
                t.bg,
              ],
            ),
            borderRadius: BorderRadius.circular(t.cardRadius + 4),
            border: Border.all(
              color: t.primary.withValues(alpha: sel ? 0.95 : (hov ? 0.55 : 0.22)),
              width: sel ? 1.6 : 1,
            ),
            boxShadow: sel && t.id != 'mono'
                ? <BoxShadow>[BoxShadow(color: t.primary.withValues(alpha: 0.34), blurRadius: 20, spreadRadius: -4)]
                : const <BoxShadow>[],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  // 主题徽记：每个风格专属图形，按该风格的图标笔触绘制
                  SizedBox(
                    width: 34,
                    height: 34,
                    child: Center(child: CdEmblem(theme: t, size: 30)),
                  ),
                  const Spacer(),
                  CdIcon(
                    sel ? CdGlyph.checkCircle : CdGlyph.circle,
                    size: sel ? 17 : 15,
                    theme: t,
                    color: t.primary.withValues(alpha: sel ? 1 : 0.40),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // 该风格下常用图标的真实画法预览（不同风格长得不一样）
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: t.bg.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(t.controlRadius),
                  border: Border.all(color: t.primary.withValues(alpha: 0.14)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    CdIcon(CdGlyph.send, size: 16, theme: t, color: t.primary),
                    CdIcon(CdGlyph.receive, size: 16, theme: t, color: t.primary),
                    CdIcon(CdGlyph.settings, size: 16, theme: t, color: t.primary),
                    CdIcon(CdGlyph.shield, size: 16, theme: t, color: t.primary),
                  ],
                ),
              ),
              if (widget.showDots) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    _dot(t.primary, t),
                    const SizedBox(width: 5),
                    _dot(t.accent, t),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Container(
                        height: 7,
                        decoration: BoxDecoration(
                          color: t.bg,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: t.dim.withValues(alpha: 0.8)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 9),
              Text(
                widget.titleZh ?? t.nameZh,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color.lerp(Colors.white, t.primary, 0.1)),
              ),
              const SizedBox(height: 2),
              Text(
                widget.titleEn ?? t.nameEn,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: cdMonoStyle(fontSize: 9.5, letterSpacing: 1.1, color: t.primary.withValues(alpha: 0.8), weight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(Color c, CdLook t) {
    return Container(
      width: 13,
      height: 13,
      decoration: BoxDecoration(
        color: c,
        shape: BoxShape.circle,
        border: Border.all(color: t.bg.withValues(alpha: 0.85), width: 1.4),
        boxShadow: <BoxShadow>[BoxShadow(color: c.withValues(alpha: 0.45), blurRadius: 5)],
      ),
    );
  }
}

class _ChoiceTile extends StatefulWidget {
  const _ChoiceTile({
    required this.label,
    required this.selected,
    required this.onTap,
    this.sub,
    this.icon,
  });

  final String label;
  final String? sub;
  final CdGlyph? icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_ChoiceTile> createState() => _ChoiceTileState();
}

class _ChoiceTileState extends State<_ChoiceTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sel = widget.selected;
    final hov = _hover && widget.onTap != null;
    return MouseRegion(
      cursor: widget.onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: sel
                ? cs.primary.withValues(alpha: 0.18)
                : Color.lerp(cs.surface, cs.primary, hov ? 0.10 : 0.04)!.withValues(alpha: 0.86),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: cs.primary.withValues(alpha: sel ? 0.88 : (hov ? 0.5 : 0.20)),
              width: sel ? 1.4 : 1,
            ),
            boxShadow: sel
                ? <BoxShadow>[BoxShadow(color: cs.primary.withValues(alpha: 0.18), blurRadius: 18, spreadRadius: -6)]
                : const <BoxShadow>[],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (sel)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: CdIcon(CdGlyph.checkCircle, size: 16, color: cs.primary),
                )
              else if (widget.icon != null)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: CdIcon(widget.icon!, size: 16, color: cs.primary.withValues(alpha: 0.75)),
                ),
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: sel ? cs.onSurface : cs.onSurface.withValues(alpha: 0.82),
                  ),
                ),
              ),
              if (widget.sub != null) ...<Widget>[
                const SizedBox(width: 6),
                Text(
                  widget.sub!,
                  style: TextStyle(fontSize: 10.5, color: cs.onSurface.withValues(alpha: 0.42)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
