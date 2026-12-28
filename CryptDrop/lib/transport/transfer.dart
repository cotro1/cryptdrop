import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:path_provider/path_provider.dart';

import '../core/platform_storage.dart';
import '../core/protocol.dart';
import '../core/session.dart';
import 'direct_link.dart';
import 'hybrid_channel.dart';
import 'mqtt_signaling.dart';
import 'signaling.dart';
import 'udp_link.dart';

/// 一次文件传输会话的完整编排：信令握手 -> P2P 打洞/中继 -> 加密传输 -> 校验
class CdTransfer {
  final CdKeyMode mode;
  /// 「傻瓜模式」局域网直连：不用信令服务器，靠 UDP 广播发现 + TCP 直连交换握手
  final bool direct;
  /// 直连接收端要连的发送方地址（来自局域网发现）
  final String? directHost;
  final int? directPort;

  /// 公网模式：公共中继地址列表（空 = 不使用公网中继）；[direct] 为 true 时两者同时开启（混合）
  final List<String> brokerUrls;

  /// 公网会合主题的一次性随机令牌（与邀请码一起传递）
  final String mqttToken;

  /// 公共中继就绪时回调实际连上的地址（用于生成 CD3 邀请码）
  final void Function(String brokerUrl)? onBrokerReady;

  static const String lanMagic = CdLanDiscovery.magic;
  final String serverUrl;
  final String room;
  final String password;
  final String pskBase32;
  final bool isSender;
  final String? filePath;
  final String? saveDir;
  /// Android：校验通过后把文件发布到系统公共「下载/CryptDrop/」目录
  final bool saveToPublicDownloads;
  final CdDownloadsPublisher? downloadsPublisher;
  final String deviceName;
  final List<String> stunServers;
  final void Function(CdProgress) onProgress;
  final void Function(String) onLog;
  final void Function(String savedPath)? onFileSaved;

  /// 超过该大小启用大窗口 + 并 encrypt/decrypt 工作池（512KB，8 个 64KB 分片）
  static const int highThroughputThreshold = 512 * 1024;

  late final String peerId;
  late final CdLocalParams localParams;
  late final CdUdpLink udp;
  late final CdSignalingTransport signaling;

  CdCryptoSession? _session;
  CdReliableChannel? _channel;

  String? get fingerprint => _session?.fingerprint;

  /// 发送端局域网直连监听端口（用于生成 CD2 兜底邀请码）
  int? get directListenPort {
    final s = _signalingOrNull;
    if (s is CdDirectChannel) return s.listenPort;
    if (s is CdHybridChannel) return s.lan.listenPort;
    return null;
  }

  /// 实际连上的公共中继地址（用于生成 CD3 邀请码）
  String? get brokerUrlInUse {
    final s = _signalingOrNull;
    if (s is CdMqttSignaling) return s.activeBrokerUrl;
    if (s is CdHybridChannel) return s.activeBrokerUrl;
    return null;
  }

  CdSignalingTransport? get _signalingOrNull => _started ? signaling : null;

  /// 对端在 hello 里自报的设备名（仅用于界面展示，属于公开元数据）
  String? get remoteDeviceName => _remoteHello?['name'] as String?;

  String? _peerId;
  CdRemoteParams? _remoteParams;
  Map<String, dynamic>? _remoteHello;
  bool _handshakeStarted = false;
  bool _started = false;
  bool _stopped = false;
  bool _accepting = false;
  bool _finishing = false;
  /// 对端已发来 ready（可能在本地密钥协商完成之前到达，握手完成时要补发 offer）
  bool _peerReady = false;
  bool _offerStarted = false;

  // 发送端状态
  Map<String, dynamic>? _offer;
  int _totalChunks = 0;
  int _sentChunks = 0;
  int _sentBytes = 0;

  // 接收端状态
  RandomAccessFile? _outFile;
  File? _finalFile;
  String? _finalFileName;
  int _receivedBytes = 0;
  int _receivedChunks = 0;
  int _expectedChunks = 0;
  String? _expectedSha;
  String? _partPath;

  // 速率 / ETA 估算（整体平均，足够稳定且不受单块抖动影响）
  DateTime? _transferStartedAt;
  double _speedBps = 0;
  int? _etaSeconds;
  DateTime _lastProgressEmit = DateTime.fromMillisecondsSinceEpoch(0);

  /// 大文件时把进度刷新节流到 ~12fps，避免每 64KB setState 一次拖慢主 isolate
  bool _shouldEmitProgress() {
    final now = DateTime.now();
    if (now.difference(_lastProgressEmit).inMilliseconds < 80) return false;
    _lastProgressEmit = now;
    return true;
  }

  CdTransferState _state = CdTransferState.connecting;
  CdLinkType _link = CdLinkType.none;
  String _status = '准备中...';

  CdTransfer({
    required this.mode,
    this.serverUrl = '',
    this.direct = false,
    this.directHost,
    this.directPort,
    this.brokerUrls = const [],
    this.mqttToken = '',
    this.onBrokerReady,
    required this.room,
    required this.password,
    required this.pskBase32,
    required this.isSender,
    this.filePath,
    this.saveDir,
    this.saveToPublicDownloads = false,
    this.downloadsPublisher,
    required this.deviceName,
    this.stunServers = CdUdpLink.defaultStunServers,
    required this.onProgress,
    required this.onLog,
    this.onFileSaved,
  }) {
    peerId = CdUtil.randomHex(16);
    localParams = CdLocalParams.create(mode);
  }

  void _updateRate(int bytes, int total) {
    if (_state != CdTransferState.transferring) return;
    final startedAt = _transferStartedAt;
    if (startedAt == null || bytes <= 0) return;
    final elapsedSec = DateTime.now().difference(startedAt).inMilliseconds / 1000.0;
    if (elapsedSec < 0.6) return; // 开头太短，数字没意义
    _speedBps = bytes / elapsedSec;
    _etaSeconds = (total > bytes && _speedBps > 0) ? ((total - bytes) / _speedBps).ceil() : 0;
  }

  void _emit({
    CdTransferState? state,
    CdLinkType? link,
    String? message,
    int? transferred,
    int? total,
    String? fileName,
  }) {
    if (state != null) _state = state;
    if (link != null) _link = link;
    if (message != null) _status = message;
    final bytes = transferred ?? (isSender ? _sentBytes : _receivedBytes);
    final totalBytes = total ?? ((_offer?['size'] as int?) ?? 0);
    _updateRate(bytes, totalBytes);
    onProgress(CdProgress(
      state: _state,
      link: _link,
      message: _status,
      transferred: bytes,
      total: totalBytes,
      fileName: fileName ?? _finalFileName ?? _offer?['name'] as String?,
      sas: _session?.sas,
      qrPayload: _session?.sas == null
          ? null
          : 'CDROP1:$room|${_session!.sas}|${base64.encode(localParams.publicKey!)}',
      speedBps: _speedBps,
      etaSeconds: _etaSeconds,
    ));
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    final sid = isSender ? CdUtil.randomBytes(8) : Uint8List(8);
    udp = CdUdpLink(sessionId: sid, stunServers: stunServers, onLog: onLog);
    udp.onP2pReady = (_) {
      _link = CdLinkType.p2pUdp;
      _emit(message: 'P2P 直连已建立（UDP）');
    };
    udp.onPunchTimeout = () {
      onLog('UDP 打洞超时，继续使用加密中继通道');
    };
    int? advertisedSize;
    if (direct && isSender && filePath != null) {
      try {
        advertisedSize = await File(filePath!).length();
      } catch (_) {}
    }
    void status(String s) {
      onLog(s);
      if (!_stopped) _emit(message: s);
    }

    if (brokerUrls.isNotEmpty) {
      final mqttCh = CdMqttSignaling(
        room: room,
        token: mqttToken,
        peerId: peerId,
        deviceName: deviceName,
        brokers: brokerUrls,
        onMessage: _onSignalMessage,
        onStatus: status,
        onBrokerReady: onBrokerReady,
      );
      if (direct) {
        // 发送端：局域网直连（广播 + TCP 监听）与公网中继同时在线，哪条先接通走哪条
        final lanCh = CdDirectChannel(
          isSender: isSender,
          room: room,
          peerId: peerId,
          deviceName: deviceName,
          directHost: directHost,
          directPort: directPort,
          size: advertisedSize,
          onMessage: _onSignalMessage,
          onStatus: status,
        );
        signaling = CdHybridChannel(
          lan: lanCh,
          mqtt: mqttCh,
          onMessage: _onSignalMessage,
          onStatus: status,
          onBrokerReady: onBrokerReady,
        );
      } else {
        signaling = mqttCh;
      }
    } else if (direct) {
      signaling = CdDirectChannel(
        isSender: isSender,
        room: room,
        peerId: peerId,
        deviceName: deviceName,
        directHost: directHost,
        directPort: directPort,
        size: advertisedSize,
        onMessage: _onSignalMessage,
        onStatus: status,
      );
    } else {
      signaling = CdSignaling(
        hostUrl: serverUrl,
        room: room,
        peerId: peerId,
        deviceName: deviceName,
        onMessage: _onSignalMessage,
        onStatus: status,
      );
    }

    final String initMsg;
    if (brokerUrls.isNotEmpty) {
      initMsg = direct ? '正在开启局域网直连并连接公网中继（无需自建服务器）...' : '正在连接公共中继（无需自建服务器）...';
    } else if (direct) {
      initMsg = isSender ? '正在开启局域网直连（无需服务器）...' : '正在连接发送方...';
    } else {
      initMsg = '正在连接信令服务器...';
    }
    _emit(state: CdTransferState.connecting, message: initMsg);
    udp.onDelivered = _onDelivered;
    final candidates = await udp.start();
    _localCandidates = candidates;
    await signaling.connect();
  }

  List<String> _localCandidates = const [];

  void _sendHandshake() {
    if (_handshakeStarted || _peerId == null || _stopped) return;
    if (!isSender && _remoteParams == null) return; // 等待发送端下发的 sessionId
    _handshakeStarted = true;
    final params = localParams.toSignal(
      sessionIdHex: isSender ? hex.encode(udp.sessionId) : (_remoteParams != null ? hex.encode(_remoteParams!.sessionId) : null),
    );
    signaling.signal(params, _peerId!);
    signaling.signal({
      'k': 'hello',
      'role': isSender ? 'sender' : 'receiver',
      'candidates': _localCandidates,
      'name': deviceName,
      'caps': CdProto.capsV2,
    }, _peerId!);
    _emit(state: CdTransferState.handshaking, message: '正在协商加密密钥与 P2P 打洞...');
  }

  void _onSignalMessage(Map<String, dynamic> msg) {
    if (_stopped) return;
    switch (msg['t']) {
      case 'peer':
        _peerId = msg['peer'] as String?;
        onLog('对端已加入房间: ${msg['name'] ?? _peerId}');
        _sendHandshake();
        break;

      case 'peer_left':
        _fail('对端已离开房间');
        break;

      case 'error':
        _fail((direct || brokerUrls.isNotEmpty) ? '${msg['msg']}' : '信令错误: ${msg['msg']}');
        break;

      case 'signal':
        _handlePeerSignal(msg);
        break;

      case 'relay':
        final rawStr = msg['data'] as String?;
        if (rawStr != null && _channel != null) {
          try {
            _channel!.receiveRaw(Uint8List.fromList(base64.decode(rawStr)));
          } catch (e) {
            onLog('中继包解析失败: $e');
          }
        }
        break;
    }
  }

  void _handlePeerSignal(Map<String, dynamic> msg) {
    final from = msg['from'] as String?;
    if (from == null) return;
    final data = msg['data'];
    if (data is! Map<String, dynamic>) return;
    onLog('收到信令 ${data['k']} (from ${from.substring(0, 8)})');

    if (data['k'] == 'params') {
      final parsed = CdRemoteParams.fromSignal(data);
      if (parsed == null) {
        _fail('对端密钥参数无效');
        return;
      }
      _remoteParams = parsed;
      if (!isSender) udp.setSessionId(parsed.sessionId);
    }

    _peerId ??= from;
    _sendHandshake();
    switch (data['k']) {
      case 'params':
        _tryFinishHandshake();
        break;

      case 'hello':
        _remoteHello = data;
        final role = data['role'] as String?;
        if ((isSender && role != 'receiver') || (!isSender && role != 'sender')) {
          _fail('双方角色冲突：请一端选「发送」，另一端选「接收」');
          return;
        }
        _tryFinishHandshake();
        break;

      case 'ready':
        // 接收端的 ready 可能先于发送端本地密钥协商完成到达；记下来，握手完成后补发 offer
        _peerReady = true;
        if (isSender) _sendOffer();
        break;

      case 'accept':
        if (isSender) _startSendingFile();
        break;

      case 'reject':
        _stopped = true;
        _emit(state: CdTransferState.cancelled, message: '接收方拒绝了文件');
        _cleanup();
        break;

      case 'done':
        final ok = data['ok'] == true;
        if (isSender) {
          if (ok) {
            _stopped = true;
            _emit(state: CdTransferState.success, message: '传输完成，接收方校验通过');
            _cleanup();
          } else {
            _fail('接收方校验失败：${data['msg'] ?? '哈希不匹配'}');
          }
        }
        break;

      case 'cancel':
        _stopped = true;
        _emit(state: CdTransferState.cancelled, message: '对端已取消传输');
        _cleanup();
        break;
    }
  }

  Future<void> _tryFinishHandshake() async {
    if (_channel != null || _remoteParams == null || _remoteHello == null || _peerId == null) return;
    try {
      final session = await CdCryptoSession.derive(
        local: localParams,
        remote: _remoteParams!,
        room: room,
        password: password,
        pskBase32: pskBase32,
      );
      _session = session;
      _channel = udp.attachChannel(session, _routeRaw);
      _channel!.onFatal = (msg) => _fail(msg);
      final remoteCaps = (_remoteHello!['caps'] as List?)?.whereType<String>().toSet() ?? const <String>{};
      // 只有对端也支持分片时才启用 UDP 应用层分片；旧版对端继续收原始大包
      udp.fragmentOutgoing = remoteCaps.contains('frag');
      final linkLabel = session.sas != null ? '安全码 ${session.sas}' : '指纹 ${session.fingerprint.substring(0, 12)}';
      onLog('端到端加密已就绪：$linkLabel');
      _emit(
        state: CdTransferState.handshaking,
        link: CdLinkType.relay,
        message: '加密就绪（$linkLabel），正在打洞直连...',
      );
      final candidates = (_remoteHello!['candidates'] as List?)?.cast<String>() ?? [];
      udp.startPunching(candidates);
      signaling.signal({'k': 'ready'}, _peerId!);
      // 若对端的 ready 在握手完成前就到达，_sendOffer 当时因 _channel 为空被跳过，这里补发
      if (isSender && _peerReady) unawaited(_sendOffer());
    } catch (e) {
      _fail('密钥协商失败: $e');
    }
  }

  void _routeRaw(Uint8List raw) {
    if (_stopped || _peerId == null) return;
    final sig = _signalingOrNull;
    if (sig == null) return;
    // 局域网直连已经有可靠的 TCP 通道（CdDirectChannel）时优先走 TCP：
    // 避免 64KB 巨型 UDP 包被 IP 分片后在路由器/Wi-Fi 上大量丢包，导致大文件重传超时。
    if (sig is CdDirectChannel && sig.connected) {
      sig.relay(raw, _peerId!);
      return;
    }
    if (sig is CdHybridChannel && sig.lanActive) {
      sig.relay(raw, _peerId!);
      return;
    }
    if (udp.isP2p) {
      udp.sendToPeer(raw);
    } else {
      sig.relay(raw, _peerId!);
    }
  }

  /// offer 合法性校验：字段类型、分片数与大小必须自洽，sha256 必须是 64 位十六进制
  static bool isValidOffer(Map<String, dynamic> m) {
    final size = m['size'];
    final chunks = m['chunks'];
    final sha = m['sha256'];
    if (size is! int || size < 0) return false;
    if (size > CdProto.maxPlainChunk * 0xFFFFFFFF) return false;
    if (chunks is! int || chunks != (size + CdProto.maxPlainChunk - 1) ~/ CdProto.maxPlainChunk) {
      return false;
    }
    return sha is String && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha);
  }

  Future<void> _sendOffer() async {
    if (_offerStarted || _stopped || _channel == null || filePath == null) return;
    _offerStarted = true;
    final file = File(filePath!);
    if (!await file.exists()) {
      _fail('文件不存在: $filePath');
      return;
    }
    final size = await file.length();
    if (size >= highThroughputThreshold) {
      // 用户还在选是否接收时后台就把加密工作池拉起来，省掉开始传输的等待
      _channel?.enableHighThroughput();
      unawaited(_channel?.enablePool());
    }
    _emit(state: CdTransferState.waitingAccept, message: '正在计算文件校验和...', total: size);
    final sha = await _computeSha256(file);
    final chunks = (size + CdProto.maxPlainChunk - 1) ~/ CdProto.maxPlainChunk;
    final rawName = file.uri.pathSegments.isNotEmpty ? file.uri.pathSegments.last : 'file.bin';
    _offer = {
      'k': 'offer',
      'name': CdUtil.safeFileName(rawName),
      'size': size,
      'sha256': sha,
      'chunks': chunks,
    };
    _totalChunks = chunks;
    await _channel!.send(CdProto.typeFileCtl, utf8.encode(jsonEncode(_offer!)));
    _emit(
      state: CdTransferState.waitingAccept,
      message: '已发送文件请求，等待接收方确认...',
      total: size,
    );
  }

  Future<void> acceptFile() async {
    if (isSender || _offer == null || _peerId == null || _accepting || _outFile != null) return;
    _accepting = true;
    try {
      final dir = saveDir ?? await _defaultSaveDir();
      await Directory(dir).create(recursive: true);
      // 关键：对端给的文件名一律净化，绝不直接拼路径（防 ../../ 目录穿越）
      _finalFileName = CdUtil.safeFileName(_offer!['name'] as String?);
      _finalFile = File('$dir${Platform.pathSeparator}$_finalFileName');
      _partPath = '$dir${Platform.pathSeparator}.cryptdrop-${hex.encode(udp.sessionId)}.part';
      if (await File(_partPath!).exists()) await File(_partPath!).delete();
      _expectedSha = (_offer!['sha256'] as String).toLowerCase();
      _expectedChunks = _offer!['chunks'] as int;
      _receivedBytes = 0;
      _receivedChunks = 0;
      _transferStartedAt = DateTime.now();
      _speedBps = 0;
      _etaSeconds = null;
      if (_expectedChunks == 0) {
        // 空文件：没有数据分片，直接落一个空文件走校验流程
        await File(_partPath!).writeAsBytes(const <int>[], flush: true);
        signaling.signal({'k': 'accept'}, _peerId!);
        _emit(state: CdTransferState.transferring, message: '接收空文件...', total: 0);
        await _finishReceiving();
        return;
      }
      _outFile = await File(_partPath!).open(mode: FileMode.write);
      signaling.signal({'k': 'accept'}, _peerId!);
      _emit(state: CdTransferState.transferring, message: '接收中...', total: _offer!['size'] as int);
    } catch (e) {
      if (!_stopped) signaling.signal({'k': 'reject'}, _peerId!);
      _fail('无法创建接收文件: $e');
    }
  }

  Future<void> rejectFile() async {
    if (isSender || _stopped) return;
    _stopped = true;
    if (_peerId != null) signaling.signal({'k': 'reject'}, _peerId!);
    _emit(state: CdTransferState.cancelled, message: '已拒绝文件');
    if (_started) await _cleanup();
  }

  Future<void> cancel() async {
    if (_stopped) return;
    _stopped = true;
    if (_started) {
      try {
        if (_peerId != null && signaling.connected) {
          signaling.signal({'k': 'cancel'}, _peerId!);
        }
      } catch (_) {}
      await _cleanup();
    }
    _emit(state: CdTransferState.cancelled, message: '已取消');
  }

  Future<void> _startSendingFile() async {
    if (_channel == null || filePath == null || _offer == null || !isSender) return;
    final total = _offer!['size'] as int;
    if (total >= highThroughputThreshold) {
      _channel!.enableHighThroughput();
      // 已提前启动则立即返回；否则等最多 5 秒，真起不来会静默回退到主 isolate 加密
      await _channel!.enablePool();
    }
    _transferStartedAt = DateTime.now();
    _speedBps = 0;
    _etaSeconds = null;
    _lastProgressEmit = DateTime.fromMillisecondsSinceEpoch(0);
    _emit(
      state: CdTransferState.transferring,
      message: '正在多线程加密发送...',
      transferred: 0,
      total: total,
    );
    try {
      if (_totalChunks > 0) {
        final raf = await File(filePath!).open(mode: FileMode.read);
        _sentChunks = 0;
        _sentBytes = 0;
        try {
          while (true) {
            if (_stopped) return;
            final bytes = await raf.read(CdProto.maxPlainChunk);
            if (bytes.isEmpty) break;
            if (_sentChunks >= _totalChunks) break; // 文件在发送途中变长，按 offer 的分片数为准
            final isLast = _sentChunks + 1 >= _totalChunks;
            // send() 只等待窗口空位并排队加密，读文件/排队可以持续流水线推进
            await _channel!.send(
              CdProto.typeData,
              bytes,
              flags: CdProto.flagNeedAck | (isLast ? CdProto.flagLast : 0),
            );
            _sentChunks++;
            _sentBytes += bytes.length;
            if (isLast || _shouldEmitProgress()) {
              _emit(transferred: _sentBytes, total: total);
            }
          }
        } finally {
          await raf.close();
        }
      }
      _emit(
        state: CdTransferState.verifying,
        message: '发送完毕，等待接收方校验...',
        transferred: total,
        total: total,
      );
    } catch (e) {
      _fail('发送失败: $e');
    }
  }

  Future<void> _onDelivered(int type, Uint8List plaintext) async {
    if (_stopped) return;
    if (type == CdProto.typeData) {
      await handleDataChunk(plaintext);
      return;
    }
    if (type == CdProto.typeFileCtl) {
      try {
        final decoded = jsonDecode(utf8.decode(plaintext));
        if (decoded is! Map<String, dynamic> || decoded['k'] != 'offer') return;
        if (_offer != null) return; // 重复的 offer 忽略
        if (!isValidOffer(decoded)) {
          onLog('收到的文件请求字段不合法，已拒绝');
          if (_peerId != null && !isSender) signaling.signal({'k': 'reject'}, _peerId!);
          _fail('收到的文件请求无效');
          return;
        }
        _offer = decoded;
        _finalFileName = CdUtil.safeFileName(decoded['name'] as String?);
        final size = decoded['size'] as int;
        if (size >= highThroughputThreshold) {
          _channel?.enableHighThroughput();
          unawaited(_channel?.enablePool());
        }
        _emit(
          state: CdTransferState.waitingAccept,
          message: '收到文件请求：$_finalFileName (${CdUtil.prettySize(size)})',
          transferred: 0,
          total: size,
          fileName: _finalFileName,
        );
      } catch (e) {
        onLog('控制消息解析失败: $e');
      }
    }
  }

  /// 接收端按序收到一个文件数据块（由可靠通道保证按序、不重）
  Future<void> handleDataChunk(Uint8List plaintext) async {
    if (_stopped || _outFile == null) return;
    await _outFile!.writeFrom(plaintext);
    _receivedBytes += plaintext.length;
    _receivedChunks++;
    final done = _receivedChunks >= _expectedChunks;
    if (done || _shouldEmitProgress()) {
      _emit(
        state: CdTransferState.transferring,
        message: '接收中 ${CdUtil.prettySize(_receivedBytes)} / ${CdUtil.prettySize(_offer?['size'] ?? 0)}',
        transferred: _receivedBytes,
        total: _offer?['size'] as int?,
      );
    }
    if (done) {
      await _finishReceiving();
    }
  }

  Future<void> _finishReceiving() async {
    if (_finishing) return;
    _finishing = true;
    _emit(
      state: CdTransferState.verifying,
      message: '正在校验文件完整性...',
      transferred: _receivedBytes,
      total: _offer?['size'] as int?,
    );
    final out = _outFile;
    if (out != null) {
      await out.flush();
      await out.close();
      _outFile = null;
    }
    final partFile = File(_partPath!);
    final actualSha = await _computeSha256(partFile);
    final ok = actualSha.toLowerCase() == (_expectedSha ?? '').toLowerCase();
    if (ok) {
      String displayPath;
      String savedName = _finalFileName!;
      String? published;
      if (saveToPublicDownloads) {
        published = await _publishToDownloads(partFile, _finalFileName!);
      }
      if (published != null) {
        // 已发布到系统下载目录（如 下载/CryptDrop/xxx），删除临时文件
        try {
          if (await partFile.exists()) await partFile.delete();
        } catch (_) {}
        _partPath = null;
        _finalFile = null;
        displayPath = published;
      } else {
        // 回退：同目录重命名，避免覆盖已有同名文件
        var target = _finalFile!;
        var idx = 1;
        while (await target.exists()) {
          final name = _finalFileName!;
          final dot = name.lastIndexOf('.');
          final renamed = dot > 0
              ? '${name.substring(0, dot)} ($idx)${name.substring(dot)}'
              : '$name ($idx)';
          target = File('${target.parent.path}${Platform.pathSeparator}$renamed');
          idx++;
        }
        await partFile.rename(target.path);
        _partPath = null; // 已经落成正式文件，清理逻辑不要再去碰它
        _finalFile = target;
        displayPath = target.path;
        savedName = target.uri.pathSegments.last;
      }
      if (_peerId != null) signaling.signal({'k': 'done', 'ok': true}, _peerId!);
      _stopped = true;
      _emit(
        state: CdTransferState.success,
        message: '接收完成，SHA-256 校验通过，已保存到 $displayPath',
        transferred: _offer?['size'] as int?,
        total: _offer?['size'] as int?,
        fileName: savedName,
      );
      onFileSaved?.call(displayPath);
      await _cleanup();
    } else {
      if (await partFile.exists()) await partFile.delete();
      _partPath = null;
      if (_peerId != null) {
        signaling.signal({'k': 'done', 'ok': false, 'msg': 'SHA-256 不匹配'}, _peerId!);
      }
      _fail('文件校验失败（SHA-256 不匹配），可能传输被篡改或损坏');
    }
  }

  Future<String?> _publishToDownloads(File partFile, String name) async {
    final fn = downloadsPublisher ?? CdPlatformStorage.publishToDownloads;
    try {
      final res = await fn(sourcePath: partFile.path, displayName: name);
      if (res != null && res.isNotEmpty) return res;
    } catch (e) {
      onLog('保存到系统下载目录失败($e)，改为保存到应用目录');
    }
    return null;
  }

  Future<String> _defaultSaveDir() async {
    try {
      if (!Platform.isAndroid && !Platform.isIOS) {
        final dl = await getDownloadsDirectory();
        if (dl != null) return dl.path;
      }
    } catch (_) {}
    final docs = await getApplicationDocumentsDirectory();
    return docs.path;
  }

  static Future<String> _computeSha256(File file) async {
    final acc = AccumulatorSink<crypto_pkg.Digest>();
    final sink = crypto_pkg.sha256.startChunkedConversion(acc);
    final raf = await file.open(mode: FileMode.read);
    try {
      while (true) {
        final bytes = await raf.read(256 * 1024);
        if (bytes.isEmpty) break;
        sink.add(bytes);
      }
    } finally {
      await raf.close();
    }
    sink.close();
    return acc.events.single.toString();
  }

  void _fail(String msg) {
    if (_stopped) return;
    _stopped = true;
    onLog(msg);
    _emit(state: CdTransferState.failed, message: msg);
    if (_started) {
      // 让对端尽快知道本端失败/校验不匹配，不必傻等重传超时
      try {
        final sig = _signalingOrNull;
        if (sig != null && sig.connected && _peerId != null) {
          sig.signal({'k': 'cancel'}, _peerId!);
        }
      } catch (_) {}
      _cleanup();
    }
  }

  Future<void> _cleanup() async {
    final out = _outFile;
    _outFile = null;
    if (out != null) {
      try {
        await out.flush();
      } catch (_) {}
      try {
        await out.close();
      } catch (_) {}
    }
    // 中断（取消/失败）时删掉未完成的 .part，别在用户目录留下垃圾
    final part = _partPath;
    _partPath = null;
    if (part != null) {
      try {
        final f = File(part);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _channel?.dispose();
    _channel = null;
    try {
      await udp.close();
    } catch (_) {}
    try {
      await signaling.close();
    } catch (_) {}
  }
}
