import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/protocol.dart';
import 'transport/transfer.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CryptDropApp());
}

class CryptDropApp extends StatelessWidget {
  const CryptDropApp({super.key});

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
      home: const HomePage(),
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
    message: '选择加密模式并输入房间码即可开始',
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

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(withData: false, allowMultiple: false);
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;
    int? size;
    try {
      size = await File(path).length();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _selectedFile = path;
      _selectedFileSize = size;
    });
  }

  Future<void> _pickSaveDir() async {
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null) return;
    setState(() => _saveDir = dir);
  }

  Future<void> _start() async {
    final server = _serverCtrl.text.trim();
    if (server.isEmpty) {
      _showSnack(Platform.isAndroid
          ? '请先填写信令服务器地址，例如 ws://192.168.1.10:8787（运行服务器的电脑 IP）'
          : '请先填写信令服务器地址');
      return;
    }
    _serverCtrl.text = server;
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
    await _savePrefs();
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
    final transfer = CdTransfer(
      mode: _mode,
      serverUrl: server,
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
    _log('启动传输：${_mode.label}，角色 ${_isSender ? "发送" : "接收"}，房间 $room');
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
    setState(() {
      _busy = false;
      _transfer = null;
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
              Text('1. 两端填同一个信令服务器地址和同一个 6 位房间码。'),
              SizedBox(height: 6),
              Text('2. 两端选同一种加密方式：'),
              Padding(
                padding: EdgeInsets.only(left: 10, top: 2, bottom: 6),
                child: Text('· X25519：核对 6 位安全码（或扫对方展示的二维码）即可，无需口令\n'
                    '· 房间码 + 口令：双方输入同样的口令\n'
                    '· 预共享密钥：一端点刷新生成，把 52 位密钥离线告诉对方'),
              ),
              Text('3. 一端选「发送文件」并选文件，另一端选「接收文件」并点开始。'),
              SizedBox(height: 6),
              Text('4. 接收方弹窗确认后开始传输；界面会显示走的是 P2P 直连还是加密中继，以及实时速率。'),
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
            _buildConfigCard(cs),
          ];
          final right = <Widget>[
            _buildActionCard(cs),
            const SizedBox(height: 16),
            _buildLogsCard(cs),
          ];
          return SingleChildScrollView(
            padding: EdgeInsets.all(wide ? 24 : 14),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: wide
                    ? Row(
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
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...left, ...right]),
              ),
            ),
          );
        },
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
          ],
        ),
      ),
    );
  }

  Widget _buildConfigCard(ColorScheme cs) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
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
              decoration: InputDecoration(
                labelText: Platform.isAndroid
                    ? '信令服务器（如 ws://192.168.1.10:8787）'
                    : '信令服务器（ws:// 或 wss://）',
                hintText: Platform.isAndroid ? '填运行信令服务器那台设备的地址' : null,
                helperText: Platform.isAndroid ? '同一 Wi-Fi 填电脑的局域网 IP；跨网络填公网 VPS 地址' : null,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.dns_outlined),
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
        ),
      ),
    );
  }

  Widget _buildActionCard(ColorScheme cs) {
    final selectedName = _selectedFile?.split(Platform.pathSeparator).last;
    final selectedLabel = _selectedFile == null
        ? '选择要发送的文件'
        : '已选: $selectedName${_selectedFileSize == null ? '' : '（${CdUtil.prettySize(_selectedFileSize!)}）'}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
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
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                  onPressed: _stop,
                  icon: const Icon(Icons.stop),
                  label: const Text('取消'),
                ),
              ),
          ],
        ),
      ),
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
              height: 160,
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
