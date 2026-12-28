import 'dart:typed_data';

import 'package:cryptdrop/core/crypto_pool.dart';
import 'package:cryptdrop/core/protocol.dart';
import 'package:cryptdrop/core/session.dart';
import 'package:cryptdrop/transport/udp_link.dart';
import 'package:flutter_test/flutter_test.dart';

Future<(CdCryptoSession, CdCryptoSession)> _pair() async {
  final a = CdLocalParams.create(CdKeyMode.ecdh);
  final b = CdLocalParams.create(CdKeyMode.ecdh);
  final ra = CdRemoteParams(mode: b.mode, salt: b.salt, publicKey: b.publicKey, sessionId: Uint8List(8));
  final rb = CdRemoteParams(mode: a.mode, salt: a.salt, publicKey: a.publicKey, sessionId: Uint8List(8));
  final sa = await CdCryptoSession.derive(local: a, remote: ra, room: 'AAAAAA');
  final sb = await CdCryptoSession.derive(local: b, remote: rb, room: 'AAAAAA');
  return (sa, sb);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('CdCryptoPool matches main-isolate AES-GCM output and round-trips', () async {
    final (sa, sb) = await _pair();
    final pool = await CdCryptoPool.trySpawn(sa, workers: 2);
    expect(pool, isNotNull);
    expect(pool!.workerCount, 2);

    final chunk = Uint8List(64000);
    for (var i = 0; i < chunk.length; i++) {
      chunk[i] = (i * 31 + 7) & 0xFF;
    }
    final header = CdPacket(
      type: CdProto.typeData,
      sessionId: sa.sessionId,
      seq: 42,
      flags: CdProto.flagNeedAck,
      payload: Uint8List(0),
    );
    final fromMain = await sa.encrypt(chunk, header);
    final fromPool = await pool.encrypt(
      type: CdProto.typeData,
      seq: 42,
      flags: CdProto.flagNeedAck,
      plaintext: chunk,
    );
    expect(fromPool, fromMain, reason: '工作池密文必须与主 isolate 完全一致');

    final decryptedByPeer = await sb.decrypt(
      fromPool,
      CdPacket(type: CdProto.typeData, sessionId: sa.sessionId, seq: 42, flags: CdProto.flagNeedAck, payload: Uint8List(0)),
    );
    expect(decryptedByPeer, chunk);

    final peerPool = await CdCryptoPool.trySpawn(sb, workers: 2);
    final byPool = await peerPool!.decrypt(
      type: CdProto.typeData,
      seq: 42,
      flags: CdProto.flagNeedAck,
      ciphertext: fromPool,
    );
    expect(byPool, chunk);

    // 并发任务结果与 seq 一一对应
    final futures = <Future<Uint8List>>[];
    for (var seq = 1; seq <= 12; seq++) {
      final c = Uint8List(1024)..fillRange(0, 1024, seq);
      futures.add(pool.encrypt(type: CdProto.typeData, seq: seq, flags: 1, plaintext: c));
    }
    final results = await Future.wait(futures);
    for (var i = 0; i < results.length; i++) {
      final seq = i + 1;
      final plain = await sb.decrypt(
        results[i],
        CdPacket(type: CdProto.typeData, sessionId: sa.sessionId, seq: seq, flags: 1, payload: Uint8List(0)),
      );
      expect(plain.length, 1024);
      expect(plain[0], seq);
    }
    pool.dispose();
    peerPool.dispose();
  });

  test('CdAck multi-word masks encode/decode and stay legacy compatible', () {
    const ack = CdAck(100, 0x00000002, <int>[0x00000001, 0, 0x80000000]);
    final encoded = ack.encode();
    expect(encoded.length, 20); // 4 字节 cumulative + 4 个字
    final decoded = CdAck.decode(encoded);
    expect(decoded.cumulative, 100);
    expect(decoded.wordCount, 4);
    expect(decoded.wordAt(0), 0x00000002);
    expect(decoded.wordAt(1), 0x00000001);
    expect(decoded.wordAt(2), 0);
    expect(decoded.wordAt(3), 0x80000000);

    // 只有第一个掩码非零时，输出保持旧版 8 字节
    const shortAck = CdAck(7, 0x3, <int>[0, 0, 0]);
    expect(shortAck.encode().length, 8);
    // 旧版 8 字节 ACK 仍能被新代码解析
    final legacy = CdAck.decode(Uint8List.fromList(<int>[0, 0, 0, 9, 0, 0, 0, 1]));
    expect(legacy.cumulative, 9);
    expect(legacy.mask, 1);
    expect(legacy.wordCount, 1);
    expect(legacy.wordAt(2), 0);
  });

  test('CdUdpFragment splits a 64KB packet into MTU-friendly datagrams', () {
    final sessionId = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]);
    final raw = Uint8List(64052);
    for (var i = 0; i < raw.length; i++) {
      raw[i] = (i * 11 + 3) & 0xFF;
    }
    final parts = CdUdpFragment.split(raw, sessionId, 0x01020304);
    expect(parts.length, greaterThan(40));
    expect(parts.length, lessThanOrEqualTo(CdUdpFragment.maxFragments));
    final reassembled = Uint8List(raw.length);
    var offset = 0;
    for (final p in parts) {
      expect(CdUdpFragment.isFragment(p), isTrue);
      expect(p.length, lessThanOrEqualTo(CdUdpFragment.headerLength + CdUdpFragment.maxDataSize));
      // 头部字段正确
      expect(p.sublist(4, 12), sessionId);
      final fragId = (p[12] << 24) | (p[13] << 16) | (p[14] << 8) | p[15];
      expect(fragId, 0x01020304);
      final idx = (p[16] << 8) | p[17];
      final count = (p[18] << 8) | p[19];
      expect(count, parts.length);
      final data = p.sublist(CdUdpFragment.headerLength);
      reassembled.setRange(offset, offset + data.length, data);
      offset += data.length;
      // 分片序号从 0 递增
      expect(idx, parts.indexOf(p));
    }
    expect(offset, raw.length);
    expect(reassembled, raw);

    // 小包不拆分
    final small = Uint8List.fromList(<int>[1, 2, 3]);
    final smallParts = CdUdpFragment.split(small, sessionId, 1);
    expect(smallParts.length, 1);
    expect(identical(smallParts.first, small), isTrue);
  });
}
