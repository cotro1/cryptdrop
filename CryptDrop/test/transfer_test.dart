import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptdrop/core/protocol.dart';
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
Future<void> _runE2E(CdKeyMode mode, Uint8List data, String fileName) async {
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
    password: password,
    pskBase32: psk,
    isSender: false,
    saveDir: dstDir.path,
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

    expect(sFinal?.state, CdTransferState.success, reason: 'sender: ${sFinal?.message}');
    expect(rFinal?.state, CdTransferState.success, reason: 'receiver: ${rFinal?.message}');
    expect(savedPath, isNotNull);
    expect(await File(savedPath!).readAsBytes(), data);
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
}
