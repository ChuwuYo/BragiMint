import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../constants.dart';
import 'ffmpeg_binary_service.dart';
import 'file_service.dart';
import 'github_release_support.dart';
import 'http_download_support.dart';
import 'http_source_support.dart';
import 'process_utils.dart';
import 'system_proxy_resolver.dart';

enum FfmpegInstallErrorKind {
  network,
  rateLimited,
  unsafeUrl,
  tooManyRedirects,
  tooLarge,
  timeout,
  checksumMissing,
  checksumMismatch,
  extractFailed,
  validationFailed,
  fileSystem,
  busyTasks,
  unsupportedPlatform,
  cancelled,
}

class FfmpegInstallException implements Exception {
  const FfmpegInstallException(this.kind, [this.detail]);

  final FfmpegInstallErrorKind kind;
  final String? detail;

  @override
  String toString() => detail == null
      ? 'FfmpegInstallException($kind)'
      : 'FfmpegInstallException($kind: $detail)';
}

enum FfmpegInstallStage {
  fetchingChecksum,
  downloading,
  verifyingChecksum,
  extracting,
  validating,
}

class FfmpegInstallerService {
  FfmpegInstallerService({
    http.Client? client,
    SystemProxyResolver? proxyResolver,
    FfmpegBinaryService binaryService = const FfmpegBinaryService(),
    DateTime Function()? clock,
    Future<bool> Function(String text)? copyToClipboard,
    @visibleForTesting bool? isWindowsOverride,
    @visibleForTesting bool? isLinuxOverride,
    @visibleForTesting Map<String, String>? environmentOverride,
    @visibleForTesting ProcessStarter? startProcess,
    @visibleForTesting String? tarExecutableOverride,
    @visibleForTesting String? targetDirectoryOverride,
    @visibleForTesting Uri? downloadUriOverride,
    @visibleForTesting Uri? checksumUriOverride,
    @visibleForTesting Uri? githubReleaseApiUriOverride,
    @visibleForTesting bool? enableFallbackOverride,
    @visibleForTesting Duration? downloadConnectTimeoutOverride,
    @visibleForTesting Duration? downloadIdleTimeoutOverride,
    @visibleForTesting int? downloadMaxRetriesOverride,
    @visibleForTesting
    Future<void> Function(Duration duration)? retryDelayOverride,
  }) : _proxyResolver = client == null
           ? (proxyResolver ?? SystemProxyResolver())
           : null,
       _ownsClient = client == null,
       _binaryService = binaryService,
       _clock = clock ?? DateTime.now,
       _copyToClipboard = copyToClipboard,
       _isWindowsOverride = isWindowsOverride,
       _isLinuxOverride = isLinuxOverride,
       _environmentOverride = environmentOverride,
       _startProcess = startProcess,
       _tarExecutableOverride = tarExecutableOverride,
       _targetDirectoryOverride = targetDirectoryOverride,
       _downloadUriOverride = downloadUriOverride,
       _checksumUriOverride = checksumUriOverride,
       _githubReleaseApiUriOverride = githubReleaseApiUriOverride,
       _enableFallbackOverride = enableFallbackOverride,
       _downloadConnectTimeoutOverride = downloadConnectTimeoutOverride,
       _downloadIdleTimeoutOverride = downloadIdleTimeoutOverride,
       _downloadMaxRetriesOverride = downloadMaxRetriesOverride,
       _retryDelayOverride = retryDelayOverride {
    _client = client ?? _proxyResolver!.createHttpClient();
  }

  late final http.Client _client;
  final SystemProxyResolver? _proxyResolver;
  final bool _ownsClient;
  final FfmpegBinaryService _binaryService;
  final DateTime Function() _clock;
  final Future<bool> Function(String text)? _copyToClipboard;
  final bool? _isWindowsOverride;
  final bool? _isLinuxOverride;
  final Map<String, String>? _environmentOverride;
  final ProcessStarter? _startProcess;
  final String? _tarExecutableOverride;
  final String? _targetDirectoryOverride;
  final Uri? _downloadUriOverride;
  final Uri? _checksumUriOverride;
  final Uri? _githubReleaseApiUriOverride;
  final bool? _enableFallbackOverride;
  final Duration? _downloadConnectTimeoutOverride;
  final Duration? _downloadIdleTimeoutOverride;
  final int? _downloadMaxRetriesOverride;
  final Future<void> Function(Duration duration)? _retryDelayOverride;

  bool get _isWindows => _isWindowsOverride ?? Platform.isWindows;
  bool get _isLinux => _isLinuxOverride ?? Platform.isLinux;
  bool get supportsOneClickInstall => _isWindows;

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  static bool isTrustedDownloadUri(Uri uri) =>
      HttpDownloadSupport.isTrustedHttpsUri(
        uri,
        AppConstants.trustedFfmpegDownloadHostSuffixes,
      );

  @visibleForTesting
  static GitHubReleaseAsset? resolveWindowsEssentialsAsset(
    GitHubRelease release,
  ) {
    final lowerSuffix = AppConstants.ffmpegWindowsEssentialsAssetSuffix
        .toLowerCase();
    for (final asset in release.assets) {
      final lowerName = asset.name.toLowerCase();
      if (lowerName.startsWith('ffmpeg-') &&
          lowerName.endsWith(lowerSuffix) &&
          asset.hasSha256) {
        return asset;
      }
    }
    return null;
  }

  /// Finds safe archive entry paths for `ffmpeg` and `ffprobe`, rejecting
  /// path-traversal, backslash, drive-letter, absolute, and control entries.
  @visibleForTesting
  static ({String ffmpegEntry, String ffprobeEntry})? findArchiveBinaryEntries(
    Iterable<String> entries, {
    required bool isWindows,
  }) {
    final ffmpegName = AppConstants.executableNameFor(
      AppConstants.ffmpegBaseName,
      isWindows: isWindows,
    ).toLowerCase();
    final ffprobeName = AppConstants.executableNameFor(
      AppConstants.ffprobeBaseName,
      isWindows: isWindows,
    ).toLowerCase();

    String? bestFfmpeg;
    String? bestFfprobe;

    bool isBetterCandidate(String candidate, String? current) {
      if (current == null) return true;
      final candidateIsBin = candidate.toLowerCase().contains('/bin/');
      final currentIsBin = current.toLowerCase().contains('/bin/');
      if (candidateIsBin != currentIsBin) return candidateIsBin;
      return candidate.length < current.length;
    }

    for (final raw in entries) {
      final entry = raw.trim();
      if (!_isSafeArchiveEntry(entry)) continue;
      final base = entry.split('/').last.toLowerCase();
      if (base == ffmpegName && isBetterCandidate(entry, bestFfmpeg)) {
        bestFfmpeg = entry;
      } else if (base == ffprobeName && isBetterCandidate(entry, bestFfprobe)) {
        bestFfprobe = entry;
      }
    }

    if (bestFfmpeg == null || bestFfprobe == null) return null;
    return (ffmpegEntry: bestFfmpeg, ffprobeEntry: bestFfprobe);
  }

  static bool _isSafeArchiveEntry(String entry) {
    if (entry.isEmpty || entry.endsWith('/')) return false;
    if (entry.startsWith('/') || entry.contains(r'\')) return false;
    if (entry.contains(':') || entry.contains('\u0000')) return false;
    if (entry.contains('\r') || entry.contains('\n')) return false;
    for (final segment in entry.split('/')) {
      if (segment.isEmpty || segment == '.' || segment == '..') return false;
    }
    return true;
  }

  @visibleForTesting
  static String detectLinuxInstallCommand({
    String? osReleaseContent,
    bool Function(String executable)? hasExecutable,
  }) {
    if (hasExecutable != null) {
      if (hasExecutable('/usr/bin/apt-get')) return 'sudo apt install ffmpeg';
      if (hasExecutable('/usr/bin/dnf')) return 'sudo dnf install ffmpeg';
      if (hasExecutable('/usr/bin/pacman')) return 'sudo pacman -S ffmpeg';
      if (hasExecutable('/usr/bin/zypper')) return 'sudo zypper install ffmpeg';
    }
    if (osReleaseContent != null && osReleaseContent.isNotEmpty) {
      final lower = osReleaseContent.toLowerCase();
      if (lower.contains('arch') || lower.contains('manjaro')) {
        return 'sudo pacman -S ffmpeg';
      }
      if (lower.contains('fedora') ||
          lower.contains('rhel') ||
          lower.contains('centos')) {
        return 'sudo dnf install ffmpeg';
      }
      if (lower.contains('suse')) {
        return 'sudo zypper install ffmpeg';
      }
      if (lower.contains('debian') ||
          lower.contains('ubuntu') ||
          lower.contains('mint')) {
        return 'sudo apt install ffmpeg';
      }
    }
    return 'sudo apt install ffmpeg';
  }

  String? resolveLinuxInstallCommand() {
    if (!_isLinux) return null;
    String? osRelease;
    try {
      final file = File('/etc/os-release');
      if (file.existsSync()) {
        osRelease = file.readAsStringSync();
      }
    } on FileSystemException {
      // Fall back to executable detection / default apt command.
    }
    return detectLinuxInstallCommand(
      osReleaseContent: osRelease,
      hasExecutable: (path) => File(path).existsSync(),
    );
  }

  Future<bool> copyTextToClipboard(String text) async {
    final handler = _copyToClipboard;
    if (handler != null) {
      return handler(text);
    }
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } on Object {
      return false;
    }
  }

  String _resolveTarExecutable(Map<String, String> env) {
    final override = _tarExecutableOverride;
    if (override != null) return override;
    final systemRoot = env['SystemRoot'] ?? env['WINDIR'] ?? r'C:\Windows';
    return p.join(systemRoot, 'System32', 'tar.exe');
  }

  Future<FfmpegBinaryPaths> installWindowsBuild({
    CancelToken? cancelToken,
    void Function(FfmpegInstallStage stage)? onStage,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    if (!_isWindows) {
      throw const FfmpegInstallException(
        FfmpegInstallErrorKind.unsupportedPlatform,
      );
    }
    if (cancelToken?.isCancelled == true) {
      throw const FfmpegInstallException(FfmpegInstallErrorKind.cancelled);
    }

    final env = _environmentOverride ?? Platform.environment;
    final targetDirPath =
        _targetDirectoryOverride ??
        FfmpegBinaryService.userWritableBinaryFolderPath(
          isWindows: true,
          isMacOS: false,
          platformDir: AppConstants.bundledWindowsDirectory,
          environment: env,
        );
    if (targetDirPath == null || targetDirPath.trim().isEmpty) {
      throw const FfmpegInstallException(
        FfmpegInstallErrorKind.fileSystem,
        'Unable to resolve user-writable FFmpeg directory',
      );
    }

    final targetDir = Directory(targetDirPath);
    try {
      await targetDir.create(recursive: true);
    } on FileSystemException catch (e) {
      throw FfmpegInstallException(
        FfmpegInstallErrorKind.fileSystem,
        e.message,
      );
    }

    await _proxyResolver?.refresh();
    if (cancelToken?.isCancelled == true) {
      throw const FfmpegInstallException(FfmpegInstallErrorKind.cancelled);
    }

    Directory? workDir;
    try {
      workDir = await targetDir.createTemp('.bragimint_ffmpeg_install_');
      final zipPath = p.join(workDir.path, 'ffmpeg.zip');

      await _downloadVerifiedArchive(
        zipPath: zipPath,
        cancelToken: cancelToken,
        onStage: onStage,
        onProgress: onProgress,
      );

      if (cancelToken?.isCancelled == true) {
        throw const FfmpegInstallException(FfmpegInstallErrorKind.cancelled);
      }

      onStage?.call(FfmpegInstallStage.extracting);
      final tarExe = _resolveTarExecutable(env);
      final listResult = await _runTar(tarExe, ['-tf', zipPath]);
      if (listResult.exitCode != 0) {
        throw const FfmpegInstallException(
          FfmpegInstallErrorKind.extractFailed,
          'Unable to list archive contents',
        );
      }
      final listing = const Utf8Decoder(
        allowMalformed: true,
      ).convert(listResult.stdoutBytes);
      final matched = findArchiveBinaryEntries(
        listing.split(RegExp(r'\r?\n')),
        isWindows: true,
      );
      if (matched == null) {
        throw const FfmpegInstallException(
          FfmpegInstallErrorKind.extractFailed,
          'Archive does not contain both ffmpeg and ffprobe',
        );
      }

      final extractDir = Directory(p.join(workDir.path, 'extracted'));
      await extractDir.create(recursive: true);

      final extractResult = await _runTar(tarExe, [
        '-xf',
        zipPath,
        '-C',
        extractDir.path,
        matched.ffmpegEntry,
        matched.ffprobeEntry,
      ]);
      if (extractResult.exitCode != 0) {
        throw const FfmpegInstallException(
          FfmpegInstallErrorKind.extractFailed,
          'Archive extraction failed',
        );
      }

      final stagedFfmpeg = _resolveSafeExtractedFile(
        extractDir.path,
        matched.ffmpegEntry,
      );
      final stagedFfprobe = _resolveSafeExtractedFile(
        extractDir.path,
        matched.ffprobeEntry,
      );

      if (cancelToken?.isCancelled == true) {
        throw const FfmpegInstallException(FfmpegInstallErrorKind.cancelled);
      }

      onStage?.call(FfmpegInstallStage.validating);
      final probes = await Future.wait<FfmpegToolProbe>([
        _binaryService.probeBinary(
          stagedFfmpeg,
          expectedTool: AppConstants.ffmpegBaseName,
          bypassCache: true,
          startProcess: _startProcess,
        ),
        _binaryService.probeBinary(
          stagedFfprobe,
          expectedTool: AppConstants.ffprobeBaseName,
          bypassCache: true,
          startProcess: _startProcess,
        ),
      ]);
      if (!probes[0].isValid || !probes[1].isValid) {
        throw const FfmpegInstallException(
          FfmpegInstallErrorKind.validationFailed,
        );
      }

      final targetFfmpeg = p.join(
        targetDir.path,
        AppConstants.executableNameFor(
          AppConstants.ffmpegBaseName,
          isWindows: true,
        ),
      );
      final targetFfprobe = p.join(
        targetDir.path,
        AppConstants.executableNameFor(
          AppConstants.ffprobeBaseName,
          isWindows: true,
        ),
      );
      if (FileSystemEntity.isLinkSync(targetFfmpeg) ||
          FileSystemEntity.isLinkSync(targetFfprobe)) {
        throw const FfmpegInstallException(
          FfmpegInstallErrorKind.fileSystem,
          'Refusing to replace symbolic link',
        );
      }

      await FileService.replaceFileAtomically(stagedFfmpeg, targetFfmpeg);
      await FileService.replaceFileAtomically(stagedFfprobe, targetFfprobe);

      return FfmpegBinaryPaths(
        ffmpegPath: targetFfmpeg,
        ffprobePath: targetFfprobe,
        ffmpegSource: FfmpegBinarySource.bundled,
        ffprobeSource: FfmpegBinarySource.bundled,
      );
    } on FfmpegInstallException {
      rethrow;
    } on TimeoutException {
      throw const FfmpegInstallException(FfmpegInstallErrorKind.timeout);
    } on FileSystemException catch (e) {
      throw FfmpegInstallException(
        FfmpegInstallErrorKind.fileSystem,
        e.message,
      );
    } on ProcessException catch (e) {
      throw FfmpegInstallException(
        FfmpegInstallErrorKind.extractFailed,
        e.message,
      );
    } finally {
      if (workDir != null) {
        try {
          if (await workDir.exists()) {
            await workDir.delete(recursive: true);
          }
        } on FileSystemException {
          // Best-effort temp cleanup.
        }
      }
    }
  }

  Future<void> _downloadVerifiedArchive({
    required String zipPath,
    CancelToken? cancelToken,
    void Function(FfmpegInstallStage stage)? onStage,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final preferDirectGyanOnly =
        (_downloadUriOverride != null || _checksumUriOverride != null) &&
        _githubReleaseApiUriOverride == null;
    if (preferDirectGyanOnly) {
      final allowFallback = _enableFallbackOverride ?? false;
      FfmpegInstallException? primaryError;
      try {
        await _downloadFromGyan(
          zipPath: zipPath,
          cancelToken: cancelToken,
          onStage: onStage,
          onProgress: onProgress,
          retryInitialConnection: !allowFallback,
        );
        return;
      } on FfmpegInstallException catch (e) {
        primaryError = e;
        if (!allowFallback || !_shouldFallback(e.kind)) rethrow;
      }
      await _runFallback(
        primaryError: primaryError,
        cancelToken: cancelToken,
        action: () => _downloadFromGitHubRelease(
          zipPath: zipPath,
          cancelToken: cancelToken,
          onStage: onStage,
          onProgress: onProgress,
          retryInitialConnection: true,
        ),
      );
      return;
    }

    final allowFallback = _enableFallbackOverride ?? true;
    FfmpegInstallException? primaryError;
    try {
      await _downloadFromGitHubRelease(
        zipPath: zipPath,
        cancelToken: cancelToken,
        onStage: onStage,
        onProgress: onProgress,
        retryInitialConnection: !allowFallback,
      );
      return;
    } on FfmpegInstallException catch (e) {
      primaryError = e;
      if (!allowFallback || !_shouldFallback(e.kind)) rethrow;
    }

    await _runFallback(
      primaryError: primaryError,
      cancelToken: cancelToken,
      action: () => _downloadFromGyan(
        zipPath: zipPath,
        cancelToken: cancelToken,
        onStage: onStage,
        onProgress: onProgress,
        retryInitialConnection: true,
      ),
    );
  }

  Future<void> _runFallback({
    required FfmpegInstallException primaryError,
    required CancelToken? cancelToken,
    required Future<void> Function() action,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const FfmpegInstallException(FfmpegInstallErrorKind.cancelled);
    }
    try {
      await action();
    } on FfmpegInstallException catch (fallbackError) {
      if (fallbackError.kind == FfmpegInstallErrorKind.cancelled ||
          fallbackError.kind == FfmpegInstallErrorKind.fileSystem) {
        rethrow;
      }
      if (primaryError.kind == FfmpegInstallErrorKind.checksumMismatch) {
        throw primaryError;
      }
      if (fallbackError.kind == FfmpegInstallErrorKind.checksumMismatch) {
        rethrow;
      }
      if (primaryError.kind == FfmpegInstallErrorKind.rateLimited ||
          primaryError.kind == FfmpegInstallErrorKind.checksumMissing) {
        rethrow;
      }
      rethrow;
    }
  }

  static bool _shouldFallback(FfmpegInstallErrorKind kind) => switch (kind) {
    FfmpegInstallErrorKind.network ||
    FfmpegInstallErrorKind.timeout ||
    FfmpegInstallErrorKind.rateLimited ||
    FfmpegInstallErrorKind.checksumMissing ||
    FfmpegInstallErrorKind.checksumMismatch => true,
    _ => false,
  };

  Future<void> _downloadFromGyan({
    required String zipPath,
    CancelToken? cancelToken,
    void Function(FfmpegInstallStage stage)? onStage,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    required bool retryInitialConnection,
  }) async {
    onStage?.call(FfmpegInstallStage.fetchingChecksum);
    onProgress?.call(0, 0);
    final checksumUri =
        _checksumUriOverride ?? Uri.parse(AppConstants.ffmpegWindowsSha256Url);
    final downloadUri =
        _downloadUriOverride ??
        Uri.parse(AppConstants.ffmpegWindowsDownloadUrl);

    final checksumResult = await HttpSourceSupport.fetchBoundedHttps(
      _client,
      checksumUri,
      maxBytes: AppConstants.ffmpegChecksumMaxBytes,
      timeout: AppConstants.ffmpegChecksumTimeout,
      clock: _clock,
      maxRedirects: AppConstants.httpMaxRedirects,
      headers: const {'User-Agent': AppConstants.appUserAgent},
      validateUri: (target, _, _) => isTrustedDownloadUri(target),
      swallowSendErrors: true,
      swallowStreamErrors: true,
      isCancelled: () => cancelToken?.isCancelled ?? false,
      cancelFuture: cancelToken?.cancelled,
    );

    final String expectedSha256;
    switch (checksumResult) {
      case BoundedFetchHttpError(
        :final statusCode,
        :final retryAfterHeader,
        :final rateLimitRemainingHeader,
      ):
        throw _downloadErrorToInstallException(
          HttpDownloadSupport.httpErrorToException(
            statusCode,
            retryAfterHeader: retryAfterHeader,
            rateLimitRemainingHeader: rateLimitRemainingHeader,
          ),
        );
      case BoundedFetchRejected(:final reason):
        throw _downloadErrorToInstallException(
          HttpDownloadSupport.rejectedFailureToException(reason),
        );
      case BoundedFetchSuccess(:final bytes):
        final parsed = HttpDownloadSupport.parseSha256Text(
          utf8.decode(bytes, allowMalformed: true),
        );
        if (parsed == null) {
          throw const FfmpegInstallException(
            FfmpegInstallErrorKind.checksumMissing,
          );
        }
        expectedSha256 = parsed;
    }

    if (cancelToken?.isCancelled == true) {
      throw const FfmpegInstallException(FfmpegInstallErrorKind.cancelled);
    }

    onStage?.call(FfmpegInstallStage.downloading);
    try {
      await HttpDownloadSupport.downloadToFile(
        client: _client,
        uri: downloadUri,
        targetPath: zipPath,
        maxBytes: AppConstants.ffmpegDownloadMaxBytes,
        timeout: AppConstants.ffmpegDownloadTimeout,
        isTrustedUri: isTrustedDownloadUri,
        headers: const {'User-Agent': AppConstants.appUserAgent},
        maxRedirects: AppConstants.httpMaxRedirects,
        expectedSha256: expectedSha256,
        connectTimeout:
            _downloadConnectTimeoutOverride ??
            AppConstants.httpDownloadConnectTimeout,
        idleTimeout:
            _downloadIdleTimeoutOverride ??
            AppConstants.httpDownloadIdleTimeout,
        maxRetries:
            _downloadMaxRetriesOverride ?? AppConstants.httpDownloadMaxRetries,
        retryInitialConnection: retryInitialConnection,
        clock: _clock,
        cancelToken: cancelToken,
        onProgress: onProgress,
        onVerifying: () => onStage?.call(FfmpegInstallStage.verifyingChecksum),
        delay: _retryDelayOverride,
      );
    } on DownloadException catch (e) {
      throw _downloadErrorToInstallException(e);
    }
  }

  Future<void> _downloadFromGitHubRelease({
    required String zipPath,
    CancelToken? cancelToken,
    void Function(FfmpegInstallStage stage)? onStage,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    required bool retryInitialConnection,
  }) async {
    onStage?.call(FfmpegInstallStage.fetchingChecksum);
    onProgress?.call(0, 0);
    final apiUri =
        _githubReleaseApiUriOverride ??
        Uri.parse(AppConstants.ffmpegWindowsGithubReleaseApiUrl);

    final GitHubRelease? release;
    try {
      release = await GitHubReleaseSupport.fetchLatestRelease(
        client: _client,
        apiUri: apiUri,
        fallbackHtmlUrl: Uri.parse(
          AppConstants.ffmpegWindowsGithubReleasesPageUrl,
        ),
        isTrustedUri: isTrustedDownloadUri,
        timeout: AppConstants.ffmpegReleaseApiTimeout,
        maxBytes: AppConstants.ffmpegReleaseApiMaxBytes,
        maxRedirects: AppConstants.httpMaxRedirects,
        clock: _clock,
        cancelToken: cancelToken,
      );
    } on DownloadException catch (e) {
      throw _downloadErrorToInstallException(e);
    }

    if (release == null) {
      throw const FfmpegInstallException(
        FfmpegInstallErrorKind.checksumMissing,
      );
    }
    final asset = resolveWindowsEssentialsAsset(release);
    if (asset == null) {
      throw const FfmpegInstallException(
        FfmpegInstallErrorKind.checksumMissing,
      );
    }

    if (cancelToken?.isCancelled == true) {
      throw const FfmpegInstallException(FfmpegInstallErrorKind.cancelled);
    }

    onStage?.call(FfmpegInstallStage.downloading);
    try {
      await HttpDownloadSupport.downloadToFile(
        client: _client,
        uri: asset.downloadUrl,
        targetPath: zipPath,
        maxBytes: AppConstants.ffmpegDownloadMaxBytes,
        timeout: AppConstants.ffmpegDownloadTimeout,
        isTrustedUri: isTrustedDownloadUri,
        headers: const {'User-Agent': AppConstants.appUserAgent},
        maxRedirects: AppConstants.httpMaxRedirects,
        expectedSize: asset.size,
        expectedSha256: asset.sha256,
        connectTimeout:
            _downloadConnectTimeoutOverride ??
            AppConstants.httpDownloadConnectTimeout,
        idleTimeout:
            _downloadIdleTimeoutOverride ??
            AppConstants.httpDownloadIdleTimeout,
        maxRetries:
            _downloadMaxRetriesOverride ?? AppConstants.httpDownloadMaxRetries,
        retryInitialConnection: retryInitialConnection,
        clock: _clock,
        cancelToken: cancelToken,
        onProgress: onProgress,
        onVerifying: () => onStage?.call(FfmpegInstallStage.verifyingChecksum),
        delay: _retryDelayOverride,
      );
    } on DownloadException catch (e) {
      throw _downloadErrorToInstallException(e);
    }
  }

  Future<TimedProcessResult> _runTar(String tarExe, List<String> args) =>
      runProcessWithTimeout(
        tarExe,
        args,
        timeout: AppConstants.ffmpegExtractTimeout,
        killGracePeriod: AppConstants.processKillGracePeriod,
        captureStdout: true,
        captureStderr: false,
        startProcess: _startProcess,
      );

  static String _resolveSafeExtractedFile(String extractRoot, String entry) {
    final segments = entry.split('/');
    var current = p.normalize(p.absolute(extractRoot));
    for (final segment in segments) {
      current = p.join(current, segment);
      if (FileSystemEntity.isLinkSync(current)) {
        throw const FfmpegInstallException(
          FfmpegInstallErrorKind.extractFailed,
          'Refusing to follow symbolic link in archive',
        );
      }
    }
    final normalizedRoot = p.normalize(p.absolute(extractRoot));
    if (!p.isWithin(normalizedRoot, current)) {
      throw const FfmpegInstallException(
        FfmpegInstallErrorKind.extractFailed,
        'Archive entry escaped extraction directory',
      );
    }
    if (FileSystemEntity.typeSync(current, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FfmpegInstallException(
        FfmpegInstallErrorKind.extractFailed,
        'Extracted binary is missing or not a regular file',
      );
    }
    return current;
  }

  static FfmpegInstallException _downloadErrorToInstallException(
    DownloadException e,
  ) => FfmpegInstallException(switch (e.kind) {
    DownloadErrorKind.network => FfmpegInstallErrorKind.network,
    DownloadErrorKind.rateLimited => FfmpegInstallErrorKind.rateLimited,
    DownloadErrorKind.unsafeUrl => FfmpegInstallErrorKind.unsafeUrl,
    DownloadErrorKind.tooManyRedirects =>
      FfmpegInstallErrorKind.tooManyRedirects,
    DownloadErrorKind.tooLarge => FfmpegInstallErrorKind.tooLarge,
    DownloadErrorKind.timeout => FfmpegInstallErrorKind.timeout,
    DownloadErrorKind.checksumMismatch =>
      FfmpegInstallErrorKind.checksumMismatch,
    DownloadErrorKind.fileSystem => FfmpegInstallErrorKind.fileSystem,
    DownloadErrorKind.cancelled => FfmpegInstallErrorKind.cancelled,
  }, e.detail);
}
