import 'dart:io';
import 'dart:typed_data';

/// RFC 5389 STUN Binding Request / XOR-MAPPED-ADDRESS 解析
class CdStun {
  static const int magicCookie = 0x2112A442;

  static Uint8List buildBindingRequest(Uint8List transactionId) {
    if (transactionId.length != 12) throw ArgumentError('STUN txId must be 12 bytes');
    final out = Uint8List(20);
    out[0] = 0x00;
    out[1] = 0x01; // Binding Request
    out[2] = 0x00;
    out[3] = 0x00; // message length = 0
    out[4] = 0x21;
    out[5] = 0x12;
    out[6] = 0xA4;
    out[7] = 0x42;
    out.setRange(8, 20, transactionId);
    return out;
  }

  static bool isStunResponse(Uint8List data, Uint8List txId) {
    if (data.length < 20) return false;
    // RFC 5389：Binding Success Response 的 message type 为 0x0101
    if (data[0] != 0x01 || data[1] != 0x01) return false;
    if (data[4] != 0x21 || data[5] != 0x12 || data[6] != 0xA4 || data[7] != 0x42) return false;
    for (var i = 0; i < 12; i++) {
      if (data[8 + i] != txId[i]) return false;
    }
    return true;
  }

  /// 返回 {address, port}，解析失败返回 null
  static Map<String, dynamic>? parseMappedAddress(Uint8List data) {
    if (data.length < 20) return null;
    final msgLen = (data[2] << 8) | data[3];
    final end = 20 + msgLen;
    if (end > data.length) return null;
    var offset = 20;
    Map<String, dynamic>? mapped;
    while (offset + 4 <= end) {
      final attrType = (data[offset] << 8) | data[offset + 1];
      final attrLen = (data[offset + 2] << 8) | data[offset + 3];
      final valStart = offset + 4;
      if (valStart + attrLen > end) break;
      if ((attrType == 0x0020 || attrType == 0x0001) && attrLen >= 8) {
        final family = data[valStart + 1];
        if (family == 0x01 && attrLen >= 8) {
          var port = (data[valStart + 2] << 8) | data[valStart + 3];
          final ipBytes = Uint8List.fromList(data.sublist(valStart + 4, valStart + 8));
          if (attrType == 0x0020) {
            port ^= (magicCookie >> 16) & 0xFFFF;
            for (var i = 0; i < 4; i++) {
              ipBytes[i] ^= (magicCookie >> (24 - 8 * i)) & 0xFF;
            }
          }
          final addr = InternetAddress.fromRawAddress(ipBytes);
          mapped = {'address': addr, 'port': port};
          if (attrType == 0x0020) break;
        }
      }
      offset = valStart + ((attrLen + 3) ~/ 4) * 4;
    }
    return mapped;
  }

  static Future<List<String>> localCandidates() async {
    final result = <String>[];
    try {
      for (final iface in await NetworkInterface.list(includeLoopback: false, type: InternetAddressType.IPv4)) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) result.add(addr.address);
        }
      }
    } catch (_) {}
    return result.toSet().toList();
  }
}

class CdEndpoint {
  final InternetAddress address;
  final int port;

  const CdEndpoint(this.address, this.port);

  @override
  String toString() => '${address.address}:$port';

  static CdEndpoint? parse(String s) {
    final idx = s.lastIndexOf(':');
    if (idx <= 0) return null;
    final host = s.substring(0, idx);
    final port = int.tryParse(s.substring(idx + 1));
    if (port == null || port < 1 || port > 65535) return null;
    try {
      return CdEndpoint(InternetAddress(host), port);
    } catch (_) {
      return null;
    }
  }
}
