import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../constants.dart';
import '../models/app_update_info.dart';
import 'http_download_support.dart';
import 'http_source_support.dart';
import 'platform_launcher.dart';
import 'platform_paths.dart';
import 'system_proxy_resolver.dart';

export 'http_download_support.dart' show CancelToken;

/// Structured failure kinds surfaced by [UpdateService].
enum UpdateErrorKind {
  network,
  rateLimited,
  invalidResponse,
  unsafeUrl,
  tooManyRedirects,
  tooLarge,
  timeout,
  checksumMissing,
  checksumMismatch,
  fileSystem,
  launchFailed,
  busyTasks,
  cancelled,
}

class UpdateException implements Exception {
  const UpdateException(this.kind, [this.detail]);

  final UpdateErrorKind kind;
  final String? detail;

  @override
  String toString() => detail == null
      ? 'UpdateException($kind)'
      : 'UpdateException($kind: $detail)';
}

/// Cooperative cancellation handle that aborts active stream downloads immediately.
typedef UpdateCancelToken = CancelToken;

/// Resolved destination directory and whether direct AppImage replacement applies.
typedef DownloadDestination = ({
  Directory directory,
  bool canDirectApplyAppImage,
});

/// Platform actions invoked by [UpdateProvider] after downloading or checking.
class UpdatePlatformLauncher {
  const UpdatePlatformLauncher();

  Future<bool> openUrl(Uri uri) {
    if (!UpdateService.isTrustedUpdateUri(uri)) return Future.value(false);
    return PlatformLauncher.openExternalUrl(uri);
  }

  Future<bool> revealFile(String filePath) {
    return PlatformLauncher.openInFileManager(filePath, selectFile: true);
  }

  Future<bool> copyToClipboard(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } on Object {
      return false;
    }
  }

  Future<bool> launchWindowsInstaller(String installerPath) async {
    try {
      await Process.start(
        installerPath,
        AppConstants.windowsInstallerSilentArgs,
        mode: ProcessStartMode.detached,
      );
      return true;
    } on Object {
      return false;
    }
  }

  Future<bool> launchExecutable(String executablePath) async {
    try {
      await Process.start(
        executablePath,
        const [],
        mode: ProcessStartMode.detached,
      );
      return true;
    } on Object {
      return false;
    }
  }

  void exitApp() {
    exit(0);
  }
}

class UpdateService {
  UpdateService({
    http.Client? client,
    this.launcher = const UpdatePlatformLauncher(),
    DateTime Function()? clock,
    SystemProxyResolver? proxyResolver,
    @visibleForTesting InstallChannel? channelOverride,
    @visibleForTesting String? appImagePathOverride,
    @visibleForTesting Map<String, String>? environmentOverride,
    @visibleForTesting bool? isWindowsOverride,
    @visibleForTesting bool? isLinuxOverride,
  }) : _proxyResolver = client == null
           ? (proxyResolver ?? SystemProxyResolver())
           : null,
       _ownsClient = client == null,
       _clock = clock ?? DateTime.now,
       _channelOverride = channelOverride,
       _appImagePathOverride = appImagePathOverride,
       _environmentOverride = environmentOverride,
       _isWindowsOverride = isWindowsOverride,
       _isLinuxOverride = isLinuxOverride {
    _client = client ?? _proxyResolver!.createHttpClient();
  }

  late final http.Client _client;
  final SystemProxyResolver? _proxyResolver;
  final bool _ownsClient;
  final UpdatePlatformLauncher launcher;
  final DateTime Function() _clock;
  final InstallChannel? _channelOverride;
  final String? _appImagePathOverride;
  final Map<String, String>? _environmentOverride;
  final bool? _isWindowsOverride;
  final bool? _isLinuxOverride;
  InstallChannel? _cachedInstallChannel;

  static final RegExp _sha256DigestPattern = RegExp(
    r'^sha256:([0-9a-fA-F]{64})$',
  );

  static String appImageStagingFileName(String assetName) =>
      '$assetName${AppConstants.updateAppImageStagingSuffix}';

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Detects how the current binary was installed/packaged.
  InstallChannel detectInstallChannel({
    bool? isWindows,
    bool? isLinux,
    String? exeDir,
    Map<String, String>? environment,
    bool? hasUninstaller,
  }) {
    if (_channelOverride != null) return _channelOverride;
    final useCache =
        isWindows == null &&
        isLinux == null &&
        exeDir == null &&
        environment == null &&
        hasUninstaller == null;
    if (useCache && _cachedInstallChannel != null) {
      return _cachedInstallChannel!;
    }
    final windows = isWindows ?? Platform.isWindows;
    final linux = isLinux ?? Platform.isLinux;
    final env = environment ?? Platform.environment;

    final InstallChannel resolved;
    if (windows) {
      final dir = exeDir ?? PlatformPaths.executableDir();
      final uninstallerExists =
          hasUninstaller ??
          File(
            p.join(dir, AppConstants.windowsUninstallerFileName),
          ).existsSync();
      resolved = uninstallerExists
          ? InstallChannel.windowsInstaller
          : InstallChannel.windowsPortable;
    } else if (linux) {
      final appImage = env['APPIMAGE'];
      if (appImage != null && appImage.trim().isNotEmpty) {
        resolved = InstallChannel.linuxAppImage;
      } else {
        final dir = exeDir ?? PlatformPaths.executableDir();
        resolved =
            PlatformPaths.isSystemLocation(dir, isLinux: true, environment: env)
            ? InstallChannel.linuxDeb
            : InstallChannel.linuxTarGz;
      }
    } else {
      resolved = InstallChannel.unsupported;
    }
    if (useCache) {
      _cachedInstallChannel = resolved;
    }
    return resolved;
  }

  /// Returns the exact AppImage file path when running as an AppImage.
  String? currentAppImagePath({Map<String, String>? environment}) {
    if (_appImagePathOverride != null) return _appImagePathOverride;
    final raw = (environment ?? Platform.environment)['APPIMAGE'];
    if (raw == null || raw.trim().isEmpty) return null;
    return raw;
  }

  /// Formats an ISO-8601 UTC timestamp for display in [localeName].
  static String formatLastChecked(String isoUtc, String localeName) {
    final dt = DateTime.tryParse(isoUtc)?.toLocal();
    if (dt == null) return isoUtc;
    return DateFormat('yyyy-MM-dd HH:mm', localeName).format(dt);
  }

  /// Checks whether [dirPath] accepts creating and removing a temporary file.
  Future<bool> isDirectoryWritable(String dirPath) async {
    final probe = File(
      p.join(
        dirPath,
        '.bragimint_write_probe_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      await probe.writeAsString('', flush: false);
      return true;
    } on FileSystemException {
      return false;
    } finally {
      await _tryDelete(probe);
    }
  }

  /// Whether [uri] is a safe HTTPS GitHub release/download URL.
  static bool isTrustedUpdateUri(Uri uri) =>
      HttpDownloadSupport.isTrustedHttpsUri(
        uri,
        AppConstants.trustedUpdateDownloadHostSuffixes,
      );

  /// Validates a release asset filename to prevent path traversal.
  static String? sanitizeAssetFileName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') return null;
    if (trimmed.contains('/') || trimmed.contains(r'\')) return null;
    if (p.basename(trimmed) != trimmed) return null;
    if (AppConstants.invalidFilenameChars.hasMatch(trimmed)) return null;
    return trimmed;
  }

  /// Escapes [filePath] with POSIX single quotes for `sudo apt install`.
  static String buildDebInstallCommand(String filePath) {
    final escaped = filePath.replaceAll("'", r"'\''");
    return "sudo apt install '$escaped'";
  }

  /// Extracts a concise display summary from a GitHub Release Markdown body.
  static String summarizeReleaseNotes(String rawBody) {
    var text = rawBody.replaceAll('\r\n', '\n');
    text = text.replaceAll(
      RegExp(r'<details\b[^>]*>[\s\S]*?</details>', caseSensitive: false),
      '',
    );
    text = text.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    text = text.replaceAll(
      RegExp(
        r'^###\s+Downloads\b[\s\S]*?(?=^#{1,3}\s+|(?![\s\S]))',
        multiLine: true,
        caseSensitive: false,
      ),
      '',
    );
    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]+\)'),
      (m) => m.group(1) ?? '',
    );
    text = text.replaceAll(
      RegExp(
        r'^>\s*(?:-\s*)?(?:Unsigned Windows installer|Windows installer is unsigned|FFmpeg is not bundled).*$',
        multiLine: true,
        caseSensitive: false,
      ),
      '',
    );
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    return text;
  }

  /// Parses GitHub's `/releases/latest` JSON payload into [AppUpdateRelease].
  static AppUpdateRelease? parseReleaseJson(Map<String, dynamic> json) {
    if (json['draft'] == true) return null;
    final tagName = json['tag_name'];
    if (tagName is! String) return null;
    final version = AppVersion.tryParse(tagName);
    if (version == null) return null;

    final rawHtmlUrl = json['html_url'];
    final parsedHtmlUrl = rawHtmlUrl is String
        ? Uri.tryParse(rawHtmlUrl)
        : null;
    final htmlUrl = parsedHtmlUrl != null && isTrustedUpdateUri(parsedHtmlUrl)
        ? parsedHtmlUrl
        : Uri.parse(AppConstants.githubReleasesLatestPageUrl);

    final rawAssets = json['assets'];
    final assets = <UpdateAsset>[];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        if (item is! Map<String, dynamic>) continue;
        final state = item['state'];
        if (state is String && state != 'uploaded') continue;
        final rawName = item['name'];
        final rawUrl = item['browser_download_url'];
        final rawSize = item['size'];
        if (rawName is! String || rawUrl is! String || rawSize is! int) {
          continue;
        }
        if (rawSize <= 0) continue;
        final safeName = sanitizeAssetFileName(rawName);
        if (safeName == null) continue;
        final uri = Uri.tryParse(rawUrl);
        if (uri == null || !isTrustedUpdateUri(uri)) continue;

        String? sha256Hex;
        final digest = item['digest'];
        if (digest is String) {
          final match = _sha256DigestPattern.firstMatch(digest.trim());
          sha256Hex = match?.group(1)?.toLowerCase();
        }
        assets.add(
          UpdateAsset(
            name: safeName,
            downloadUrl: uri,
            size: rawSize,
            sha256: sha256Hex,
          ),
        );
      }
    }

    final rawBody = json['body'];
    return AppUpdateRelease(
      version: version,
      body: rawBody is String ? rawBody : '',
      htmlUrl: htmlUrl,
      assets: List.unmodifiable(assets),
    );
  }

  /// Picks the matching release asset for [channel].
  static UpdateAsset? resolveTargetAsset(
    AppUpdateRelease release,
    InstallChannel channel,
  ) {
    final platformToken = switch (channel) {
      InstallChannel.windowsInstaller || InstallChannel.windowsPortable =>
        AppConstants.updateAssetPlatformWindowsX64,
      InstallChannel.linuxDeb ||
      InstallChannel.linuxAppImage ||
      InstallChannel.linuxTarGz => AppConstants.updateAssetPlatformLinuxX64,
      InstallChannel.unsupported => null,
    };
    final suffix = switch (channel) {
      InstallChannel.windowsInstaller =>
        AppConstants.updateWindowsInstallerAssetSuffix,
      InstallChannel.windowsPortable =>
        AppConstants.updateWindowsPortableAssetSuffix,
      InstallChannel.linuxDeb => AppConstants.updateLinuxDebAssetSuffix,
      InstallChannel.linuxAppImage =>
        AppConstants.updateLinuxAppImageAssetSuffix,
      InstallChannel.linuxTarGz => AppConstants.updateLinuxTarGzAssetSuffix,
      InstallChannel.unsupported => null,
    };
    if (platformToken == null || suffix == null) return null;

    final lowerSuffix = suffix.toLowerCase();
    for (final asset in release.assets) {
      final lowerName = asset.name.toLowerCase();
      if (lowerName.contains(platformToken) &&
          lowerName.endsWith(lowerSuffix)) {
        return asset;
      }
    }
    return null;
  }

  /// Fetches metadata for the latest published GitHub Release.
  Future<AppUpdateRelease> fetchLatestRelease() async {
    await _proxyResolver?.refresh();
    final uri = Uri.parse(AppConstants.githubLatestReleaseApiUrl);
    final result = await HttpSourceSupport.fetchBoundedHttps(
      _client,
      uri,
      maxBytes: AppConstants.updateApiMaxBytes,
      timeout: AppConstants.updateApiTimeout,
      clock: _clock,
      maxRedirects: AppConstants.updateMaxRedirects,
      headers: const {
        'Accept': AppConstants.githubApiAcceptHeader,
        'X-GitHub-Api-Version': AppConstants.githubApiVersionHeader,
        'User-Agent': AppConstants.appUserAgent,
      },
      validateUri: (target, _, _) => isTrustedUpdateUri(target),
      swallowStreamErrors: true,
      swallowSendErrors: true,
    );

    switch (result) {
      case BoundedFetchHttpError(
        :final statusCode,
        :final retryAfterHeader,
        :final rateLimitRemainingHeader,
      ):
        throw _httpErrorToException(
          statusCode,
          retryAfterHeader: retryAfterHeader,
          rateLimitRemainingHeader: rateLimitRemainingHeader,
        );
      case BoundedFetchRejected(:final reason):
        throw _rejectedFailureToException(reason);
      case BoundedFetchSuccess(:final bytes):
        final json = HttpSourceSupport.tryDecodeJsonObject(bytes);
        if (json == null) {
          throw const UpdateException(UpdateErrorKind.invalidResponse);
        }
        final release = parseReleaseJson(json);
        if (release == null) {
          throw const UpdateException(UpdateErrorKind.invalidResponse);
        }
        return release;
    }
  }

  /// Resolves the download destination and reports whether AppImage direct
  /// replacement is actually available right now.
  Future<DownloadDestination> resolveDownloadDirectory({
    required InstallChannel channel,
    String? appImagePath,
  }) async {
    if (channel == InstallChannel.linuxAppImage && appImagePath != null) {
      final parentDir = p.dirname(appImagePath);
      if (await isDirectoryWritable(parentDir)) {
        return (directory: Directory(parentDir), canDirectApplyAppImage: true);
      }
    }

    final env = _environmentOverride ?? Platform.environment;
    final isWindows = _isWindowsOverride ?? Platform.isWindows;
    final isLinux = _isLinuxOverride ?? Platform.isLinux;

    if (channel == InstallChannel.windowsInstaller) {
      final dataBase = PlatformPaths.windowsUserDataDir(environment: env);
      final dir = dataBase != null
          ? await _ensureDirectory(
              Directory(
                p.join(
                  dataBase,
                  AppConstants.appName,
                  AppConstants.updateCacheFolderName,
                ),
              ),
            )
          : await _createPrivateTempDir(Directory.systemTemp);
      return (directory: dir, canDirectApplyAppImage: false);
    }

    final downloads = PlatformPaths.userDownloadsDirectory(
      isWindows: isWindows,
      isLinux: isLinux,
      environment: env,
    );
    if (downloads != null) {
      try {
        final dir = Directory(downloads);
        if (await dir.exists()) {
          return (directory: dir, canDirectApplyAppImage: false);
        }
      } on FileSystemException {
        // Fall back to private cache/temp directory below.
      }
    }
    if (isLinux) {
      final cacheBase = PlatformPaths.xdgDir(
        'XDG_CACHE_HOME',
        '.cache',
        environment: env,
      );
      if (cacheBase != null) {
        final cacheDir = await _ensureDirectory(
          Directory(
            p.join(
              cacheBase,
              AppConstants.appName,
              AppConstants.updateCacheFolderName,
            ),
          ),
        );
        return (directory: cacheDir, canDirectApplyAppImage: false);
      }
    }
    final fallback = await _createPrivateTempDir(Directory.systemTemp);
    return (directory: fallback, canDirectApplyAppImage: false);
  }

  static Future<Directory> _ensureDirectory(Directory dir) async {
    try {
      await dir.create(recursive: true);
      return dir;
    } on FileSystemException catch (e) {
      throw UpdateException(UpdateErrorKind.fileSystem, e.message);
    }
  }

  static Future<Directory> _createPrivateTempDir(Directory tempBase) async {
    try {
      return await tempBase.createTemp('bragimint_update_');
    } on FileSystemException catch (e) {
      throw UpdateException(UpdateErrorKind.fileSystem, e.message);
    }
  }

  /// Best-effort lookup of the OS Downloads folder on supported desktop platforms.
  @visibleForTesting
  static String? userDownloadsDirectory({
    bool? isWindows,
    bool? isLinux,
    Map<String, String>? environment,
  }) => PlatformPaths.userDownloadsDirectory(
    isWindows: isWindows,
    isLinux: isLinux,
    environment: environment,
  );

  /// Streams [asset] to [targetDirectory], verifying SHA-256 while writing.
  ///
  /// Uses a chunked `StreamSubscription` with a shared deadline timer and
  /// [cancelToken] so stalled connections abort immediately on timeout/cancel.
  Future<String> downloadAsset(
    UpdateAsset asset, {
    required Directory targetDirectory,
    required bool requireSha256,
    String? targetFileName,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onVerifying,
    UpdateCancelToken? cancelToken,
  }) async {
    final safeName = sanitizeAssetFileName(targetFileName ?? asset.name);
    if (safeName == null) {
      throw const UpdateException(UpdateErrorKind.invalidResponse);
    }
    if (cancelToken?.isCancelled == true) {
      throw const UpdateException(UpdateErrorKind.cancelled);
    }
    if (requireSha256 && !asset.hasSha256) {
      throw const UpdateException(UpdateErrorKind.checksumMissing);
    }
    if (asset.size > AppConstants.updateAssetMaxBytes) {
      throw const UpdateException(UpdateErrorKind.tooLarge);
    }

    await _ensureDirectory(targetDirectory);
    final finalPath = p.join(targetDirectory.path, safeName);
    await _proxyResolver?.refresh();

    try {
      return await HttpDownloadSupport.downloadToFile(
        client: _client,
        uri: asset.downloadUrl,
        targetPath: finalPath,
        maxBytes: AppConstants.updateAssetMaxBytes,
        timeout: AppConstants.updateDownloadTimeout,
        isTrustedUri: isTrustedUpdateUri,
        headers: const {'User-Agent': AppConstants.appUserAgent},
        maxRedirects: AppConstants.updateMaxRedirects,
        expectedSize: asset.size,
        expectedSha256: asset.sha256,
        partFileSuffix: AppConstants.updatePartFileSuffix,
        clock: _clock,
        cancelToken: cancelToken,
        onProgress: onProgress,
        onVerifying: onVerifying,
      );
    } on DownloadException catch (e) {
      throw _downloadErrorToUpdateException(e);
    }
  }

  /// Verifies a cached file's SHA-256 digest before reusing it.
  ///
  /// Returns `true` when the regular file matches [expectedSha256], `false`
  /// when the path is a symbolic link or fails verification (removing a
  /// mismatched regular file), and `null` when the file no longer exists.
  Future<bool?> verifyCachedFileSha256(
    String filePath,
    String expectedSha256,
  ) => HttpDownloadSupport.verifyFileSha256(
    filePath,
    expectedSha256,
    deleteOnMismatch: true,
  );

  /// Atomically replaces the running AppImage with [downloadedPath].
  ///
  /// Uses a same-directory staging file and `chmod +x` before `rename()` so
  /// the live binary is never partially overwritten.
  Future<void> applyAppImageUpdate({
    required String downloadedPath,
    required String appImagePath,
    @visibleForTesting
    Future<ProcessResult> Function(String executable, List<String> arguments)?
    runProcess,
  }) async {
    final targetDir = p.dirname(appImagePath);
    final downloadedFile = File(downloadedPath);
    final needsCopy =
        p.normalize(p.dirname(downloadedPath)) != p.normalize(targetDir);
    final stagedFile = needsCopy
        ? File('$appImagePath${AppConstants.updatePartFileSuffix}')
        : downloadedFile;

    var replaced = false;
    try {
      if (needsCopy) {
        await downloadedFile.copy(stagedFile.path);
      }
      final exec = runProcess ?? Process.run;
      final chmod = await exec('chmod', ['+x', stagedFile.path]);
      if (chmod.exitCode != 0) {
        throw UpdateException(
          UpdateErrorKind.fileSystem,
          'chmod failed (${chmod.exitCode})',
        );
      }
      await stagedFile.rename(appImagePath);
      replaced = true;
      if (needsCopy) {
        await _tryDelete(downloadedFile);
      }
    } on UpdateException {
      rethrow;
    } on FileSystemException catch (e) {
      throw UpdateException(UpdateErrorKind.fileSystem, e.message);
    } finally {
      if (!replaced &&
          p.normalize(stagedFile.path) != p.normalize(appImagePath)) {
        await _tryDelete(stagedFile);
      }
    }
  }

  static UpdateException _downloadErrorToUpdateException(DownloadException e) =>
      UpdateException(switch (e.kind) {
        DownloadErrorKind.network => UpdateErrorKind.network,
        DownloadErrorKind.rateLimited => UpdateErrorKind.rateLimited,
        DownloadErrorKind.unsafeUrl => UpdateErrorKind.unsafeUrl,
        DownloadErrorKind.tooManyRedirects => UpdateErrorKind.tooManyRedirects,
        DownloadErrorKind.tooLarge => UpdateErrorKind.tooLarge,
        DownloadErrorKind.timeout => UpdateErrorKind.timeout,
        DownloadErrorKind.checksumMismatch => UpdateErrorKind.checksumMismatch,
        DownloadErrorKind.fileSystem => UpdateErrorKind.fileSystem,
        DownloadErrorKind.cancelled => UpdateErrorKind.cancelled,
      }, e.detail);

  static UpdateException _httpErrorToException(
    int statusCode, {
    String? retryAfterHeader,
    String? rateLimitRemainingHeader,
  }) => _downloadErrorToUpdateException(
    HttpDownloadSupport.httpErrorToException(
      statusCode,
      retryAfterHeader: retryAfterHeader,
      rateLimitRemainingHeader: rateLimitRemainingHeader,
    ),
  );

  static UpdateException _rejectedFailureToException(
    BoundedFetchFailure reason,
  ) => _downloadErrorToUpdateException(
    HttpDownloadSupport.rejectedFailureToException(reason),
  );

  static Future<void> _tryDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }
}
