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
import 'ui/terminal_intro.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CryptDropApp());
}

class CryptDropApp extends StatelessWidget {
  const CryptDropApp({super.key, this.showIntro});

  /// null = 桌面端自动播放终端开机动画；false 跳过（测试/移动端）；true 强制播放
  final bool? showIntro;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CryptDrop 加密传输',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F766E), brightness: Brightness.light),
        useMaterial3: true,
        fontFamily: 'Segoe UI',
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF14B8A6), brightness: Brightness.dark),
        useMaterial3: true,
        fontFamily: 'Segoe UI',
      ),
      themeMode: ThemeMode.system,
      home: CdIntroGate(enabled: showIntro, child: const HomePage()),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // 桌面端可默认连本机；Android 上 127.0.0.1 是手机自己，必须由用户填服务器地址
  final _serverCtrl = TextEditingController(text: Platform.isAndroid ? '' : 'ws://127.0.0.1:8787');
  final _roomCtrl = TextEditingController(text: CdUtil.generateRoom());
  final _passwordCtrl = TextEditingController();
  final _pskCtrl = TextEditingController();
  final _deviceNameCtrl = TextEditingController(text: _defaultDeviceName());

  SharedPreferences? _prefs;
  CdTransfer? _transfer;
  CdProgress _progress = const CdProgress(
    state: CdTransferState.idle,
    link: CdLinkType.none,
    message: '点「发送文件」或「接收文件」即可，无需任何配置',
  );
  final List<String> _logs = [];
  bool _busy = false;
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
  List<String> _quickIps = const [];
  int _quickIpIndex = 0;
  int _quickPort = 0;

  /// 本次快速传输是局域网直连（真），还是经服务器/公共中继（假）
  bool _quickDirect = false;

  /// 公共中继迟迟连不上时，用于回退展示 CD2 局域网直连邀请码
  Timer? _quickInviteFallbackTimer;

  /// 每次开始传输递增；旧会话迟到的回调（进度/日志/弹窗）据此丢弃，避免串台
  int _runId = 0;

  static String _defaultDeviceName() {
    try {
      return '${Platform.localHostname} (${Platform.operatingSystem})';
    } catch (_) {
      return 'CryptDrop 设备';
    }
  }

  @override
  void initState() {
    super.initState();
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
      _quickIps = const [];
      _quickIpIndex = 0;
      _quickPort = 0;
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
      _quickIps = const [];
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

  /// 接收文件：列出同一 Wi-Fi 正在发送的设备（点一下就连）；也能粘贴邀请码（公网 CD3 / 局域网 CD2 / 服务器 CD1）
  Future<void> _quickReceive() async {
    if (_busy) return;
    final choice = await showDialog<_ReceiveChoice>(
      context: context,
      builder: (_) => const _ReceivePickerDialog(),
    );
    if (choice == null || !mounted) return;
    final beacon = choice.beacon;
    final inv = choice.invite;
    if (beacon != null) {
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
        _quickIps = const [];
        _quickIpIndex = 0;
      });
      await _start(quick: true, direct: true, directHost: beacon.host, directPort: beacon.port);
      return;
    }
    if (inv == null) return;
    setState(() {
      _mode = CdKeyMode.ecdh;
      _isSender = false;
      _passwordCtrl.clear();
      _pskCtrl.clear();
      _roomCtrl.text = inv.room;
      _quickFlow = true;
      _quickRoom = inv.room;
      _quickInvite = null;
      _quickIps = const [];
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
            ? '请先填写信令服务器地址，例如 ws://192.168.1.10:8787（或改用一键「发送/接收文件」）'
            : '请先填写信令服务器地址（或改用一键「发送/接收文件」）');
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
            if (ens.started) _log('已自动启动本机信令服务器（端口 ${ens.port}）');
          }
        }
      }
    }
    final room = CdUtil.normalizeRoom(_roomCtrl.text);
    if (room.length != 6) {
      _showSnack('房间码必须是 6 位字母数字');
      return;
    }
    _roomCtrl.text = room;
    if (_isSender && _selectedFile == null) {
      _showSnack('请先选择要发送的文件');
      return;
    }
    if (_mode == CdKeyMode.password && _passwordCtrl.text.isEmpty) {
      _showSnack('请输入共享口令');
      return;
    }
    if (_mode == CdKeyMode.preshared && CdUtil.decodeBase32(_pskCtrl.text)?.length != 32) {
      _showSnack('预共享密钥需为 32 字节（52 位 Base32）');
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
      _progress = const CdProgress(
        state: CdTransferState.connecting,
        link: CdLinkType.none,
        message: '初始化...',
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
        _log('文件已保存: $path');
      },
    );
    _transfer = transfer;
    final modeLabel = useMqtt
        ? (direct ? '公网中继+局域网直连（零配置）' : '公网中继（零配置）')
        : direct
            ? '局域网直连（无服务器）'
            : '信令服务器 $server';
    _log('启动传输：${_mode.label}，角色 ${_isSender ? "发送" : "接收"}，房间 $room，$modeLabel');
    try {
      await transfer.start();
    } catch (e) {
      if (!mounted || token != _runId) return;
      _log('启动失败: $e');
      setState(() {
        _busy = false;
        _progress = CdProgress(
          state: CdTransferState.failed,
          link: CdLinkType.none,
          message: '启动失败: $e',
        );
      });
    }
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
        message: '已取消',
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

  Future<void> _showAcceptDialog(CdProgress p, String? senderName) async {
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.file_download_outlined),
          SizedBox(width: 8),
          Flexible(child: Text('接收文件请求')),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (senderName != null && senderName.isNotEmpty) Text('发送方: $senderName'),
            Text('文件名: ${p.fileName ?? '未知'}'),
            Text('大小: ${CdUtil.prettySize(p.total)}'),
            const SizedBox(height: 8),
            Text(
              '链接: ${p.link == CdLinkType.p2pUdp ? "P2P 直连" : "端到端加密中继"}',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            Text('接收后会自动校验整文件 SHA-256。', style: Theme.of(ctx).textTheme.bodySmall),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('拒绝')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('接受并保存')),
        ],
      ),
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
      builder: (ctx) => AlertDialog(
        title: const Text('怎么用'),
        content: const SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('最简单（推荐，一键传）', style: TextStyle(fontWeight: FontWeight.bold)),
              SizedBox(height: 4),
              Text('1. 发送方点「发送文件」选文件（无需配置任何服务器）。'),
              Text('2. 同一 Wi-Fi：接收方点「接收文件」，在「附近设备」里点一下发送方即可。'),
              Text('3. 异地/公网：把界面上的邀请码（CD3 开头，或扫二维码）发给对方，对方点「接收文件」粘贴邀请码。'),
              Text('4. 收到文件请求后点「接受并保存」，文件自动校验 SHA-256 并保存到下载目录。'),
              SizedBox(height: 12),
              Text('手动模式（高级设置）', style: TextStyle(fontWeight: FontWeight.bold)),
              SizedBox(height: 4),
              Text('1. 两端填同一个信令服务器地址和同一个 6 位房间码。'),
              Text('2. 两端选同一种加密方式：'),
              Padding(
                padding: EdgeInsets.only(left: 10, top: 2, bottom: 6),
                child: Text('· X25519：核对 6 位安全码（或扫对方展示的二维码）即可，无需口令\n'
                    '· 房间码 + 口令：双方输入同样的口令\n'
                    '· 预共享密钥：一端点刷新生成，把 52 位密钥离线告诉对方'),
              ),
              Text('3. 一端选「发送文件」并选文件，另一端选「接收文件」再点「开始加密传输」。'),
              SizedBox(height: 10),
              Text('安全提示：密钥只在两端本地派生，服务器只转发密文；传输中断会删掉半成品，不会留下 .part 文件。',
                  style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
        ],
      ),
    );
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _showSnack('已复制$label');
  }

  @override
  void dispose() {
    _runId++;
    _transfer?.cancel();
    _serverCtrl.dispose();
    _roomCtrl.dispose();
    _passwordCtrl.dispose();
    _pskCtrl.dispose();
    _deviceNameCtrl.dispose();
    _quickInviteFallbackTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.lock_outline_rounded),
            SizedBox(width: 10),
            Flexible(
              child: Text('CryptDrop · 端到端加密传输', overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '使用说明',
            onPressed: _showHelp,
            icon: const Icon(Icons.help_outline_rounded),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 980;
          final left = <Widget>[
            _buildStatusCard(cs),
            const SizedBox(height: 16),
            _buildAdvancedCard(cs),
          ];
          final right = <Widget>[
            _buildLogsCard(cs),
          ];
          return SingleChildScrollView(
            padding: EdgeInsets.all(wide ? 24 : 14),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildQuickCard(cs),
                    const SizedBox(height: 16),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 11,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left),
                          ),
                          const SizedBox(width: 20),
                          Expanded(
                            flex: 10,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right),
                          ),
                        ],
                      )
                    else
                      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...left, ...right]),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 傻瓜模式主卡片
  // ---------------------------------------------------------------------------

  Widget _buildQuickCard(ColorScheme cs) {
    final showInvite = _busy && _quickFlow && _isSender && _quickInvite != null;
    final preparingInvite = _busy && _quickFlow && _isSender && _quickInvite == null;
    final waitingReceive = _busy && _quickFlow && !_isSender;
    final pendingName = _selectedFile?.split(Platform.pathSeparator).last;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              cs.primaryContainer.withValues(alpha: 0.55),
              cs.surface,
            ],
          ),
        ),
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.bolt_rounded, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('一键传文件', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                ),
                Chip(
                  label: const Text('傻瓜模式', style: TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '点一下就能传：同一 Wi-Fi，对方点「接收文件」会自动看到你，点一下即连；异地/公网，把「邀请码」或二维码发给对方粘贴即可。数据端到端加密，优先 P2P 直连，零配置、无需自建服务器。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _quickSend,
                    icon: const Icon(Icons.upload_file_rounded),
                    label: const Text('发送文件', style: TextStyle(fontWeight: FontWeight.w700)),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _quickReceive,
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('接收文件', style: TextStyle(fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  ),
                ),
              ],
            ),
            if (pendingName != null && !_busy)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    const Icon(Icons.insert_drive_file_outlined, size: 16),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '待发送：$pendingName${_selectedFileSize == null ? '' : '（${CdUtil.prettySize(_selectedFileSize!)}）'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            if (preparingInvite)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Row(
                  children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '正在开启局域网直连并连接公网中继…（同一 Wi-Fi 对方已经可以在「附近设备」看到你）',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            if (showInvite) _buildInviteBox(cs),
            if (waitingReceive)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(Icons.hourglass_top_rounded, size: 18, color: cs.primary),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _quickDirect
                            ? '正在连接发送方…连上后收到请求会弹出确认框，点「接受并保存」即可，文件会自动校验并保存到${Platform.isAndroid ? '系统「下载/CryptDrop」' : '下载目录'}。'
                            : '正在通过公共中继找到发送方…收到请求后会弹出确认框，点「接受并保存」即可，文件会自动校验并保存到${Platform.isAndroid ? '系统「下载/CryptDrop」' : '下载目录'}。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildInviteBox(ColorScheme cs) {
    final invite = _quickInvite!;
    final isPublicInvite = invite.startsWith('CD3');
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.qr_code_2_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '异地/公网：把邀请码发给对方（微信 / 短信 / 念给对方），对方点「接收文件」粘贴即可；同一 Wi-Fi 对方在「附近设备」里点一下也能直接连：',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  child: SelectableText(
                    invite,
                    style: const TextStyle(
                      fontFamily: 'Consolas',
                      fontFamilyFallback: ['Courier New', 'monospace'],
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: '复制邀请码',
                onPressed: () => _copy(invite, '邀请码'),
                icon: const Icon(Icons.copy_rounded),
              ),
              const SizedBox(width: 6),
              Container(
                width: 92,
                height: 92,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: QrImageView(data: invite, size: 84, backgroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_quickIps.length > 1)
            Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('对方连不上？换一个本机地址：', style: Theme.of(context).textTheme.bodySmall),
                TextButton(
                  onPressed: _rotateQuickIp,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: Text('换地址（${_quickIpIndex + 1}/${_quickIps.length} · ${_quickIps[_quickIpIndex]}）'),
                ),
              ],
            ),
          if (!isPublicInvite)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '公网中继暂不可用：当前邀请码为局域网直连（CD2），仅同一 Wi-Fi/局域网可用。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5, color: cs.error),
              ),
            ),
          Text(
            '邀请码只含房间码与公共中继地址，不含密钥；握手后双方界面会显示 6 位安全码，可核对防中间人。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(ColorScheme cs) {
    final p = _progress;
    final linkLabel = switch (p.link) {
      CdLinkType.p2pUdp => 'P2P UDP 直连',
      CdLinkType.relay => '端到端加密中继',
      CdLinkType.punching => '正在打洞',
      CdLinkType.none => '未连接',
    };
    final stateColor = switch (p.state) {
      CdTransferState.success => Colors.green,
      CdTransferState.failed => Colors.red,
      CdTransferState.cancelled => Colors.orange,
      _ => cs.primary,
    };
    final showRate = p.speedBps > 0 && (p.state == CdTransferState.transferring || p.state == CdTransferState.verifying);
    final etaText = (p.etaSeconds != null && p.etaSeconds! > 0 && p.state == CdTransferState.transferring)
        ? ' · 剩余 ${CdUtil.prettyDuration(p.etaSeconds!)}'
        : '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Icons.shield_rounded, color: stateColor),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(p.message, style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(linkLabel, style: const TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ],
            ),
            if (p.total > 0) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: p.ratio, minHeight: 8, borderRadius: BorderRadius.circular(4)),
              const SizedBox(height: 6),
              Text(
                '${CdUtil.prettySize(p.transferred.clamp(0, p.total))} / ${CdUtil.prettySize(p.total)}'
                '  ·  ${(p.ratio * 100).toStringAsFixed(1)}%'
                '${showRate ? '  ·  ${CdUtil.prettySpeed(p.speedBps)}$etaText' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (p.fileName != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    p.fileName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
            if (p.sas != null && p.qrPayload != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: QrImageView(data: p.qrPayload!, size: 78),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('X25519 配对安全码（双方核对一致）', style: Theme.of(context).textTheme.bodySmall),
                          const SizedBox(height: 4),
                          Text(
                            p.sas!,
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 4,
                              color: cs.primary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '密钥指纹: ${_transfer?.fingerprint?.substring(0, 16) ?? ''}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '复制安全码',
                      onPressed: () => _copy(p.sas!, '安全码'),
                      icon: const Icon(Icons.copy),
                    ),
                  ],
                ),
              ),
            ],
            if (_savedPath != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        '保存路径: $_savedPath',
                        style: TextStyle(color: Colors.green.shade700, fontSize: 12),
                      ),
                    ),
                    IconButton(
                      tooltip: '复制保存路径',
                      onPressed: () => _copy(_savedPath!, '保存路径'),
                      icon: const Icon(Icons.copy, size: 16),
                    ),
                  ],
                ),
              ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _stop,
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('取消'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 高级设置（原手动界面，默认折叠）
  // ---------------------------------------------------------------------------

  Widget _buildAdvancedCard(ColorScheme cs) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: const Icon(Icons.tune_rounded),
          title: const Text('高级设置（手动模式）'),
          subtitle: const Text('自定义加密模式 / 手动填服务器与房间码 / 保存目录 / 设备名'),
          shape: const Border(),
          collapsedShape: const Border(),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildConfigBody(cs),
            const Divider(height: 28),
            _buildActionBody(cs),
          ],
        ),
      ),
    );
  }

  Widget _buildConfigBody(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('1. 加密模式', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: CdKeyMode.values.map((m) {
            return ChoiceChip(
              label: Text(m.label),
              selected: _mode == m,
              onSelected: _busy ? null : (v) => setState(() => _mode = m),
            );
          }).toList(),
        ),
        if (_mode == CdKeyMode.password) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _passwordCtrl,
            enabled: !_busy,
            obscureText: _obscurePassword,
            decoration: InputDecoration(
              labelText: '共享口令（双方一致，建议 12 位以上）',
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.key),
              suffixIcon: IconButton(
                tooltip: _obscurePassword ? '显示口令' : '隐藏口令',
                onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              ),
            ),
          ),
        ],
        if (_mode == CdKeyMode.preshared) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _pskCtrl,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: '预共享密钥（52 位 Base32）',
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.vpn_key),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '复制密钥',
                    onPressed: _pskCtrl.text.isEmpty ? null : () => _copy(_pskCtrl.text.trim(), '预共享密钥'),
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                  IconButton(
                    tooltip: '生成新密钥',
                    onPressed: _busy ? null : () => setState(() => _pskCtrl.text = CdUtil.randomBase32(32)),
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        if (_mode == CdKeyMode.ecdh)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '双方核对 6 位安全码（或扫对方屏幕上的二维码）确认无中间人；无需预置口令。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const Divider(height: 24),
        Text('2. 信令与房间', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          controller: _serverCtrl,
          enabled: !_busy,
          keyboardType: TextInputType.url,
          autocorrect: false,
          onChanged: (_) => _manualServer = true,
          decoration: InputDecoration(
            labelText: '信令服务器（ws:// 或 wss://）',
            hintText: Platform.isAndroid ? '如 ws://192.168.1.10:8787' : 'ws://127.0.0.1:8787',
            helperText: _manualServer
                ? '已启用手动服务器（快速模式也会用它）；点右侧按钮可改回自动探测本机'
                : '自动模式：电脑端点「发送文件」会自动启动本机信令服务器',
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.dns_outlined),
            suffixIcon: _manualServer
                ? IconButton(
                    tooltip: '改回自动（自动启动本机服务器）',
                    onPressed: _busy ? null : _resetAutoServer,
                    icon: const Icon(Icons.restart_alt_rounded),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _roomCtrl,
                enabled: !_busy,
                maxLength: 6,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: '6 位房间码',
                  border: OutlineInputBorder(),
                  counterText: '',
                  prefixIcon: Icon(Icons.meeting_room_outlined),
                ),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]'))],
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: '随机房间码',
              onPressed: _busy ? null : () => setState(() => _roomCtrl.text = CdUtil.generateRoom()),
              icon: const Icon(Icons.shuffle),
            ),
            IconButton.filledTonal(
              tooltip: '复制房间码',
              onPressed: () => _copy(CdUtil.normalizeRoom(_roomCtrl.text), '房间码'),
              icon: const Icon(Icons.copy),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _deviceNameCtrl,
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: '设备名称（对端可见）',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.devices),
          ),
        ),
      ],
    );
  }

  Widget _buildActionBody(ColorScheme cs) {
    final selectedName = _selectedFile?.split(Platform.pathSeparator).last;
    final selectedLabel = _selectedFile == null
        ? '选择要发送的文件'
        : '已选: $selectedName${_selectedFileSize == null ? '' : '（${CdUtil.prettySize(_selectedFileSize!)}）'}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('3. 选择角色与文件', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('发送文件'), icon: Icon(Icons.upload_file)),
            ButtonSegment(value: false, label: Text('接收文件'), icon: Icon(Icons.download)),
          ],
          selected: {_isSender},
          onSelectionChanged: _busy ? null : (s) => setState(() => _isSender = s.first),
        ),
        const SizedBox(height: 12),
        if (_isSender)
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickFile,
            icon: const Icon(Icons.folder_open),
            label: Text(selectedLabel, overflow: TextOverflow.ellipsis),
          )
        else if (Platform.isAndroid)
          OutlinedButton.icon(
            onPressed: null,
            icon: const Icon(Icons.download_done_outlined),
            label: const Text('保存位置：系统「下载/CryptDrop」', overflow: TextOverflow.ellipsis),
          )
        else
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickSaveDir,
            icon: const Icon(Icons.save_alt),
            label: Text(
              _saveDir == null ? '保存位置：默认下载目录' : '保存位置: $_saveDir',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _busy ? null : _start,
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(_busy ? '传输进行中...' : '开始加密传输'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      ],
    );
  }

  Widget _buildLogsCard(ColorScheme cs) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.terminal, size: 18),
                const SizedBox(width: 6),
                Text('运行日志', style: Theme.of(context).textTheme.titleSmall),
                const Spacer(),
                TextButton(
                  onPressed: _logs.isEmpty ? null : () => _copy(_logs.reversed.join('\n'), '日志'),
                  child: const Text('复制'),
                ),
                TextButton(onPressed: () => setState(() => _logs.clear()), child: const Text('清空')),
              ],
            ),
            Container(
              height: 200,
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  _logs.isEmpty ? '暂无日志' : _logs.join('\n'),
                  style: const TextStyle(fontSize: 11.5, fontFamily: 'Consolas'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


class _ReceiveChoice {
  final CdInvite? invite;
  final CdLanBeacon? beacon;

  const _ReceiveChoice.invite(CdInvite this.invite) : beacon = null;
  const _ReceiveChoice.beacon(CdLanBeacon this.beacon) : invite = null;
}

/// 「接收文件」选择器：上半部分自动列出同一 Wi-Fi 正在发送文件的设备（点一下就连），
/// 下半部分支持粘贴邀请码（CD3 公网 / CD2 局域网 / CD1 服务器）。
class _ReceivePickerDialog extends StatefulWidget {
  const _ReceivePickerDialog();

  @override
  State<_ReceivePickerDialog> createState() => _ReceivePickerDialogState();
}

class _ReceivePickerDialogState extends State<_ReceivePickerDialog> {
  final _browser = CdLanBrowser();
  final _inviteCtrl = TextEditingController();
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

  void _submitInvite() {
    final inv = CdInvite.tryParse(_inviteCtrl.text);
    if (inv == null) {
      setState(() => _err = '邀请码格式不对，应形如：\nCD3 8F3K2Q 7c1f9a20b3d4e5f6 wss://broker.emqx.io:8084/mqtt');
      return;
    }
    Navigator.pop(context, _ReceiveChoice.invite(inv));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final beacons = _browser.beacons;
    return AlertDialog(
      title: const Row(children: [
        Icon(Icons.download_rounded),
        SizedBox(width: 8),
        Flexible(child: Text('接收文件')),
      ]),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.wifi_find_rounded, size: 18, color: cs.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('同一 Wi-Fi 的附近设备', style: Theme.of(context).textTheme.titleSmall),
                  ),
                  if (_starting) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
              const SizedBox(height: 6),
              if (beacons.isNotEmpty)
                ...beacons.map((b) => Card(
                      margin: const EdgeInsets.only(bottom: 6),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          backgroundColor: cs.primaryContainer,
                          child: Icon(Icons.send_rounded, size: 18, color: cs.onPrimaryContainer),
                        ),
                        title: Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('待发送 ${b.size > 0 ? CdUtil.prettySize(b.size) : "文件"} · ${b.host}'),
                        trailing: FilledButton(
                          onPressed: () => Navigator.pop(context, _ReceiveChoice.beacon(b)),
                          child: const Text('接收'),
                        ),
                        onTap: () => Navigator.pop(context, _ReceiveChoice.beacon(b)),
                      ),
                    ))
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _starting
                        ? '正在搜索附近正在发送文件的设备…'
                        : '还没发现附近设备。请让对方点「发送文件」并保持界面打开（两台设备需在同一个 Wi-Fi）；或者用下方邀请码经公网连接。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (_browseError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_browseError!, style: TextStyle(fontSize: 11.5, color: cs.error)),
                ),
              const SizedBox(height: 14),
              Text('异地/公网：粘贴对方邀请码', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              TextField(
                controller: _inviteCtrl,
                minLines: 1,
                maxLines: 3,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  hintText: 'CD3 8F3K2Q 7c1f9a20b3d4e5f6 wss://broker.emqx.io:8084/mqtt',
                  errorText: _err,
                  errorMaxLines: 3,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) {
                  if (_err != null) setState(() => _err = null);
                },
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      final t = data?.text?.trim() ?? '';
                      if (t.isNotEmpty) {
                        setState(() {
                          _inviteCtrl.text = t;
                          _err = null;
                        });
                      }
                    },
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: const Text('从剪贴板粘贴'),
                  ),
                  FilledButton.icon(
                    onPressed: _submitInvite,
                    icon: const Icon(Icons.link_rounded, size: 18),
                    label: const Text('用邀请码连接'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '邀请码只含房间码和连接地址，不含密钥；连上后界面会显示 6 位安全码，可与对方核对防中间人。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      ],
    );
  }
}
