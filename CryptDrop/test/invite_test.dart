import 'package:cryptdrop/core/invite.dart';
import 'package:cryptdrop/core/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CdUtil.normalizeServerUrl', () {
    test('adds ws:// when scheme omitted and strips trailing slashes', () {
      expect(CdUtil.normalizeServerUrl('192.168.1.10:8787/'), 'ws://192.168.1.10:8787');
      expect(CdUtil.normalizeServerUrl('  example.com '), 'ws://example.com');
    });

    test('maps http(s) to ws(s) and keeps paths', () {
      expect(CdUtil.normalizeServerUrl('https://signal.example.com'), 'wss://signal.example.com');
      expect(CdUtil.normalizeServerUrl('http://1.2.3.4:8787/signaling'), 'ws://1.2.3.4:8787/signaling');
    });

    test('rejects empty/garbage input', () {
      expect(CdUtil.normalizeServerUrl(''), '');
      expect(CdUtil.normalizeServerUrl('ws://'), '');
      expect(CdUtil.normalizeServerUrl('ftp://host'), '');
    });
  });

  group('CdInvite', () {
    test('build -> parse roundtrip', () {
      final code = CdInvite.build(room: 'ab12cd', serverUrl: '192.168.0.105:8787');
      expect(code, 'CD1 AB12CD ws://192.168.0.105:8787');
      final inv = CdInvite.tryParse(code);
      expect(inv, isNotNull);
      expect(inv!.room, 'AB12CD');
      expect(inv.serverUrl, 'ws://192.168.0.105:8787');
    });

    test('tolerates chat wrappers, separators, lowercase prefix and newlines', () {
      expect(CdInvite.tryParse('  cd1  8f3k2q   ws://192.168.0.105:8787 '), isNotNull);
      expect(CdInvite.tryParse('CD1|8F3K2Q|192.168.0.105:8787')?.serverUrl, 'ws://192.168.0.105:8787');
      expect(CdInvite.tryParse('“CD1 8F3K2Q ws://192.168.0.105:8787”。')?.room, '8F3K2Q');
      expect(CdInvite.tryParse('CD1\n8F3K2Q\nwss://signal.example.com')?.serverUrl, 'wss://signal.example.com');
      expect(CdInvite.tryParse('CD1 8F3K2Q 192.168.0.105:8787')?.serverUrl, 'ws://192.168.0.105:8787');
    });

    test('rejects wrong prefix, bad room, missing server', () {
      expect(CdInvite.tryParse(''), isNull);
      expect(CdInvite.tryParse('CD9 8F3K2Q ws://192.168.0.105:8787'), isNull);
      expect(CdInvite.tryParse('CD1 ABC ws://192.168.0.105:8787'), isNull);
      expect(CdInvite.tryParse('CD1 8F3K2Q'), isNull);
      expect(CdInvite.tryParse('CD1 8F3K2Q ftp://x'), isNull);
    });

    test('CD2 direct invite roundtrip', () {
      final code = CdInvite.buildDirect(room: 'ab12cd', host: '192.168.0.105', port: 51234);
      expect(code, 'CD2 AB12CD 192.168.0.105:51234');
      final inv = CdInvite.tryParse(code);
      expect(inv, isNotNull);
      expect(inv!.isDirect, isTrue);
      expect(inv.isMqtt, isFalse);
      expect(inv.room, 'AB12CD');
      expect(inv.host, '192.168.0.105');
      expect(inv.port, 51234);
      expect(CdInvite.tryParse('CD2 AB12CD 192.168.0.105 51234')?.port, 51234);
      expect(CdInvite.tryParse('CD2 AB12CD 192.168.0.105:99999'), isNull);
      expect(CdInvite.tryParse('CD2 AB12CD 192.168.0.105'), isNull);
    });

    test('CD3 public-relay invite roundtrip and tolerant parse', () {
      final code = CdInvite.buildMqtt(
        room: '8f3k2q',
        token: '7c1f9a20b3d4e5f6',
        brokerUrl: 'wss://broker.emqx.io:8084/mqtt',
      );
      expect(code, 'CD3 8F3K2Q 7c1f9a20b3d4e5f6 wss://broker.emqx.io:8084/mqtt');
      final inv = CdInvite.tryParse(code);
      expect(inv, isNotNull);
      expect(inv!.isMqtt, isTrue);
      expect(inv.isDirect, isFalse);
      expect(inv.room, '8F3K2Q');
      expect(inv.token, '7c1f9a20b3d4e5f6');
      expect(inv.brokerUrl, 'wss://broker.emqx.io:8084/mqtt');
      expect(inv.serverUrl, 'wss://broker.emqx.io:8084/mqtt');
      expect(
        CdInvite.tryParse('“CD3|8F3K2Q|7c1f9a20b3d4e5f6|broker.emqx.io:8084/mqtt”。')?.brokerUrl,
        'ws://broker.emqx.io:8084/mqtt',
      );
      expect(CdInvite.tryParse('CD3 8F3K2Q nothex wss://broker.emqx.io:8084/mqtt'), isNull);
      expect(CdInvite.tryParse('CD3 8F3K2Q 7c1f9a20b3d4e5f6'), isNull);
      expect(CdInvite.tryParse('CD3 8F3K2Q 7c1f9a20b3d4e5f6 ftp://x'), isNull);
    });
  });
}
