import 'package:cryptdrop/core/protocol.dart';
import 'package:cryptdrop/transport/transfer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CdUtil.safeFileName', () {
    test('strips path traversal and separators', () {
      expect(CdUtil.safeFileName('../../etc/passwd'), '.._.._etc_passwd');
      expect(CdUtil.safeFileName(r'..\..\windows\system32\evil.exe'), '.._.._windows_system32_evil.exe');
      expect(CdUtil.safeFileName('a/b/c.txt'), 'a_b_c.txt');
      expect(CdUtil.safeFileName('C:\\Users\\x\\doc.pdf'), 'C__Users_x_doc.pdf');
      for (final bad in ['../../x', r'..\x', 'a/b', 'a\\b', 'a:b', 'a*b', 'a?b', 'a"b', 'a<b', 'a>b', 'a|b']) {
        final out = CdUtil.safeFileName(bad);
        expect(out.contains('/'), isFalse, reason: bad);
        expect(out.contains('\\'), isFalse, reason: bad);
      }
    });

    test('falls back for empty, dot and dot-dot names', () {
      expect(CdUtil.safeFileName(null), 'file.bin');
      expect(CdUtil.safeFileName(''), 'file.bin');
      expect(CdUtil.safeFileName('.'), 'file.bin');
      expect(CdUtil.safeFileName('..'), 'file.bin');
      expect(CdUtil.safeFileName('   '), 'file.bin');
      expect(CdUtil.safeFileName('...'), 'file.bin');
    });

    test('strips trailing dots/spaces and control characters', () {
      expect(CdUtil.safeFileName('report.pdf...'), 'report.pdf');
      expect(CdUtil.safeFileName('report.pdf   '), 'report.pdf');
      expect(CdUtil.safeFileName('evil\u0000\u001Fname.txt'), 'evil__name.txt');
      expect(CdUtil.safeFileName('  spaced  name.txt  '), 'spaced name.txt');
    });

    test('avoids Windows reserved device names', () {
      for (final n in ['CON', 'con.txt', 'PRN', 'AUX', 'NUL', 'COM1', 'LPT9.log']) {
        final out = CdUtil.safeFileName(n);
        expect(out.startsWith('_'), isTrue, reason: n);
      }
      expect(CdUtil.safeFileName('console.txt'), 'console.txt'); // 只拦完全同名的保留设备
    });

    test('keeps unicode names and truncates overlong names with extension', () {
      expect(CdUtil.safeFileName('报告 2026-12-25.pdf'), '报告 2026-12-25.pdf');
      final long = '${'a' * 300}.txt';
      final out = CdUtil.safeFileName(long);
      expect(out.length, lessThanOrEqualTo(120));
      expect(out.endsWith('.txt'), isTrue);
    });
  });

  group('CdTransfer.isValidOffer', () {
    final goodSha = 'a' * 64;
    test('accepts consistent offers (including empty file)', () {
      expect(CdTransfer.isValidOffer({'k': 'offer', 'name': 'a.bin', 'size': 200 * 1024, 'sha256': goodSha, 'chunks': 4}), isTrue);
      expect(CdTransfer.isValidOffer({'k': 'offer', 'name': 'a.bin', 'size': 64000, 'sha256': goodSha, 'chunks': 1}), isTrue);
      expect(CdTransfer.isValidOffer({'k': 'offer', 'name': 'a.bin', 'size': 64001, 'sha256': goodSha, 'chunks': 2}), isTrue);
      expect(CdTransfer.isValidOffer({'k': 'offer', 'name': 'e.bin', 'size': 0, 'sha256': goodSha, 'chunks': 0}), isTrue);
    });

    test('rejects malformed offers', () {
      final base = <String, dynamic>{'k': 'offer', 'name': 'a.bin', 'size': 64001, 'sha256': goodSha, 'chunks': 2};
      expect(CdTransfer.isValidOffer({...base, 'chunks': 1}), isFalse, reason: '分片数与大小不符');
      expect(CdTransfer.isValidOffer({...base, 'chunks': 3}), isFalse);
      expect(CdTransfer.isValidOffer({...base, 'size': -1, 'chunks': 0}), isFalse);
      expect(CdTransfer.isValidOffer({...base, 'size': '64001'}), isFalse);
      expect(CdTransfer.isValidOffer({...base, 'chunks': '2'}), isFalse);
      expect(CdTransfer.isValidOffer({...base, 'sha256': 'xyz'}), isFalse);
      expect(CdTransfer.isValidOffer({...base, 'sha256': 'a' * 63}), isFalse);
      expect(CdTransfer.isValidOffer({...base, 'sha256': null}), isFalse);
      expect(CdTransfer.isValidOffer({'k': 'offer'}), isFalse);
    });
  });

  group('CdUtil formatting', () {
    test('prettySize / prettySpeed / prettyDuration', () {
      expect(CdUtil.prettySize(512), '512 B');
      expect(CdUtil.prettySize(2048), '2.0 KB');
      expect(CdUtil.prettySize(5 * 1024 * 1024), '5.0 MB');
      expect(CdUtil.prettySpeed(0), '--');
      expect(CdUtil.prettySpeed(2 * 1024 * 1024), '2.0 MB/s');
      expect(CdUtil.prettyDuration(0), '0s');
      expect(CdUtil.prettyDuration(42), '42s');
      expect(CdUtil.prettyDuration(125), '2m05s');
      expect(CdUtil.prettyDuration(3720), '1h02m');
    });
  });
}
