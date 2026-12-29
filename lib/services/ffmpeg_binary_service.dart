import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../constants.dart';
import 'file_service.dart';
import 'platform_launcher.dart';
import 'platform_paths.dart';
import 'process_utils.dart';

enum FfmpegBinarySource { custom, bundled, systemPath }

enum FfmpegBinaryErrorKind {
  missing,
  customFfmpegInvalid,
  customFfprobeInvalid,
  ffmpegInvalid,
  ffprobeInvalid,
}

class FfmpegCapabilities {
  const FfmpegCapabilities({this.hasShowSpectrumPic, this.hasLibMp3Lame});

  final bool? hasShowSpectrumPic;
  final bool? hasLibMp3Lame;

  List<String> get missingCapabilities => [
    if (hasShowSpectrumPic == false)
      AppConstants.ffmpegCapabilityShowSpectrumPic,
    if (hasLibMp3Lame == false) AppConstants.ffmpegCapabilityLibMp3Lame,
  ];

  bool get hasMissingCapabilities =>
      hasShowSpectrumPic == false || hasLibMp3Lame == false;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FfmpegCapabilities &&
        other.hasShowSpectrumPic == hasShowSpectrumPic &&
        other.hasLibMp3Lame == hasLibMp3Lame;
  }

  @override
  int get hashCode => Object.hash(hasShowSpectrumPic, hasLibMp3Lame);
}

class FfmpegToolProbe {
  const FfmpegToolProbe({
    required this.isValid,
    this.version,
    this.capabilities,
  });

  const FfmpegToolProbe.invalid()
    : isValid = false,
      version = null,
      capabilities = null;

  final bool isValid;
  final String? version;
  final FfmpegCapabilities? capabilities;
}

class FfmpegToolStatus {
  final String? path;
  final FfmpegBinarySource? source;
  final bool isInvalid;
  final String? version;
  final FfmpegCapabilities? capabilities;

  const FfmpegToolStatus.found(
    this.path,
    this.source, {
    this.version,
    this.capabilities,
  }) : isInvalid = false;

  const FfmpegToolStatus.invalid(this.path, {this.source})
    : isInvalid = true,
      version = null,
      capabilities = null;

  const FfmpegToolStatus.missing()
    : path = null,
      source = null,
      isInvalid = false,
      version = null,
      capabilities = null;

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
  final bool hasBundledBinaries;

  const FfmpegBinaryResolution.found(
    FfmpegBinaryPaths this.paths, {
    this.ffmpegStatus,
    this.ffprobeStatus,
    this.hasBundledBinaries = false,
  }) : errorKind = null,
       errorPath = null;

  const FfmpegBinaryResolution.error(
    FfmpegBinaryErrorKind this.errorKind, {
    this.errorPath,
    this.ffmpegStatus,
    this.ffprobeStatus,
    this.hasBundledBinaries = false,
  }) : paths = null;

  bool get isFound => paths != null;

  FfmpegToolStatus get effectiveFfmpegStatus =>
      ffmpegStatus ??
      (paths != null
          ? FfmpegToolStatus.found(paths!.ffmpegPath, paths!.ffmpegSource)
          : (errorKind == FfmpegBinaryErrorKind.customFfmpegInvalid ||
                errorKind == FfmpegBinaryErrorKind.ffmpegInvalid)
          ? FfmpegToolStatus.invalid(
              errorPath,
              source: errorKind == FfmpegBinaryErrorKind.customFfmpegInvalid
                  ? FfmpegBinarySource.custom
                  : null,
            )
          : const FfmpegToolStatus.missing());

  FfmpegToolStatus get effectiveFfprobeStatus =>
      ffprobeStatus ??
      (paths != null
          ? FfmpegToolStatus.found(paths!.ffprobePath, paths!.ffprobeSource)
          : (errorKind == FfmpegBinaryErrorKind.customFfprobeInvalid ||
                errorKind == FfmpegBinaryErrorKind.ffprobeInvalid)
          ? FfmpegToolStatus.invalid(
              errorPath,
              source: errorKind == FfmpegBinaryErrorKind.customFfprobeInvalid
                  ? FfmpegBinarySource.custom
                  : null,
            )
          : const FfmpegToolStatus.missing());

  String? get errorMessage => switch (errorKind) {
    null => null,
    FfmpegBinaryErrorKind.missing => AppConstants.ffmpegBinaryMissing,
    FfmpegBinaryErrorKind.customFfmpegInvalid =>
      AppConstants.ffmpegCustomFfmpegInvalid,
    FfmpegBinaryErrorKind.customFfprobeInvalid =>
      AppConstants.ffmpegCustomFfprobeInvalid,
    FfmpegBinaryErrorKind.ffmpegInvalid => AppConstants.ffmpegBinaryInvalid,
    FfmpegBinaryErrorKind.ffprobeInvalid => AppConstants.ffprobeBinaryInvalid,
  };
}

typedef _ProbeCacheKey = (
  String expectedTool,
  String canonicalPath,
  int size,
  int modifiedMicros,
);

class FfmpegBinaryService {
  const FfmpegBinaryService({
    @visibleForTesting List<String>? candidateDirectories,
  }) : _candidateDirectoriesOverride = candidateDirectories;

  final List<String>? _candidateDirectoriesOverride;

  static final LinkedHashMap<_ProbeCacheKey, FfmpegToolProbe> _probeCache =
      LinkedHashMap<_ProbeCacheKey, FfmpegToolProbe>();

  @visibleForTesting
  static void clearProbeCache() => _probeCache.clear();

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

  /// Parses the version token from the first non-empty line of
  /// `<expectedTool> -version` output.
  @visibleForTesting
  static String? parseVersionOutput(
    String stdout, {
    required String expectedTool,
  }) {
    final pattern = RegExp(
      '\\b${RegExp.escape(expectedTool)}\\s+version\\s+(\\S+)',
      caseSensitive: false,
    );
    for (final rawLine in stdout.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final match = pattern.firstMatch(line);
      return match?.group(1);
    }
    return null;
  }

  /// Returns whether [name] appears as a standalone token in FFmpeg
  /// `-filters` or `-encoders` output.
  @visibleForTesting
  static bool parseCapabilitySupport(String stdout, String name) =>
      RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(stdout);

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
  /// 2. Bundled directories (`exeDir`, `tools/ffmpeg/<platform>`, user data dir).
  /// 3. System `PATH`.
  Future<FfmpegBinaryResolution> resolveDetailed({
    String? customFfmpegPath,
    String? customFfprobePath,
    FfmpegSourceMode sourceMode = AppConstants.defaultFfmpegSourceMode,
    bool validateExecutables = false,
    bool probeCapabilities = false,
    bool bypassValidationCache = false,
    @visibleForTesting ProcessStarter? startProcess,
    @visibleForTesting
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
  }) async {
    final results = await Future.wait<FfmpegToolStatus>([
      _resolveTool(
        baseName: AppConstants.ffmpegBaseName,
        customPath: customFfmpegPath,
        sourceMode: sourceMode,
        validateExecutables: validateExecutables,
        probeCapabilities: probeCapabilities,
        bypassValidationCache: bypassValidationCache,
        startProcess: startProcess,
        pathLookupTimeout: pathLookupTimeout,
      ),
      _resolveTool(
        baseName: AppConstants.ffprobeBaseName,
        customPath: customFfprobePath,
        sourceMode: sourceMode,
        validateExecutables: validateExecutables,
        probeCapabilities: false,
        bypassValidationCache: bypassValidationCache,
        startProcess: startProcess,
        pathLookupTimeout: pathLookupTimeout,
      ),
    ]);
    final ffmpeg = results[0];
    final ffprobe = results[1];
    final hasBundled =
        ffmpeg.source == FfmpegBinarySource.bundled ||
        ffprobe.source == FfmpegBinarySource.bundled ||
        await hasBundledBinaries();

    if (ffmpeg.isInvalid) {
      return FfmpegBinaryResolution.error(
        ffmpeg.source == FfmpegBinarySource.custom
            ? FfmpegBinaryErrorKind.customFfmpegInvalid
            : FfmpegBinaryErrorKind.ffmpegInvalid,
        errorPath: ffmpeg.path,
        ffmpegStatus: ffmpeg,
        ffprobeStatus: ffprobe,
        hasBundledBinaries: hasBundled,
      );
    }
    if (ffprobe.isInvalid) {
      return FfmpegBinaryResolution.error(
        ffprobe.source == FfmpegBinarySource.custom
            ? FfmpegBinaryErrorKind.customFfprobeInvalid
            : FfmpegBinaryErrorKind.ffprobeInvalid,
        errorPath: ffprobe.path,
        ffmpegStatus: ffmpeg,
        ffprobeStatus: ffprobe,
        hasBundledBinaries: hasBundled,
      );
    }
    if (!ffmpeg.isFound || !ffprobe.isFound) {
      return FfmpegBinaryResolution.error(
        FfmpegBinaryErrorKind.missing,
        ffmpegStatus: ffmpeg,
        ffprobeStatus: ffprobe,
        hasBundledBinaries: hasBundled,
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
      hasBundledBinaries: hasBundled,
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

  /// Executes `<path> -version` (and optionally `-filters`/`-encoders` for
  /// `ffmpeg`), caching results by `(expectedTool, path, size, mtime)`.
  Future<FfmpegToolProbe> probeBinary(
    String path, {
    required String expectedTool,
    bool includeCapabilities = false,
    bool bypassCache = false,
    bool? useCache,
    Duration timeout = AppConstants.ffmpegValidationTimeout,
    ProcessStarter? startProcess,
  }) async {
    final normalized = normalizeOptionalPath(path);
    if (normalized == null) return const FfmpegToolProbe.invalid();

    final FileStat stat;
    try {
      stat = await File(normalized).stat();
    } on FileSystemException {
      return const FfmpegToolProbe.invalid();
    }
    if (stat.type != FileSystemEntityType.file) {
      return const FfmpegToolProbe.invalid();
    }

    final shouldUseCache = useCache ?? (startProcess == null);
    final cacheKey = (
      expectedTool.toLowerCase(),
      FileService.canonicalPathKey(normalized),
      stat.size,
      stat.modified.microsecondsSinceEpoch,
    );
    if (shouldUseCache && !bypassCache) {
      final cached = _probeCache.remove(cacheKey);
      if (cached != null) {
        _probeCache[cacheKey] = cached;
        if (!cached.isValid ||
            !includeCapabilities ||
            cached.capabilities != null) {
          return cached;
        }
      }
    }

    final String? version;
    try {
      final result = await runProcessWithTimeout(
        normalized,
        const ['-version'],
        timeout: timeout,
        killGracePeriod: AppConstants.shortProcessKillGracePeriod,
        captureStdout: true,
        captureStderr: false,
        startProcess: startProcess,
      );
      if (result.exitCode != 0) {
        const invalid = FfmpegToolProbe.invalid();
        if (shouldUseCache) _putProbeCache(cacheKey, invalid);
        return invalid;
      }
      final stdout = const Utf8Decoder(
        allowMalformed: true,
      ).convert(result.stdoutBytes);
      version = parseVersionOutput(stdout, expectedTool: expectedTool);
      if (version == null) {
        const invalid = FfmpegToolProbe.invalid();
        if (shouldUseCache) _putProbeCache(cacheKey, invalid);
        return invalid;
      }
    } on TimeoutException {
      return const FfmpegToolProbe.invalid();
    } on ProcessException {
      return const FfmpegToolProbe.invalid();
    } on Exception {
      return const FfmpegToolProbe.invalid();
    }

    FfmpegCapabilities? capabilities;
    if (includeCapabilities &&
        expectedTool.toLowerCase() == AppConstants.ffmpegBaseName) {
      capabilities = await _probeFfmpegCapabilities(
        normalized,
        timeout: timeout,
        startProcess: startProcess,
      );
    }

    final probe = FfmpegToolProbe(
      isValid: true,
      version: version,
      capabilities: capabilities,
    );
    if (shouldUseCache) _putProbeCache(cacheKey, probe);
    return probe;
  }

  Future<FfmpegCapabilities> _probeFfmpegCapabilities(
    String executablePath, {
    required Duration timeout,
    ProcessStarter? startProcess,
  }) async {
    Future<bool?> checkFeature(List<String> args, String featureName) async {
      try {
        final result = await runProcessWithTimeout(
          executablePath,
          args,
          timeout: timeout,
          killGracePeriod: AppConstants.shortProcessKillGracePeriod,
          captureStdout: true,
          captureStderr: false,
          startProcess: startProcess,
        );
        if (result.exitCode != 0) return null;
        final stdout = const Utf8Decoder(
          allowMalformed: true,
        ).convert(result.stdoutBytes);
        return parseCapabilitySupport(stdout, featureName);
      } on Object {
        return null;
      }
    }

    final results = await Future.wait<bool?>([
      checkFeature(const [
        '-hide_banner',
        '-filters',
      ], AppConstants.ffmpegCapabilityShowSpectrumPic),
      checkFeature(const [
        '-hide_banner',
        '-encoders',
      ], AppConstants.ffmpegCapabilityLibMp3Lame),
    ]);
    return FfmpegCapabilities(
      hasShowSpectrumPic: results[0],
      hasLibMp3Lame: results[1],
    );
  }

  static void _putProbeCache(_ProbeCacheKey key, FfmpegToolProbe probe) {
    _probeCache.remove(key);
    _probeCache[key] = probe;
    while (_probeCache.length > AppConstants.ffmpegProbeCacheMaxEntries) {
      _probeCache.remove(_probeCache.keys.first);
    }
  }

  /// Verifies that [path] exists and executes `<path> -version` successfully,
  /// reporting [expectedTool] (`ffmpeg` or `ffprobe`).
  Future<bool> validateBinary(
    String path, {
    required String expectedTool,
    Duration timeout = AppConstants.ffmpegValidationTimeout,
    ProcessStarter? startProcess,
  }) async {
    final probe = await probeBinary(
      path,
      expectedTool: expectedTool,
      includeCapabilities: false,
      bypassCache: true,
      timeout: timeout,
      startProcess: startProcess,
    );
    return probe.isValid;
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

  Future<bool> openDownloadPage() {
    final url = Platform.isWindows
        ? AppConstants.ffmpegWindowsDownloadPageUrl
        : AppConstants.ffmpegOfficialDownloadUrl;
    return PlatformLauncher.openExternalUrl(Uri.parse(url));
  }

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
      return PlatformLauncher.openInFileManager(folderPath);
    } on Exception {
      return false;
    }
  }

  Future<bool> hasBundledBinaries() async {
    final names = [
      executableName(AppConstants.ffmpegBaseName),
      executableName(AppConstants.ffprobeBaseName),
    ];
    for (final directory in _candidateDirectories()) {
      if (await FileSystemEntity.type(directory, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      for (final name in names) {
        final targetPath = p.join(directory, name);
        if (await FileSystemEntity.type(targetPath, followLinks: false) ==
            FileSystemEntityType.file) {
          return true;
        }
      }
    }
    return false;
  }

  Future<bool> removeBundledBinaries() async {
    final seenKeys = <String>{};
    var deletedAny = false;
    var hadError = false;
    final names = [
      executableName(AppConstants.ffmpegBaseName),
      executableName(AppConstants.ffprobeBaseName),
    ];
    for (final directory in _candidateDirectories()) {
      if (await FileSystemEntity.type(directory, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      for (final name in names) {
        final targetPath = p.join(directory, name);
        final key = FileService.canonicalPathKey(targetPath);
        if (key.isEmpty || !seenKeys.add(key)) continue;
        try {
          if (await FileSystemEntity.type(targetPath, followLinks: false) !=
              FileSystemEntityType.file) {
            continue;
          }
          await File(targetPath).delete();
          deletedAny = true;
        } on FileSystemException {
          hadError = true;
        }
      }
    }
    return deletedAny && !hadError;
  }

  Future<bool> openContainingFolder(
    String binaryPath, {
    @visibleForTesting
    Future<bool> Function(String targetPath, {bool selectFile})?
    openInFileManager,
  }) async {
    final normalized = normalizeOptionalPath(binaryPath);
    if (normalized == null) return false;
    final open = openInFileManager ?? PlatformLauncher.openInFileManager;
    try {
      if (await _isExistingFile(normalized)) {
        return open(normalized, selectFile: true);
      }
      final parentDir = p.dirname(normalized);
      if (await Directory(parentDir).exists()) {
        return open(parentDir);
      }
      return false;
    } on Exception {
      return false;
    }
  }

  Future<FfmpegToolStatus> _resolveTool({
    required String baseName,
    String? customPath,
    FfmpegSourceMode sourceMode = AppConstants.defaultFfmpegSourceMode,
    bool validateExecutables = false,
    bool probeCapabilities = false,
    bool bypassValidationCache = false,
    ProcessStarter? startProcess,
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
  }) async {
    final normalized = normalizeOptionalPath(customPath);
    if (normalized != null) {
      if (!await _isExistingFile(normalized)) {
        return FfmpegToolStatus.invalid(
          normalized,
          source: FfmpegBinarySource.custom,
        );
      }
      if (!validateExecutables) {
        return FfmpegToolStatus.found(normalized, FfmpegBinarySource.custom);
      }
      final probe = await probeBinary(
        normalized,
        expectedTool: baseName,
        includeCapabilities: probeCapabilities,
        bypassCache: bypassValidationCache,
        startProcess: startProcess,
      );
      return probe.isValid
          ? FfmpegToolStatus.found(
              normalized,
              FfmpegBinarySource.custom,
              version: probe.version,
              capabilities: probe.capabilities,
            )
          : FfmpegToolStatus.invalid(
              normalized,
              source: FfmpegBinarySource.custom,
            );
    }

    final seenKeys = <String>{};
    FfmpegToolStatus? firstInvalid;

    Future<FfmpegToolStatus?> tryCandidate(
      String candidate,
      FfmpegBinarySource source,
    ) async {
      final key = FileService.canonicalPathKey(candidate);
      if (key.isEmpty || !seenKeys.add(key)) return null;
      if (!await _isExistingFile(candidate)) return null;
      if (!validateExecutables) {
        return FfmpegToolStatus.found(candidate, source);
      }
      final probe = await probeBinary(
        candidate,
        expectedTool: baseName,
        includeCapabilities: probeCapabilities,
        bypassCache: bypassValidationCache,
        startProcess: startProcess,
      );
      if (probe.isValid) {
        return FfmpegToolStatus.found(
          candidate,
          source,
          version: probe.version,
          capabilities: probe.capabilities,
        );
      }
      firstInvalid ??= FfmpegToolStatus.invalid(candidate, source: source);
      return null;
    }

    final name = executableName(baseName);
    if (sourceMode == FfmpegSourceMode.auto) {
      for (final directory in _candidateDirectories()) {
        final status = await tryCandidate(
          p.join(directory, name),
          FfmpegBinarySource.bundled,
        );
        if (status != null) return status;
      }
    }

    final fromPath = await _resolveFromSystemPath(
      name,
      timeout: pathLookupTimeout,
      startProcess: startProcess,
    );
    if (fromPath != null) {
      final status = await tryCandidate(
        fromPath,
        FfmpegBinarySource.systemPath,
      );
      if (status != null) return status;
    }

    return firstInvalid ?? const FfmpegToolStatus.missing();
  }

  Future<String?> _resolveFromSystemPath(
    String name, {
    Duration timeout = AppConstants.ffmpegPathLookupTimeout,
    ProcessStarter? startProcess,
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
    String? currentDir;
    try {
      currentDir = Directory.current.path;
    } on FileSystemException {
      currentDir = null;
    }
    final platformDir = platformDirectoryName();
    final userWritable = _userWritableBinaryFolderPath();
    return [
      ?userWritable,
      exeDir,
      p.join(
        exeDir,
        AppConstants.bundledToolsDirectory,
        AppConstants.bundledFfmpegDirectory,
        platformDir,
      ),
      if (currentDir != null)
        p.join(
          currentDir,
          AppConstants.bundledToolsDirectory,
          AppConstants.bundledFfmpegDirectory,
          platformDir,
        ),
    ];
  }
}
