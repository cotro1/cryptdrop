import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'session.dart';

/// 多 isolate 加密/解密工作池（桌面 / 移动端通用）。
///
/// 大文件传输时，纯 Dart 的 AES-256-GCM 单线程只有 5~7 MB/s，还会阻塞 UI isolate：
/// 发送端按窗口预取文件块后把加密任务并行分给工作 isolate，接收端并行解密后再按序交付。
/// 每个 isolate 只持有本会话的密钥字节，任务与结果都用 [TransferableTypedData] 零拷贝传递。
class CdCryptoPool {
  final List<_CryptoWorker> _workers;
  bool _disposed = false;
  int _nextIndex = 0;

  CdCryptoPool._(this._workers);

  int get workerCount => _workers.length;

  static int defaultWorkerCount() {
    final cores = math.max(1, Platform.numberOfProcessors);
    if (cores <= 2) return 1;
    if (cores == 3) return 2;
    if (cores == 4) return 3;
    if (cores <= 8) return 4;
    return 6;
  }

  /// 启动工作池；单个 worker 启动失败会自动跳过，全部失败返回 null（调用方回退到主 isolate 加密）。
  static Future<CdCryptoPool?> trySpawn(CdCryptoSession session, {int? workers}) async {
    final n = workers ?? defaultWorkerCount();
    if (n <= 0) return null;
    final keyBytes = session.exportKeyBytesForPool();
    final noncePrefix = session.exportNoncePrefixForPool();
    final sessionId = Uint8List.fromList(session.sessionId);
    final started = <_CryptoWorker>[];
    for (var i = 0; i < n; i++) {
      try {
        final w = await _CryptoWorker.spawn(keyBytes, noncePrefix, sessionId);
        if (w != null) started.add(w);
      } catch (_) {
        // 某些受限环境可能禁止 isolate；能起几个算几个
      }
    }
    if (started.isEmpty) return null;
    return CdCryptoPool._(started);
  }

  Future<Uint8List> encrypt({
    required int type,
    required int seq,
    required int flags,
    required Uint8List plaintext,
  }) {
    return _submit(0, type, seq, flags, plaintext);
  }

  Future<Uint8List> decrypt({
    required int type,
    required int seq,
    required int flags,
    required Uint8List ciphertext,
  }) {
    return _submit(1, type, seq, flags, ciphertext);
  }

  Future<Uint8List> _submit(int op, int type, int seq, int flags, Uint8List input) {
    if (_disposed || _workers.isEmpty) {
      return Future.error(StateError('加密工作池已关闭'));
    }
    final worker = _workers[_nextIndex];
    _nextIndex = (_nextIndex + 1) % _workers.length;
    return worker.submit(op, type, seq, flags, input);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final w in _workers) {
      w.dispose();
    }
    _workers.clear();
  }
}

class _CryptoWorker {
  final ReceivePort _rx;
  final Completer<SendPort?> _ready = Completer<SendPort?>();
  final Map<int, Completer<Uint8List>> _pending = {};
  SendPort? _tx;
  Isolate? _isolate;
  int _nextJobId = 0;
  bool _disposed = false;

  _CryptoWorker._(this._rx) {
    _rx.listen(_onMessage, onError: (_) {}, onDone: _onDone);
  }

  static Future<_CryptoWorker?> spawn(Uint8List keyBytes, Uint8List noncePrefix, Uint8List sessionId) async {
    final rx = ReceivePort();
    final worker = _CryptoWorker._(rx);
    try {
      final isolate = await Isolate.spawn<_WorkerInit>(
        _cryptoWorkerMain,
        _WorkerInit(rx.sendPort, keyBytes, noncePrefix, sessionId),
      );
      worker._isolate = isolate;
    } catch (_) {
      rx.close();
      return null;
    }
    SendPort? tx;
    try {
      tx = await worker._ready.future.timeout(const Duration(seconds: 4));
    } catch (_) {
      tx = null;
    }
    if (tx == null) {
      worker.dispose();
      return null;
    }
    worker._tx = tx;
    return worker;
  }

  void _onMessage(dynamic msg) {
    if (!_ready.isCompleted) {
      _ready.complete(msg is SendPort ? msg : null);
      return;
    }
    if (msg is! List || msg.length < 3) return;
    final id = msg[0] as int;
    final error = msg[1] as String?;
    final payload = msg[2] as TransferableTypedData?;
    final completer = _pending.remove(id);
    if (completer == null) return;
    if (error != null) {
      completer.completeError(StateError('加密工作线程错误: $error'));
    } else if (payload == null) {
      completer.completeError(StateError('加密工作线程返回空结果'));
    } else {
      completer.complete(payload.materialize().asUint8List());
    }
  }

  void _onDone() {
    if (!_ready.isCompleted) _ready.complete(null);
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError('加密工作线程已退出'));
    }
    _pending.clear();
  }

  Future<Uint8List> submit(int op, int type, int seq, int flags, Uint8List input) {
    if (_disposed) return Future.error(StateError('加密工作线程已关闭'));
    final tx = _tx;
    if (tx == null) return Future.error(StateError('加密工作线程尚未就绪'));
    final id = _nextJobId++;
    final completer = Completer<Uint8List>();
    _pending[id] = completer;
    final data = TransferableTypedData.fromList([input]);
    tx.send(<Object?>[id, op, type, seq, flags, data]);
    return completer.future;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError('加密工作线程已关闭'));
    }
    _pending.clear();
    if (!_ready.isCompleted) _ready.complete(null);
    _rx.close();
    _isolate?.kill(priority: Isolate.immediate);
  }
}

class _WorkerInit {
  final SendPort replyTo;
  final Uint8List keyBytes;
  final Uint8List noncePrefix;
  final Uint8List sessionId;
  _WorkerInit(this.replyTo, this.keyBytes, this.noncePrefix, this.sessionId);
}

void _cryptoWorkerMain(_WorkerInit init) {
  final rx = ReceivePort();
  init.replyTo.send(rx.sendPort);
  final keyBytes = init.keyBytes;
  final noncePrefix = init.noncePrefix;
  final sessionId = init.sessionId;
  rx.listen((msg) async {
    if (msg is! List) return;
    final id = msg[0] as int;
    final op = msg[1] as int;
    final type = msg[2] as int;
    final seq = msg[3] as int;
    final flags = msg[4] as int;
    final data = msg[5] as TransferableTypedData;
    try {
      final input = data.materialize().asUint8List();
      final Uint8List out;
      if (op == 0) {
        out = await cdAesGcmSeal(
          keyBytes: keyBytes,
          noncePrefix: noncePrefix,
          sessionId: sessionId,
          type: type,
          seq: seq,
          flags: flags,
          plaintext: input,
        );
      } else {
        out = await cdAesGcmOpen(
          keyBytes: keyBytes,
          noncePrefix: noncePrefix,
          sessionId: sessionId,
          type: type,
          seq: seq,
          flags: flags,
          ciphertext: input,
        );
      }
      init.replyTo.send(<Object?>[id, null, TransferableTypedData.fromList([out])]);
    } catch (e) {
      init.replyTo.send(<Object?>[id, '$e', null]);
    }
  });
}
