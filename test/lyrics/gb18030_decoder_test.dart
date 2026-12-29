import 'dart:io';

import 'package:bragimint/services/lyrics/kuwo_lrcx_decryptor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'decodeGb18030 decodes GBK and four-byte GB18030 sequences',
    () {
      final decoded = KuwoLrcxDecryptor.decodeGb18030(const [
        0xD6, 0xD0, 0xCE, 0xC4, // 中文
        0x81, 0x30, 0x81, 0x30, // U+0080 (four-byte form)
      ], allowMalformed: false);
      expect(decoded, '中文\u0080');
    },
    skip: Platform.isWindows || Platform.isLinux ? false : 'unsupported OS',
  );

  test(
    'decodeGb18030 rejects invalid sequences',
    () {
      expect(
        KuwoLrcxDecryptor.decodeGb18030(const [
          0xFF,
          0xFF,
        ], allowMalformed: false),
        isNull,
      );
      expect(
        KuwoLrcxDecryptor.decodeGb18030(const [
          0xFF,
          0xC4,
          0xE3,
          0xBA,
          0xC3,
        ], allowMalformed: false),
        isNull,
      );
    },
    skip: Platform.isWindows || Platform.isLinux ? false : 'unsupported OS',
  );

  test(
    'decodeGb18030 replaces malformed bytes when allowMalformed is true',
    () {
      final replacement = Platform.isLinux ? '\uFFFD' : '?';
      expect(
        KuwoLrcxDecryptor.decodeGb18030(const [
          0xFF,
          0xC4, 0xE3, 0xBA, 0xC3, // 你好
        ], allowMalformed: true),
        '$replacement你好',
      );
      expect(
        KuwoLrcxDecryptor.decodeGb18030(const [0xC4], allowMalformed: true),
        replacement,
      );
    },
    skip: Platform.isWindows || Platform.isLinux ? false : 'unsupported OS',
  );
}
