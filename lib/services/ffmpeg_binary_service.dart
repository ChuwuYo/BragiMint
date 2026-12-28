import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../constants.dart';
import 'platform_paths.dart';
import 'process_utils.dart';

enum FfmpegBinarySource { custom, bundled, systemPath }

enum FfmpegBinaryErrorKind {
  missing,
  customFfmpegInvalid,
  customFfprobeInvalid,
}

class FfmpegToolStatus {
  final String? path;
  final FfmpegBinarySource? source;
  final bool isInvalid;

  const FfmpegToolStatus.found(this.path, this.source) : isInvalid = false;

  const FfmpegToolStatus.invalid(this.path) : source = null, isInvalid = true;

  const FfmpegToolStatus.missing()
    : path = null,
      source = null,
      isInvalid = false;

  bool get isFound => path != null && !isInvalid;
}

class FfmpegBinaryPaths {
  final String ffmpegPath;
  final String ffprobePath;
  final FfmpegBinarySource ffmpegSource;
  final FfmpegBinarySource ffprobeSource;

  const FfmpegBinaryPaths({
    required this.ffmpegPath,
    required this.ffprobePath,
    this.ffmpegSource = FfmpegBinarySource.bundled,
    this.ffprobeSource = FfmpegBinarySource.bundled,
  });
}

class FfmpegBinaryResolution {
  final FfmpegBinaryPaths? paths;
  final FfmpegBinaryErrorKind? errorKind;
  final String? errorPath;
  final FfmpegToolStatus? ffmpegStatus;
  final FfmpegToolStatus? ffprobeStatus;

  const FfmpegBinaryResolution.found(
    FfmpegBinaryPaths this.paths, {
    this.ffmpegStatus,
    this.ffprobeStatus,
  }) : errorKind = null,
       errorPath = null;

  const FfmpegBinaryResolution.error(
    FfmpegBinaryErrorKind this.errorKind, {
    this.errorPath,
    this.ffmpegStatus,
    this.ffprobeStatus,
  }) : paths = null;

  bool get isFound => paths != null;

  FfmpegToolStatus get effectiveFfmpegStatus =>
      ffmpegStatus ??
      (paths != null
          ? FfmpegToolStatus.found(paths!.ffmpegPath, paths!.ffmpegSource)
          : errorKind == FfmpegBinaryErrorKind.customFfmpegInvalid
          ? FfmpegToolStatus.invalid(errorPath)
          : const FfmpegToolStatus.missing());

  FfmpegToolStatus get effectiveFfprobeStatus =>
      ffprobeStatus ??
      (paths != null
          ? FfmpegToolStatus.found(paths!.ffprobePath, paths!.ffprobeSource)
          : errorKind == FfmpegBinaryErrorKind.customFfprobeInvalid
          ? FfmpegToolStatus.invalid(errorPath)
          : const FfmpegToolStatus.missing());

  String? get errorMessage => switch (errorKind) {
    null => null,
    FfmpegBinaryErrorKind.missing => AppConstants.transcodeSkipBinaryMissing,
    FfmpegBinaryErrorKind.customFfmpegInvalid =>
      AppConstants.transcodeCustomFfmpegInvalid,
    FfmpegBinaryErrorKind.customFfprobeInvalid =>
      AppConstants.transcodeCustomFfprobeInvalid,
  };
}

class FfmpegBinaryService {
  const FfmpegBinaryService({
    @visibleForTesting List<String>? candidateDirectories,
  }) : _candidateDirectoriesOverride = candidateDirectories;

  final List<String>? _candidateDirectoriesOverride;

  static String executableName(String baseName) =>
      AppConstants.executableNameFor(baseName, isWindows: Platform.isWindows);

  static String platformDirectoryName() {
    if (Platform.isWindows) return AppConstants.bundledWindowsDirectory;
    if (Platform.isMacOS) return AppConstants.bundledMacosDirectory;
    return AppConstants.bundledLinuxDirectory;
  }

  static String? normalizeOptionalPath(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Future<bool> _isExistingFile(String path) async =>
      (await FileSystemEntity.type(path)) == FileSystemEntityType.file;

  /// Resolves both `ffmpeg` and `ffprobe` without custom path overrides.
  Future<FfmpegBinaryPaths?> resolve() async => (await resolveDetailed()).paths;

  /// Resolves both `ffmpeg` and `ffprobe` independently, preserving each
  /// tool's status even when the other tool is missing or invalid.
  ///
  /// Priority for each binary:
  /// 1. User-specified custom path (invalid custom path reports an error
  ///    instead of silently falling back to another version).
  /// 2. Bundled directories (`exeDir`, `tools/ffmpeg/<platform>`, Windows
  ///    `%LOCALAPPDATA%/BragiMint/tools/ffmpeg/windows`).
  /// 3. System `PATH`.
  Future<FfmpegBinaryResolution> resolveDetailed({
    String? customFfmpegPath,
    String? customFfprobePath,
    @visibleForTesting
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
    @visibleForTesting
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
  }) async {
    final ffmpeg = await _resolveTool(
      baseName: AppConstants.ffmpegBaseName,
      customPath: customFfmpegPath,
      startProcess: startProcess,
      pathLookupTimeout: pathLookupTimeout,
    );
    final ffprobe = await _resolveTool(
      baseName: AppConstants.ffprobeBaseName,
      customPath: customFfprobePath,
      startProcess: startProcess,
      pathLookupTimeout: pathLookupTimeout,
    );

    if (ffmpeg.isInvalid) {
      return FfmpegBinaryResolution.error(
        FfmpegBinaryErrorKind.customFfmpegInvalid,
        errorPath: ffmpeg.path,
        ffmpegStatus: ffmpeg,
        ffprobeStatus: ffprobe,
      );
    }
    if (ffprobe.isInvalid) {
      return FfmpegBinaryResolution.error(
        FfmpegBinaryErrorKind.customFfprobeInvalid,
        errorPath: ffprobe.path,
        ffmpegStatus: ffmpeg,
        ffprobeStatus: ffprobe,
      );
    }
    if (!ffmpeg.isFound || !ffprobe.isFound) {
      return FfmpegBinaryResolution.error(
        FfmpegBinaryErrorKind.missing,
        ffmpegStatus: ffmpeg,
        ffprobeStatus: ffprobe,
      );
    }

    return FfmpegBinaryResolution.found(
      FfmpegBinaryPaths(
        ffmpegPath: ffmpeg.path!,
        ffprobePath: ffprobe.path!,
        ffmpegSource: ffmpeg.source!,
        ffprobeSource: ffprobe.source!,
      ),
      ffmpegStatus: ffmpeg,
      ffprobeStatus: ffprobe,
    );
  }

  /// Resolves only the `ffmpeg` binary (without requiring `ffprobe`),
  /// used for single-image cover conversion fallbacks.
  ///
  /// When [customFfmpegPath] is provided and invalid, returns `null` rather
  /// than silently falling back to another binary.
  Future<String?> resolveFfmpeg({String? customFfmpegPath}) async {
    final status = await _resolveTool(
      baseName: AppConstants.ffmpegBaseName,
      customPath: customFfmpegPath,
    );
    return status.isFound ? status.path : null;
  }

  /// Matches `ffmpeg` and `ffprobe` executables inside [directoryPath].
  Future<({String? ffmpegPath, String? ffprobePath})> matchBinariesInDirectory(
    String directoryPath,
  ) async {
    final ffmpeg = p.join(
      directoryPath,
      executableName(AppConstants.ffmpegBaseName),
    );
    final ffprobe = p.join(
      directoryPath,
      executableName(AppConstants.ffprobeBaseName),
    );
    return (
      ffmpegPath: await _isExistingFile(ffmpeg) ? ffmpeg : null,
      ffprobePath: await _isExistingFile(ffprobe) ? ffprobe : null,
    );
  }

  /// Verifies that [path] exists and executes `<path> -version` successfully,
  /// reporting [expectedTool] (`ffmpeg` or `ffprobe`).
  Future<bool> validateBinary(
    String path, {
    required String expectedTool,
    Duration timeout = AppConstants.ffmpegValidationTimeout,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
  }) async {
    final normalized = normalizeOptionalPath(path);
    if (normalized == null || !await _isExistingFile(normalized)) {
      return false;
    }
    try {
      final result = await runProcessWithTimeout(
        normalized,
        ['-version'],
        timeout: timeout,
        killGracePeriod: AppConstants.shortProcessKillGracePeriod,
        captureStdout: true,
        captureStderr: false,
        startProcess: startProcess,
      );
      if (result.exitCode != 0) {
        return false;
      }
      final stdout = const Utf8Decoder(
        allowMalformed: true,
      ).convert(result.stdoutBytes).toLowerCase();
      return stdout.contains('${expectedTool.toLowerCase()} version');
    } on TimeoutException {
      return false;
    } on ProcessException {
      return false;
    } on Exception {
      return false;
    }
  }

  String bundledBinaryFolderPath() {
    final exeDir = PlatformPaths.executableDir();
    return p.join(
      exeDir,
      AppConstants.bundledToolsDirectory,
      AppConstants.bundledFfmpegDirectory,
      platformDirectoryName(),
    );
  }

  Future<bool> openDownloadPage() async {
    final url = Platform.isWindows
        ? AppConstants.ffmpegWindowsDownloadUrl
        : AppConstants.ffmpegOfficialDownloadUrl;
    try {
      final ProcessResult result;
      if (Platform.isWindows) {
        result = await Process.run('cmd', ['/c', 'start', '', url]);
      } else if (Platform.isMacOS) {
        result = await Process.run('open', [url]);
      } else {
        result = await Process.run('xdg-open', [url]);
      }
      return result.exitCode == 0;
    } on Exception {
      return false;
    }
  }

  @visibleForTesting
  static String? userWritableBinaryFolderPath({
    required bool isWindows,
    required bool isMacOS,
    required String platformDir,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    if (isWindows) {
      final dataBase = PlatformPaths.windowsUserDataDir(environment: env);
      if (dataBase != null) {
        return p.join(
          dataBase,
          AppConstants.appName,
          AppConstants.bundledToolsDirectory,
          AppConstants.bundledFfmpegDirectory,
          platformDir,
        );
      }
      return null;
    }
    if (isMacOS) {
      final home = env['HOME'];
      if (home != null && home.isNotEmpty) {
        return p.join(
          home,
          'Library',
          'Application Support',
          AppConstants.appName,
          AppConstants.bundledToolsDirectory,
          AppConstants.bundledFfmpegDirectory,
          platformDir,
        );
      }
      return null;
    }
    final dataBase = PlatformPaths.xdgDir(
      'XDG_DATA_HOME',
      '.local/share',
      environment: env,
    );
    if (dataBase == null) return null;
    return p.join(
      dataBase,
      AppConstants.appName,
      AppConstants.bundledToolsDirectory,
      AppConstants.bundledFfmpegDirectory,
      platformDir,
    );
  }

  @visibleForTesting
  static List<String> binaryFolderCandidates({
    required String primaryPath,
    required String? userWritablePath,
    required bool isSystemLocation,
  }) {
    if (isSystemLocation && userWritablePath != null) {
      return [userWritablePath];
    }
    return [
      primaryPath,
      if (userWritablePath != null && userWritablePath != primaryPath)
        userWritablePath,
    ];
  }

  @visibleForTesting
  static Future<String?> resolveWritableBinaryFolder(
    List<String> candidates,
  ) async {
    for (final candidate in candidates) {
      try {
        await Directory(candidate).create(recursive: true);
        return candidate;
      } on FileSystemException {
        // Try the next candidate when the current directory is read-only.
      }
    }
    return null;
  }

  String? _userWritableBinaryFolderPath() => userWritableBinaryFolderPath(
    isWindows: Platform.isWindows,
    isMacOS: Platform.isMacOS,
    platformDir: platformDirectoryName(),
  );

  Future<bool> openBinaryFolder() async {
    try {
      final primaryPath = bundledBinaryFolderPath();
      final userWritablePath = _userWritableBinaryFolderPath();
      final candidates = binaryFolderCandidates(
        primaryPath: primaryPath,
        userWritablePath: userWritablePath,
        isSystemLocation: PlatformPaths.isSystemLocation(
          PlatformPaths.executableDir(),
          isLinux: Platform.isLinux,
        ),
      );
      final folderPath = await resolveWritableBinaryFolder(candidates);
      if (folderPath == null) return false;

      if (Platform.isWindows) {
        final result = await Process.run('explorer', [folderPath]);
        // Explorer commonly returns exit code 1 even on success.
        return result.exitCode == 0 || result.exitCode == 1;
      }
      final opener = Platform.isMacOS ? 'open' : 'xdg-open';
      final result = await Process.run(opener, [folderPath]);
      return result.exitCode == 0;
    } on Exception {
      return false;
    }
  }

  Future<FfmpegToolStatus> _resolveTool({
    required String baseName,
    String? customPath,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
  }) async {
    final normalized = normalizeOptionalPath(customPath);
    if (normalized != null) {
      return await _isExistingFile(normalized)
          ? FfmpegToolStatus.found(normalized, FfmpegBinarySource.custom)
          : FfmpegToolStatus.invalid(normalized);
    }
    final name = executableName(baseName);
    for (final directory in _candidateDirectories()) {
      final candidate = p.join(directory, name);
      if (await _isExistingFile(candidate)) {
        return FfmpegToolStatus.found(candidate, FfmpegBinarySource.bundled);
      }
    }
    final fromPath = await _resolveFromSystemPath(
      name,
      timeout: pathLookupTimeout,
      startProcess: startProcess,
    );
    if (fromPath != null) {
      return FfmpegToolStatus.found(fromPath, FfmpegBinarySource.systemPath);
    }
    return const FfmpegToolStatus.missing();
  }

  Future<String?> _resolveFromSystemPath(
    String name, {
    Duration timeout = AppConstants.ffmpegPathLookupTimeout,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
  }) async {
    try {
      final command = Platform.isWindows ? 'where' : 'which';
      final result = await runProcessWithTimeout(
        command,
        [name],
        timeout: timeout,
        killGracePeriod: AppConstants.shortProcessKillGracePeriod,
        captureStdout: true,
        captureStderr: false,
        startProcess: startProcess,
      );
      if (result.exitCode == 0) {
        final stdout = const Utf8Decoder(
          allowMalformed: true,
        ).convert(result.stdoutBytes);
        final firstLine = stdout.trim().split('\n').first.trim();
        if (firstLine.isNotEmpty && await _isExistingFile(firstLine)) {
          return firstLine;
        }
      }
    } catch (_) {
      // Fallback lookup is best-effort.
    }
    return null;
  }

  List<String> _candidateDirectories() {
    final override = _candidateDirectoriesOverride;
    if (override != null) return override;
    final exeDir = PlatformPaths.executableDir();
    final currentDir = Directory.current.path;
    final platformDir = platformDirectoryName();
    final dirs = [
      exeDir,
      p.join(
        exeDir,
        AppConstants.bundledToolsDirectory,
        AppConstants.bundledFfmpegDirectory,
        platformDir,
      ),
      p.join(
        currentDir,
        AppConstants.bundledToolsDirectory,
        AppConstants.bundledFfmpegDirectory,
        platformDir,
      ),
    ];
    final userWritable = _userWritableBinaryFolderPath();
    if (userWritable != null) {
      dirs.add(userWritable);
    }
    return dirs;
  }
}
