import 'dart:io';

import 'package:path/path.dart' as p;

/// Shared OS shell helpers for opening URLs and revealing files/directories.
abstract final class PlatformLauncher {
  /// Opens an `http` or `https` URL in the user's default browser.
  static Future<bool> openExternalUrl(
    Uri uri, {
    bool? isWindows,
    bool? isMacOS,
    Future<ProcessResult> Function(String executable, List<String> arguments)?
    runProcess,
  }) async {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    try {
      final exec = runProcess ?? Process.run;
      final ProcessResult result;
      if (isWindows ?? Platform.isWindows) {
        final raw = uri.toString();
        if (raw.contains('\r') ||
            raw.contains('\n') ||
            raw.contains('\u0000')) {
          return false;
        }
        result = await exec('rundll32', ['url.dll,FileProtocolHandler', raw]);
      } else if (isMacOS ?? Platform.isMacOS) {
        result = await exec('open', [uri.toString()]);
      } else {
        result = await exec('xdg-open', [uri.toString()]);
      }
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  /// Opens [targetPath] in the OS file manager, optionally selecting the file.
  static Future<bool> openInFileManager(
    String targetPath, {
    bool selectFile = false,
  }) async {
    try {
      if (Platform.isWindows) {
        final normalized = p.windows.normalize(targetPath);
        final args = selectFile ? ['/select,', normalized] : [normalized];
        final result = await Process.run('explorer', args);
        // Explorer commonly returns exit code 1 even on success.
        return result.exitCode == 0 || result.exitCode == 1;
      }
      if (Platform.isMacOS) {
        final args = selectFile ? ['-R', targetPath] : [targetPath];
        final result = await Process.run('open', args);
        return result.exitCode == 0;
      }
      final dirPath = selectFile ? p.dirname(targetPath) : targetPath;
      final result = await Process.run('xdg-open', [dirPath]);
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }
}
