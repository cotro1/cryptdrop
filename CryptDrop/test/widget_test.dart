import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:cryptdrop/core/protocol.dart';
import 'package:cryptdrop/core/x25519.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('X25519 RFC 7748 test vector', () {
    Uint8List h(String s) => Uint8List.fromList(hex.decode(s));
    final alicePrivate = h('77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a');
    final alicePublic = h('8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a');
    final bobPrivate = h('5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb');
    final bobPublic = h('de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f');
    final shared = h('4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742');

    final clampedAlice = X25519.clampPrivate(alicePrivate);
    expect(X25519.publicKey(clampedAlice), alicePublic);
    expect(X25519.exchange(X25519.clampPrivate(bobPrivate), alicePublic), shared);
    expect(X25519.exchange(clampedAlice, bobPublic), shared);
  });

  test('packet round trip and AAD', () {
    final sid = Uint8List.fromList(List.generate(8, (i) => i + 1));
    final pkt = CdPacket(
      type: CdProto.typeData,
      sessionId: sid,
      seq: 12345,
      flags: CdProto.flagNeedAck,
      payload: Uint8List.fromList([1, 2, 3, 4]),
    );
    final decoded = CdPacket.tryDecode(pkt.encode());
    expect(decoded, isNotNull);
    expect(decoded!.type, CdProto.typeData);
    expect(decoded.seq, 12345);
    expect(decoded.flags, CdProto.flagNeedAck);
    expect(decoded.payload, [1, 2, 3, 4]);
    expect(decoded.aad().length, 14);
  });
}
