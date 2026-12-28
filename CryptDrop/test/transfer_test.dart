import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptdrop/core/invite.dart';
import 'package:cryptdrop/core/platform_storage.dart';
import 'package:cryptdrop/core/protocol.dart';
import 'package:cryptdrop/transport/direct_link.dart';
import 'package:cryptdrop/transport/mqtt_signaling.dart';
import 'package:cryptdrop/transport/transfer.dart';
import 'package:flutter_test/flutter_test.dart';

/// 找到信令服务器可执行文件：优先环境变量，其次根目录旧位置，再找 release/<版本>/ 发行目录。
String _findServerExe() {
  final candidates = <String>[
    Platform.environment['CRYPTDROP_SIGNALING_EXE'] ?? '',
    '../CryptDrop-SignalingServer.exe',
    'D:/opencode/send/CryptDrop-SignalingServer.exe',
  ];
  final releaseDir = Directory('../release');
  if (releaseDir.existsSync()) {
    final dirs = releaseDir.listSync().whereType<Directory>().toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    for (final d in dirs) {
      candidates.add('${d.path}/CryptDrop-SignalingServer.exe');
    }
  }
  final found = candidates.where((p) => p.isNotEmpty && File(p).existsSync()).toList();
  if (found.isEmpty) {
    throw StateError('找不到 CryptDrop-SignalingServer.exe：请先构建，或设置 CRYPTDROP_SIGNALING_EXE');
  }
  return File(found.first).absolute.path;
}

/// 端到端集成测试：启动真实信令服务器 exe，运行两个真实传输实例，校验落盘字节完全一致
Future<void> _runE2E(
  CdKeyMode mode,
  Uint8List data,
  String fileName, {
  bool saveToPublicDownloads = false,
  String? receiverPassword,
  CdDownloadsPublisher? downloadsPublisher,
  bool expectFailure = false,
}) async {
  final serverExePath = _findServerExe();
  final probe = await ServerSocket.bind('127.0.0.1', 0);
  final port = probe.port;
  await probe.close();
  final server = await Process.start(
    serverExePath,
    ['--port', '$port'],
    workingDirectory: File(serverExePath).parent.path,
  );
  addTearDown(() => server.kill());
  server.stdout.transform(utf8.decoder).listen((_) {});
  server.stderr.transform(utf8.decoder).listen((_) {});
  // 等待 onefile exe 解压并完成监听
  var ready = false;
  for (var i = 0; i < 40; i++) {
    try {
      final resp = await HttpClient().getUrl(Uri.parse('http://127.0.0.1:$port/health'));
      await resp.close();
      ready = true;
      break;
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
  expect(ready, isTrue, reason: 'signaling server did not start');

  final tempDir = await Directory.systemTemp.createTemp('cryptdrop_test_');
  final srcFile = File('${tempDir.path}${Platform.pathSeparator}$fileName');
  await srcFile.writeAsBytes(data);
  final dstDir = Directory('${tempDir.path}${Platform.pathSeparator}recv');
  await dstDir.create();

  final room = CdUtil.generateRoom();
  const password = 'TestPassword!2026#Secure';
  final psk = CdUtil.randomBase32(32);

  CdProgress? senderFinal;
  CdProgress? receiverFinal;
  String? savedPath;
  final senderDone = Completer<void>();
  final receiverDone = Completer<void>();

  final sender = CdTransfer(
    mode: mode,
    serverUrl: 'ws://127.0.0.1:$port',
    room: room,
    password: password,
    pskBase32: psk,
    isSender: true,
    filePath: srcFile.path,
    deviceName: 'TestSender',
    onProgress: (p) {
      if (p.state == CdTransferState.success ||
          p.state == CdTransferState.failed ||
          p.state == CdTransferState.cancelled) {
        senderFinal = p;
        if (!senderDone.isCompleted) senderDone.complete();
      }
    },
    onLog: (_) {},
  );

  CdTransfer? receiver;
  receiver = CdTransfer(
    mode: mode,
    serverUrl: 'ws://127.0.0.1:$port',
    room: room,
    password: receiverPassword ?? password,
    pskBase32: psk,
    isSender: false,
    saveDir: dstDir.path,
    saveToPublicDownloads: saveToPublicDownloads,
    downloadsPublisher: downloadsPublisher,
    deviceName: 'TestReceiver',
    onProgress: (p) {
      if (p.state == CdTransferState.waitingAccept) {
        receiver!.acceptFile();
      }
      if (p.state == CdTransferState.success ||
          p.state == CdTransferState.failed ||
          p.state == CdTransferState.cancelled) {
        receiverFinal = p;
        if (!receiverDone.isCompleted) receiverDone.complete();
      }
    },
    onLog: (_) {},
    onFileSaved: (path) => savedPath = path,
  );

  try {
    await sender.start();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await receiver.start();

    await Future.any([
      Future.wait([senderDone.future, receiverDone.future]),
      Future<void>.delayed(const Duration(seconds: 40)).then((_) => throw TimeoutException('Transfer timeout')),
    ]);
    final sFinal = senderFinal;
    final rFinal = receiverFinal;

    if (expectFailure) {
      expect(rFinal?.state, CdTransferState.failed, reason: 'receiver should fail: ${rFinal?.message}');
      expect(rFinal?.message ?? '', contains('解密失败'), reason: '错误应明确提示密钥/口令不一致');
      return;
    }
    expect(sFinal?.state, CdTransferState.success, reason: 'sender: ${sFinal?.message}');
    expect(rFinal?.state, CdTransferState.success, reason: 'receiver: ${rFinal?.message}');
    expect(savedPath, isNotNull);
    if (saveToPublicDownloads) {
      expect(savedPath, '下载/CryptDrop/$fileName');
      expect(rFinal?.message ?? '', contains('已保存到'));
      // 发布成功后临时文件与 .part 必须清理干净，不在应用目录留副本
      expect(dstDir.listSync(), isEmpty);
    } else {
      expect(await File(savedPath!).readAsBytes(), data);
    }
    if (mode == CdKeyMode.ecdh) {
      expect(sFinal?.sas, isNotNull);
      expect(sFinal?.sas, rFinal?.sas, reason: '双方安全码必须一致');
      expect(sender.fingerprint, receiver.fingerprint);
    }
    if (data.isEmpty) {
      expect(sFinal?.total, 0);
    }
  } finally {
    await sender.cancel();
    await receiver.cancel();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  }
}


/// 去中心化局域网直连 E2E：无信令服务器，靠 UDP 广播发现发送端 + TCP 直连交换握手
Future<void> _runLanDirectE2E(Uint8List data, String fileName) async {
  final tempDir = await Directory.systemTemp.createTemp('cryptdrop_lan_');
  final srcFile = File('${tempDir.path}${Platform.pathSeparator}$fileName');
  await srcFile.writeAsBytes(data);
  final dstDir = Directory('${tempDir.path}${Platform.pathSeparator}recv');
  await dstDir.create();

  final browser = CdLanBrowser();
  addTearDown(browser.stop);
  final started = await browser.start();
  expect(started, isTrue, reason: '接收端应能监听局域网发现端口：${browser.error}');

  final room = CdUtil.generateRoom();
  CdProgress? senderFinal;
  CdProgress? receiverFinal;
  String? savedPath;
  final senderDone = Completer<void>();
  final receiverDone = Completer<void>();

  final sender = CdTransfer(
    mode: CdKeyMode.ecdh,
    password: '',
    pskBase32: '',
    direct: true,
    room: room,
    deviceName: 'LanSender',
    isSender: true,
    filePath: srcFile.path,
    onProgress: (p) {
      if (p.state == CdTransferState.success ||
          p.state == CdTransferState.failed ||
          p.state == CdTransferState.cancelled) {
        senderFinal = p;
        if (!senderDone.isCompleted) senderDone.complete();
      }
    },
    onLog: (_) {},
  );

  CdTransfer? receiver;
  try {
    await sender.start();
    // 等待广播信标被接收端发现
    CdLanBeacon? found;
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final match = browser.beacons.where((b) => b.room == room).toList();
      if (match.isNotEmpty) {
        found = match.first;
        break;
      }
    }
    expect(found, isNotNull, reason: '接收端应通过 UDP 广播发现发送端');
    expect(found!.name, 'LanSender');
    expect(found.size, data.length);
    expect(sender.directListenPort, isNotNull);

    receiver = CdTransfer(
      mode: CdKeyMode.ecdh,
    password: '',
    pskBase32: '',
      direct: true,
      directHost: found.host,
      directPort: found.port,
      room: found.room,
      deviceName: 'LanReceiver',
      isSender: false,
      saveDir: dstDir.path,
      onProgress: (p) {
        if (p.state == CdTransferState.waitingAccept) receiver!.acceptFile();
        if (p.state == CdTransferState.success ||
            p.state == CdTransferState.failed ||
            p.state == CdTransferState.cancelled) {
          receiverFinal = p;
          if (!receiverDone.isCompleted) receiverDone.complete();
        }
      },
      onLog: (_) {},
      onFileSaved: (path) => savedPath = path,
    );
    await receiver.start();

    await Future.any([
      Future.wait([senderDone.future, receiverDone.future]),
      Future<void>.delayed(const Duration(seconds: 40)).then((_) => throw TimeoutException('LAN direct transfer timeout')),
    ]);
    expect(senderFinal?.state, CdTransferState.success, reason: 'sender: ${senderFinal?.message}');
    expect(receiverFinal?.state, CdTransferState.success, reason: 'receiver: ${receiverFinal?.message}');
    expect(savedPath, isNotNull);
    expect(await File(savedPath!).readAsBytes(), data);
    expect(senderFinal?.sas, receiverFinal?.sas);
  } finally {
    await sender.cancel();
    await receiver?.cancel();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  }
}

/// 公网（公共 MQTT 中继，零配置）E2E：发送端 = 混合通道（局域网 + 公网），接收端凭 CD3 邀请码经公网中继会合
Future<void> _runPublicRelayE2E(Uint8List data, String fileName) async {
  final tempDir = await Directory.systemTemp.createTemp('cryptdrop_pub_');
  final srcFile = File('${tempDir.path}${Platform.pathSeparator}$fileName');
  await srcFile.writeAsBytes(data);
  final dstDir = Directory('${tempDir.path}${Platform.pathSeparator}recv');
  await dstDir.create();

  final room = CdUtil.generateRoom();
  final token = CdUtil.randomHex(8);
  String? brokerInUse;
  CdProgress? senderFinal;
  CdProgress? receiverFinal;
  String? savedPath;
  final senderDone = Completer<void>();
  final receiverDone = Completer<void>();

  final sender = CdTransfer(
    mode: CdKeyMode.ecdh,
    password: '',
    pskBase32: '',
    direct: true,
    brokerUrls: CdMqttSignaling.defaultBrokers,
    mqttToken: token,
    room: room,
    deviceName: 'PublicSender',
    isSender: true,
    filePath: srcFile.path,
    onBrokerReady: (u) => brokerInUse = u,
    onProgress: (p) {
      if (p.state == CdTransferState.success ||
          p.state == CdTransferState.failed ||
          p.state == CdTransferState.cancelled) {
        senderFinal = p;
        if (!senderDone.isCompleted) senderDone.complete();
      }
    },
    onLog: (_) {},
  );

  CdTransfer? receiver;
  try {
    await sender.start();
    for (var i = 0; i < 100 && brokerInUse == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(brokerInUse, isNotNull, reason: '发送端应能连上公共中继');
    expect(sender.brokerUrlInUse, brokerInUse);

    // 模拟「把邀请码发给对方 → 对方粘贴解析」
    final invite = CdInvite.buildMqtt(room: room, token: token, brokerUrl: brokerInUse!);
    final parsed = CdInvite.tryParse(invite);
    expect(parsed, isNotNull);
    expect(parsed!.isMqtt, isTrue);

    receiver = CdTransfer(
      mode: CdKeyMode.ecdh,
    password: '',
    pskBase32: '',
      brokerUrls: <String>[parsed.brokerUrl!],
      mqttToken: parsed.token!,
      room: parsed.room,
      deviceName: 'PublicReceiver',
      isSender: false,
      saveDir: dstDir.path,
      onProgress: (p) {
        if (p.state == CdTransferState.waitingAccept) receiver!.acceptFile();
        if (p.state == CdTransferState.success ||
            p.state == CdTransferState.failed ||
            p.state == CdTransferState.cancelled) {
          receiverFinal = p;
          if (!receiverDone.isCompleted) receiverDone.complete();
        }
      },
      onLog: (_) {},
      onFileSaved: (path) => savedPath = path,
    );
    await receiver.start();

    await Future.any([
      Future.wait([senderDone.future, receiverDone.future]),
      Future<void>.delayed(const Duration(seconds: 60)).then((_) => throw TimeoutException('Public relay transfer timeout')),
    ]);
    expect(senderFinal?.state, CdTransferState.success, reason: 'sender: ${senderFinal?.message}');
    expect(receiverFinal?.state, CdTransferState.success, reason: 'receiver: ${receiverFinal?.message}');
    expect(savedPath, isNotNull);
    expect(await File(savedPath!).readAsBytes(), data);
    expect(senderFinal?.sas, receiverFinal?.sas);
  } finally {
    await sender.cancel();
    await receiver?.cancel();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final mode in CdKeyMode.values) {
    test('E2E transfer with ${mode.label}', () async {
      final data = Uint8List(200 * 1024);
      for (var i = 0; i < data.length; i++) {
        data[i] = (i * 31 + (i >> 8)) & 0xFF;
      }
      await _runE2E(mode, data, 'payload.bin');
    }, timeout: const Timeout(Duration(seconds: 60)));
  }

  test('E2E empty file (password mode)', () async {
    await _runE2E(CdKeyMode.password, Uint8List(0), 'empty.bin');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('E2E multi-chunk boundary (64000 * 2 + 1 bytes)', () async {
    final data = Uint8List(CdProto.maxPlainChunk * 2 + 1);
    for (var i = 0; i < data.length; i++) {
      data[i] = (i * 7 + 3) & 0xFF;
    }
    await _runE2E(CdKeyMode.ecdh, data, 'boundary.bin');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('E2E Android 发布到系统下载目录后清理临时文件', () async {
    final data = Uint8List(70000);
    for (var i = 0; i < data.length; i++) {
      data[i] = (i * 13 + 5) & 0xFF;
    }
    String? publishedSource;
    var publishedCalls = 0;
    await _runE2E(
      CdKeyMode.password,
      data,
      'photo 测试 (1).jpg',
      saveToPublicDownloads: true,
      downloadsPublisher: ({required String sourcePath, required String displayName}) async {
        publishedCalls++;
        publishedSource = sourcePath;
        expect(displayName, 'photo 测试 (1).jpg');
        expect(File(sourcePath).existsSync(), isTrue);
        expect(await File(sourcePath).length(), data.length);
        return '下载/CryptDrop/$displayName';
      },
    );
    expect(publishedCalls, 1);
    expect(publishedSource, isNotNull);
    expect(File(publishedSource!).existsSync(), isFalse, reason: '发布后应删除临时文件');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('E2E 局域网直连（无信令服务器：UDP 广播发现 + TCP 直连）', () async {
    final data = Uint8List(150 * 1024);
    for (var i = 0; i < data.length; i++) {
      data[i] = (i * 17 + 11) & 0xFF;
    }
    await _runLanDirectE2E(data, 'lan_payload.bin');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('E2E 局域网直连空文件', () async {
    await _runLanDirectE2E(Uint8List(0), 'lan_empty.bin');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('E2E 局域网直连大文件（启用 64 包大窗口 + 多 isolate 并行加解密）', () async {
    final data = Uint8List(8 * 1024 * 1024);
    for (var i = 0; i < data.length; i += 61) {
      data[i] = (i * 13 + 9) & 0xFF;
    }
    await _runLanDirectE2E(data, 'lan_big.bin');
  }, timeout: const Timeout(Duration(seconds: 90)));

  test(
    'E2E 公网（公共 MQTT 中继 CD3 邀请码，零配置）',
    () async {
      final data = Uint8List(150 * 1024);
      for (var i = 0; i < data.length; i++) {
        data[i] = (i * 23 + 7) & 0xFF;
      }
      await _runPublicRelayE2E(data, 'public_payload.bin');
    },
    timeout: const Timeout(Duration(seconds: 90)),
    skip: Platform.environment['CRYPTDROP_NET_TEST'] == '1'
        ? false
        : '需联网访问公共中继，设 CRYPTDROP_NET_TEST=1 后运行',
  );

  test('E2E 口令不一致时接收方明确失败并提示（不再静默卡住）', () async {
    final data = Uint8List(4096);
    for (var i = 0; i < data.length; i++) {
      data[i] = i & 0xFF;
    }
    await _runE2E(
      CdKeyMode.password,
      data,
      'mismatch.bin',
      receiverPassword: 'DifferentPassword!2026',
      expectFailure: true,
    );
  }, timeout: const Timeout(Duration(seconds: 30)));
}
