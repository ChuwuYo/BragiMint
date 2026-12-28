import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bragimint/services/system_proxy_resolver.dart';

void main() {
  group('SystemProxyConfig.parseWindowsRegQuery', () {
    test('parses enabled single proxy and bypass patterns', () {
      const output = r'''
HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Internet Settings
    ProxyEnable    REG_DWORD    0x1
    ProxyOverride    REG_SZ    localhost;*.local;127.*;*zhihu.com;<local>
    ProxyServer    REG_SZ    127.0.0.1:7890
''';
      final config = SystemProxyConfig.parseWindowsRegQuery(output);
      expect(config.enabled, isTrue);
      expect(
        config.findProxy(
          Uri.parse('https://api.github.com/repos/a/b'),
          environment: const {},
        ),
        'PROXY 127.0.0.1:7890',
      );
      expect(
        config.findProxy(
          Uri.parse('http://localhost:8080'),
          environment: const {},
        ),
        'DIRECT',
      );
      expect(
        config.findProxy(
          Uri.parse('https://intranet/path'),
          environment: const {},
        ),
        'DIRECT',
      );
      expect(
        config.findProxy(
          Uri.parse('https://app.local/status'),
          environment: const {},
        ),
        'DIRECT',
      );
      expect(
        config.findProxy(
          Uri.parse('https://127.0.0.1:9000'),
          environment: const {},
        ),
        'DIRECT',
      );
      expect(
        config.findProxy(
          Uri.parse('https://www.zhihu.com/question'),
          environment: const {},
        ),
        'DIRECT',
      );
    });

    test('returns direct when ProxyEnable is 0 (e.g. TUN-only mode)', () {
      const output = r'''
    ProxyEnable    REG_DWORD    0x0
    ProxyServer    REG_SZ    127.0.0.1:7890
''';
      final config = SystemProxyConfig.parseWindowsRegQuery(output);
      expect(config.enabled, isFalse);
      expect(
        config.findProxy(
          Uri.parse('https://api.github.com'),
          environment: const {},
        ),
        'DIRECT',
      );
    });

    test(
      'parses scheme-specific entries, skips socks, and strips http:// prefix',
      () {
        const output = r'''
    ProxyEnable    REG_DWORD    1
    ProxyServer    REG_SZ    http=http://127.0.0.1:7890;https=127.0.0.1:7891;socks=127.0.0.1:7892
''';
        final config = SystemProxyConfig.parseWindowsRegQuery(output);
        expect(
          config.findProxy(
            Uri.parse('http://example.com'),
            environment: const {},
          ),
          'PROXY 127.0.0.1:7890',
        );
        expect(
          config.findProxy(
            Uri.parse('https://api.github.com'),
            environment: const {},
          ),
          'PROXY 127.0.0.1:7891',
        );

        const socksOnly = r'''
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    socks=127.0.0.1:1080
''';
        expect(
          SystemProxyConfig.parseWindowsRegQuery(socksOnly).enabled,
          isFalse,
        );
      },
    );

    test('accepts IPv6 endpoints and rejects malformed or unsafe values', () {
      const ipv6 = r'''
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    [::1]:7890
''';
      expect(
        SystemProxyConfig.parseWindowsRegQuery(
          ipv6,
        ).findProxy(Uri.parse('https://github.com'), environment: const {}),
        'PROXY [::1]:7890',
      );

      for (final bad in [
        '127.0.0.1:99999',
        '127.0.0.1:0',
        '127.0.0.1:7890; DIRECT',
        '127.0.0.1:7890/evil',
        '[::1:7890',
        'not-a-proxy',
      ]) {
        final out =
            '''
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    $bad
''';
        expect(
          SystemProxyConfig.parseWindowsRegQuery(out).enabled,
          isFalse,
          reason: 'Expected "$bad" to be rejected',
        );
      }
    });

    test(
      'explicit environment proxy takes precedence over registry snapshot',
      () {
        const output = r'''
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    127.0.0.1:7890
''';
        final config = SystemProxyConfig.parseWindowsRegQuery(output);
        expect(
          config.findProxy(
            Uri.parse('https://api.github.com'),
            environment: const {'HTTPS_PROXY': 'http://127.0.0.1:9999'},
          ),
          'PROXY 127.0.0.1:9999',
        );
      },
    );

    test('ALL_PROXY alone does not mask Windows registry proxy', () {
      const output = r'''
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    127.0.0.1:7890
''';
      final config = SystemProxyConfig.parseWindowsRegQuery(output);
      expect(
        config.findProxy(
          Uri.parse('https://api.github.com'),
          environment: const {'ALL_PROXY': 'socks5://127.0.0.1:1080'},
        ),
        'PROXY 127.0.0.1:7890',
      );
      expect(
        config.findProxy(
          Uri.parse('https://api.github.com'),
          environment: const {'all_proxy': 'socks5://127.0.0.1:1080'},
        ),
        'PROXY 127.0.0.1:7890',
      );
    });
  });

  group('SystemProxyResolver', () {
    test(
      'refreshes dynamically on Windows and falls back to DIRECT on error',
      () async {
        var callCount = 0;
        final resolver = SystemProxyResolver(
          isWindows: true,
          environment: const {},
          runProcess: (_, _) async {
            callCount++;
            if (callCount == 1) {
              return ProcessResult(0, 0, '''
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    127.0.0.1:7890
''', '');
            }
            if (callCount == 2) {
              return ProcessResult(
                0,
                0,
                '    ProxyEnable    REG_DWORD    0x0\n',
                '',
              );
            }
            return ProcessResult(0, 1, '', 'registry error');
          },
        );

        final uri = Uri.parse('https://api.github.com');
        expect(resolver.findProxy(uri), 'DIRECT');

        await resolver.refresh();
        expect(resolver.findProxy(uri), 'PROXY 127.0.0.1:7890');

        await resolver.refresh();
        expect(resolver.findProxy(uri), 'DIRECT');

        await resolver.refresh();
        expect(resolver.findProxy(uri), 'DIRECT');

        final client = resolver.createHttpClient();
        client.close();
      },
    );

    test('skips reg query on non-Windows platforms', () async {
      var invoked = false;
      final resolver = SystemProxyResolver(
        isWindows: false,
        environment: const {},
        runProcess: (_, _) async {
          invoked = true;
          return ProcessResult(0, 0, '', '');
        },
      );
      await resolver.refresh();
      expect(invoked, isFalse);
      expect(resolver.findProxy(Uri.parse('https://github.com')), 'DIRECT');
    });

    test('falls back to DIRECT when reg query times out', () async {
      final resolver = SystemProxyResolver(
        isWindows: true,
        environment: const {},
        queryTimeout: const Duration(milliseconds: 20),
        runProcess: (_, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return ProcessResult(0, 0, '''
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    127.0.0.1:7890
''', '');
        },
      );

      await resolver.refresh();
      expect(resolver.findProxy(Uri.parse('https://api.github.com')), 'DIRECT');
    });
  });
}
