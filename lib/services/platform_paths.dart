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

  /// Whether [exeDir] is a read-only/system install location.
  static bool isSystemLocation(
    String exeDir, {
    required bool isLinux,
    Map<String, String>? environment,
  }) {
    final lower = exeDir.toLowerCase();
    if (lower.contains(AppConstants.programFilesPath) ||
        lower.contains(AppConstants.windowsAppsPath)) {
      return true;
    }
    if (!isLinux) return false;
    final normalized = exeDir.replaceAll(r'\', '/');
    if (AppConstants.linuxSystemPathPrefixes.any(normalized.startsWith)) {
      return true;
    }
    final appDir = (environment ?? Platform.environment)['APPDIR'];
    return appDir != null &&
        appDir.isNotEmpty &&
        (normalized == appDir || p.posix.isWithin(appDir, normalized));
  }
}
