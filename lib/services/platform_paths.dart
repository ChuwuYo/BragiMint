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

  /// Best-effort lookup of the OS Downloads folder on supported desktop
  /// platforms. On Linux, checks `XDG_DOWNLOAD_DIR`, then parses
  /// `$XDG_CONFIG_HOME/user-dirs.dirs` (defaulting to `~/.config/user-dirs.dirs`),
  /// and finally falls back to `$HOME/Downloads`.
  static String? userDownloadsDirectory({
    bool? isWindows,
    bool? isLinux,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    if (isWindows ?? Platform.isWindows) {
      final profile = env['USERPROFILE'];
      if (profile != null && profile.isNotEmpty) {
        return p.join(profile, 'Downloads');
      }
      return null;
    }
    if (isLinux ?? Platform.isLinux) {
      final explicit = env['XDG_DOWNLOAD_DIR'];
      if (explicit != null && p.isAbsolute(explicit)) return explicit;
      final home = env['HOME'];
      final configHome = xdgDir('XDG_CONFIG_HOME', '.config', environment: env);
      if (configHome != null) {
        final parsed = _parseXdgUserDir(
          File(p.join(configHome, 'user-dirs.dirs')),
          'XDG_DOWNLOAD_DIR',
          home: home,
        );
        if (parsed != null) return parsed;
      }
      if (home == null || home.isEmpty) return null;
      return p.join(home, 'Downloads');
    }
    return null;
  }

  static String? _parseXdgUserDir(File file, String key, {String? home}) {
    final List<String> lines;
    try {
      if (!file.existsSync()) return null;
      lines = file.readAsLinesSync();
    } on FileSystemException {
      return null;
    }
    final prefix = '$key=';
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || !line.startsWith(prefix)) {
        continue;
      }
      var value = line.substring(prefix.length).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      if (home != null && home.isNotEmpty) {
        if (value == r'$HOME' || value == r'${HOME}') {
          value = home;
        } else if (value.startsWith(r'$HOME/')) {
          value = p.join(home, value.substring(r'$HOME/'.length));
        } else if (value.startsWith(r'${HOME}/')) {
          value = p.join(home, value.substring(r'${HOME}/'.length));
        }
      }
      return p.isAbsolute(value) ? value : null;
    }
    return null;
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
