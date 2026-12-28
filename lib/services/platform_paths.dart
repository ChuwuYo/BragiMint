import 'dart:io';

import 'package:path/path.dart' as p;

import '../constants.dart';

/// Platform-aware path helpers shared by services (symlink-safe executable
/// directory, XDG base directories, read-only install detection).
class PlatformPaths {
  const PlatformPaths._();

  /// Directory containing the real executable, following symbolic links
  /// (e.g. `/usr/bin/bragimint -> /opt/bragimint/bragimint`).
  static String executableDir({String? executable}) {
    final exe = executable ?? Platform.resolvedExecutable;
    try {
      return File(File(exe).resolveSymbolicLinksSync()).parent.path;
    } on FileSystemException {
      return File(exe).parent.path;
    }
  }

  /// Resolves an XDG base directory: [envVar] when absolute, otherwise
  /// `$HOME/<homeSubdir>`. Returns `null` when neither is available.
  static String? xdgDir(
    String envVar,
    String homeSubdir, {
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    final explicit = env[envVar];
    if (explicit != null && p.isAbsolute(explicit)) return explicit;
    final home = env['HOME'];
    if (home == null || home.isEmpty) return null;
    return p.join(home, homeSubdir);
  }

  /// Resolves the Windows per-user app data directory (`%LOCALAPPDATA%` with
  /// `%APPDATA%` fallback), or `null` when neither is set.
  static String? windowsUserDataDir({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final localAppData = env['LOCALAPPDATA'];
    if (localAppData != null && localAppData.isNotEmpty) return localAppData;
    final appData = env['APPDATA'];
    if (appData != null && appData.isNotEmpty) return appData;
    return null;
  }

  /// Whether [exeDir] is a read-only or installed application location (e.g.
  /// Windows `Program Files`, `WindowsApps`, `%LOCALAPPDATA%\Programs`, or a
  /// custom Inno Setup directory containing `unins000.exe`; Linux system
  /// prefixes and AppImage mounts).
  static bool isSystemLocation(
    String exeDir, {
    required bool isLinux,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    if (!isLinux) {
      final lower = exeDir.toLowerCase();
      if (lower.contains(AppConstants.programFilesPath) ||
          lower.contains(AppConstants.windowsAppsPath)) {
        return true;
      }
      final normalizedWin = p.windows
          .normalize(exeDir.replaceAll('/', r'\'))
          .toLowerCase();
      final localAppData = env['LOCALAPPDATA'];
      if (localAppData != null && localAppData.isNotEmpty) {
        final localPrograms = p.windows
            .normalize(
              p.windows.join(
                localAppData.replaceAll('/', r'\'),
                AppConstants.windowsProgramsFolder,
              ),
            )
            .toLowerCase();
        if (normalizedWin == localPrograms ||
            p.windows.isWithin(localPrograms, normalizedWin)) {
          return true;
        }
      } else if (normalizedWin.contains(
            '${AppConstants.windowsLocalProgramsPath}\\',
          ) ||
          normalizedWin.endsWith(AppConstants.windowsLocalProgramsPath)) {
        return true;
      }
      if (File(
        p.join(exeDir, AppConstants.windowsUninstallerFileName),
      ).existsSync()) {
        return true;
      }
      return false;
    }
    final normalized = exeDir.replaceAll(r'\', '/');
    if (AppConstants.linuxSystemPathPrefixes.any(normalized.startsWith)) {
      return true;
    }
    final appDir = env['APPDIR'];
    return appDir != null &&
        appDir.isNotEmpty &&
        (normalized == appDir || p.posix.isWithin(appDir, normalized));
  }
}
