import 'dart:io';

import 'package:bragimint/services/configs_service.dart';
import 'package:bragimint/services/platform_paths.dart';
import 'package:bragimint/services/system_font_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('PlatformPaths', () {
    test('userConfigPath follows XDG on Linux', () {
      String path(Map<String, String> env) => AppConfigsStore.userConfigPath(
        'BragiMint',
        's.json',
        environment: env,
        isLinux: true,
      );
      expect(
        path({'XDG_CONFIG_HOME': '/x/cfg'}),
        p.join('/x/cfg', 'BragiMint', 's.json'),
      );
      expect(
        path({'HOME': '/home/u'}),
        p.join('/home/u', '.config', 'BragiMint', 's.json'),
      );
    });

    test('userConfigPath uses LOCALAPPDATA off Linux', () {
      expect(
        AppConfigsStore.userConfigPath(
          'BragiMint',
          's.json',
          environment: {'LOCALAPPDATA': r'C:\L'},
          isLinux: false,
        ),
        p.join(r'C:\L', 'BragiMint', 's.json'),
      );
    });

    test('isSystemLocation detects Linux read-only installs', () {
      bool sys(String d, [Map<String, String> env = const {}]) =>
          PlatformPaths.isSystemLocation(d, isLinux: true, environment: env);
      expect(sys('/opt/bragimint'), isTrue);
      expect(sys('/usr/bin'), isTrue);
      expect(sys('/tmp/.mount_BragiMabc'), isTrue);
      expect(sys('/home/u/BragiMint'), isFalse);
      expect(sys('/home/u/app', {'APPDIR': '/home/u/app'}), isTrue);
    });

    test('executableDir resolves symlinks', () {
      final dir = Directory.systemTemp.createTempSync('exe_dir_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final realDir = Directory(p.join(dir.path, 'real'))..createSync();
      final target = File(p.join(realDir.path, 'app'))..writeAsStringSync('x');
      final link = Link(p.join(dir.path, 'link'));
      try {
        link.createSync(target.path);
      } on FileSystemException {
        return; // symlink creation not permitted on this host
      }
      expect(
        PlatformPaths.executableDir(executable: link.path),
        File(target.path).resolveSymbolicLinksSync().isEmpty
            ? realDir.path
            : File(File(target.path).resolveSymbolicLinksSync()).parent.path,
      );
    });
  });

  group('SystemFontService Linux', () {
    test('parseFamilies splits comma-separated fc-list aliases', () {
      expect(
        SystemFontService.parseFamilies(
          'Noto Sans CJK SC,Noto Sans CJK SC Regular\nDejaVu Sans\n\n',
          splitCommas: true,
        ),
        ['DejaVu Sans', 'Noto Sans CJK SC', 'Noto Sans CJK SC Regular'],
      );
    });
  });
}
