import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../constants.dart';
import '../../models/app_update_info.dart';
import '../http_source_support.dart';
import '../platform_paths.dart';

/// Structured failure kinds surfaced by [UpdateService].
enum UpdateErrorKind {
  network,
  rateLimited,
  invalidResponse,
  noCompatibleAsset,
  unsafeUrl,
  tooManyRedirects,
  tooLarge,
  timeout,
  checksumMissing,
  checksumMismatch,
  fileSystem,
  launchFailed,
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

/// Platform actions invoked by [UpdateProvider] after downloading or checking.
class UpdatePlatformLauncher {
  const UpdatePlatformLauncher();

  Future<bool> openUrl(Uri uri) async {
    if (!UpdateService.isTrustedUpdateUri(uri)) return false;
    try {
      final ProcessResult result;
      if (Platform.isWindows) {
        result = await Process.run('cmd', ['/c', 'start', '', uri.toString()]);
      } else if (Platform.isMacOS) {
        result = await Process.run('open', [uri.toString()]);
      } else {
        result = await Process.run('xdg-open', [uri.toString()]);
      }
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  Future<bool> revealFile(String filePath) async {
    try {
      if (Platform.isWindows) {
        final normalized = p.windows.normalize(filePath);
        final result = await Process.run('explorer', ['/select,$normalized']);
        // Explorer commonly exits with code 1 even when opening succeeds.
        return result.exitCode == 0 || result.exitCode == 1;
      }
      if (Platform.isMacOS) {
        final result = await Process.run('open', ['-R', filePath]);
        return result.exitCode == 0;
      }
      final result = await Process.run('xdg-open', [
        File(filePath).parent.path,
      ]);
      return result.exitCode == 0;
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

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

class UpdateService {
  UpdateService({
    http.Client? client,
    this.launcher = const UpdatePlatformLauncher(),
    DateTime Function()? clock,
    @visibleForTesting InstallChannel? channelOverride,
    @visibleForTesting String? appImagePathOverride,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _clock = clock ?? DateTime.now,
       _channelOverride = channelOverride,
       _appImagePathOverride = appImagePathOverride;

  final http.Client _client;
  final bool _ownsClient;
  final UpdatePlatformLauncher launcher;
  final DateTime Function() _clock;
  final InstallChannel? _channelOverride;
  final String? _appImagePathOverride;

  static final RegExp _sha256DigestPattern = RegExp(
    r'^sha256:([0-9a-fA-F]{64})$',
  );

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
    final windows = isWindows ?? Platform.isWindows;
    final linux = isLinux ?? Platform.isLinux;
    final env = environment ?? Platform.environment;

    if (windows) {
      final dir = exeDir ?? PlatformPaths.executableDir();
      final uninstallerExists =
          hasUninstaller ??
          File(
            p.join(dir, AppConstants.windowsUninstallerFileName),
          ).existsSync();
      return uninstallerExists
          ? InstallChannel.windowsInstaller
          : InstallChannel.windowsPortable;
    }

    if (linux) {
      final appImage = env['APPIMAGE'];
      if (appImage != null && appImage.trim().isNotEmpty) {
        return InstallChannel.linuxAppImage;
      }
      final dir = exeDir ?? PlatformPaths.executableDir();
      if (PlatformPaths.isSystemLocation(
        dir,
        isLinux: true,
        environment: env,
      )) {
        return InstallChannel.linuxDeb;
      }
      return InstallChannel.linuxTarGz;
    }

    return InstallChannel.unsupported;
  }

  /// Returns the current AppImage file path when running as an AppImage.
  String? currentAppImagePath({Map<String, String>? environment}) {
    if (_appImagePathOverride != null) return _appImagePathOverride;
    final raw = (environment ?? Platform.environment)['APPIMAGE'];
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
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
      try {
        if (await probe.exists()) await probe.delete();
      } on FileSystemException {
        // Ignore cleanup failure for probe file.
      }
    }
  }

  /// Whether [uri] is a safe HTTPS GitHub release/download URL.
  static bool isTrustedUpdateUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    return AppConstants.trustedUpdateDownloadHostSuffixes.any(
      (suffix) => host == suffix || host.endsWith('.$suffix'),
    );
  }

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
    // Remove collapsible SHA-256 blocks that duplicate API metadata.
    text = text.replaceAll(
      RegExp(r'<details\b[^>]*>[\s\S]*?</details>', caseSensitive: false),
      '',
    );
    // Remove HTML comments.
    text = text.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    // Strip the redundant Downloads markdown table section when present.
    text = text.replaceAll(
      RegExp(
        r'^###\s+Downloads\b[\s\S]*?(?=^#{1,3}\s+|(?![\s\S]))',
        multiLine: true,
        caseSensitive: false,
      ),
      '',
    );
    // Convert markdown links `[label](url)` -> `label`.
    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]+\)'),
      (m) => m.group(1) ?? '',
    );
    // Remove inline blockquote disclaimer generated by CI template.
    text = text.replaceAll(
      RegExp(r'^>\s*Unsigned Windows installer.*$', multiLine: true),
      '',
    );
    // Clean excess blank lines.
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

    final rawName = json['name'];
    final rawBody = json['body'];
    final rawPublishedAt = json['published_at'];
    return AppUpdateRelease(
      version: version,
      tagName: tagName.trim(),
      name: rawName is String && rawName.trim().isNotEmpty
          ? rawName.trim()
          : tagName.trim(),
      body: rawBody is String ? rawBody : '',
      htmlUrl: htmlUrl,
      assets: List.unmodifiable(assets),
      publishedAt: rawPublishedAt is String
          ? DateTime.tryParse(rawPublishedAt)?.toUtc()
          : null,
      isPrerelease: json['prerelease'] == true,
    );
  }

  /// Picks the matching release asset for [channel].
  static UpdateAsset? resolveTargetAsset(
    AppUpdateRelease release,
    InstallChannel channel,
  ) {
    final platformToken = switch (channel) {
      InstallChannel.windowsInstaller ||
      InstallChannel.windowsPortable => 'windows-x64',
      InstallChannel.linuxDeb ||
      InstallChannel.linuxAppImage ||
      InstallChannel.linuxTarGz => 'linux-x64',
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
    );

    switch (result) {
      case BoundedFetchHttpError(:final statusCode):
        if (statusCode == 403 || statusCode == 429) {
          throw UpdateException(UpdateErrorKind.rateLimited, '$statusCode');
        }
        throw UpdateException(UpdateErrorKind.network, '$statusCode');
      case BoundedFetchRejected(:final reason):
        return throw switch (reason) {
          BoundedFetchFailure.timeout => const UpdateException(
            UpdateErrorKind.timeout,
          ),
          BoundedFetchFailure.unsafeUri => const UpdateException(
            UpdateErrorKind.unsafeUrl,
          ),
          BoundedFetchFailure.tooManyRedirects => const UpdateException(
            UpdateErrorKind.tooManyRedirects,
          ),
          BoundedFetchFailure.tooLarge => const UpdateException(
            UpdateErrorKind.tooLarge,
          ),
          BoundedFetchFailure.redirectFailed ||
          BoundedFetchFailure.streamError => const UpdateException(
            UpdateErrorKind.network,
          ),
        };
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

  /// Resolves the directory where downloaded update files should be stored.
  Future<Directory> resolveDownloadDirectory({
    required InstallChannel channel,
    String? appImagePath,
  }) async {
    if (channel == InstallChannel.linuxAppImage && appImagePath != null) {
      final parentDir = File(appImagePath).parent.path;
      if (await isDirectoryWritable(parentDir)) {
        return Directory(parentDir);
      }
    }

    if (channel == InstallChannel.windowsInstaller) {
      final dataBase = PlatformPaths.windowsUserDataDir();
      final base = dataBase != null
          ? p.join(
              dataBase,
              AppConstants.appName,
              AppConstants.updateCacheFolderName,
            )
          : p.join(
              Directory.systemTemp.path,
              AppConstants.appName,
              AppConstants.updateCacheFolderName,
            );
      final dir = Directory(base);
      await dir.create(recursive: true);
      return dir;
    }

    final downloads = userDownloadsDirectory();
    if (downloads != null) {
      try {
        final dir = Directory(downloads);
        if (await dir.exists()) return dir;
      } on FileSystemException {
        // Fall back to temp directory below.
      }
    }
    final fallback = Directory(
      p.join(
        Directory.systemTemp.path,
        AppConstants.appName,
        AppConstants.updateCacheFolderName,
      ),
    );
    await fallback.create(recursive: true);
    return fallback;
  }

  /// Best-effort lookup of the OS Downloads folder.
  @visibleForTesting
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
      final xdg = env['XDG_DOWNLOAD_DIR'];
      if (xdg != null && p.isAbsolute(xdg)) return xdg;
      final home = env['HOME'];
      if (home != null && home.isNotEmpty) {
        return p.join(home, 'Downloads');
      }
      return null;
    }
    final home = env['HOME'];
    return home != null && home.isNotEmpty ? p.join(home, 'Downloads') : null;
  }

  /// Streams [asset] to [targetDirectory], verifying SHA-256 while writing.
  Future<String> downloadAsset(
    UpdateAsset asset, {
    required Directory targetDirectory,
    required bool requireSha256,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onVerifying,
    bool Function()? isCancelled,
  }) async {
    final safeName = sanitizeAssetFileName(asset.name);
    if (safeName == null) {
      throw const UpdateException(UpdateErrorKind.invalidResponse);
    }
    if (requireSha256 && !asset.hasSha256) {
      throw const UpdateException(UpdateErrorKind.checksumMissing);
    }
    if (asset.size > AppConstants.updateAssetMaxBytes) {
      throw const UpdateException(UpdateErrorKind.tooLarge);
    }

    try {
      await targetDirectory.create(recursive: true);
    } on FileSystemException catch (e) {
      throw UpdateException(UpdateErrorKind.fileSystem, e.message);
    }

    final finalPath = p.join(targetDirectory.path, safeName);
    final partFile = File('$finalPath${AppConstants.updatePartFileSuffix}');

    final response = await _openDownloadStream(
      asset.downloadUrl,
      isCancelled: isCancelled,
    );

    final totalBytes =
        response.contentLength != null && response.contentLength! > 0
        ? response.contentLength!
        : asset.size;
    if (totalBytes > AppConstants.updateAssetMaxBytes) {
      await HttpSourceSupport.cancelStream(response.stream);
      throw const UpdateException(UpdateErrorKind.tooLarge);
    }

    IOSink? sink;
    var received = 0;
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    var completed = false;
    final deadline = _clock().add(AppConstants.updateDownloadTimeout);

    try {
      sink = partFile.openWrite();
      await for (final chunk in response.stream) {
        if (isCancelled?.call() == true) {
          throw const UpdateException(UpdateErrorKind.cancelled);
        }
        if (_clock().isAfter(deadline)) {
          throw const UpdateException(UpdateErrorKind.timeout);
        }
        received += chunk.length;
        if (received > AppConstants.updateAssetMaxBytes) {
          throw const UpdateException(UpdateErrorKind.tooLarge);
        }
        hasher.add(chunk);
        sink.add(chunk);
        onProgress?.call(received, totalBytes);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      onVerifying?.call();
      hasher.close();
      final actualHex = digestSink.value?.toString().toLowerCase();
      if (asset.hasSha256 && actualHex != asset.sha256) {
        throw const UpdateException(UpdateErrorKind.checksumMismatch);
      }
      if (requireSha256 && actualHex == null) {
        throw const UpdateException(UpdateErrorKind.checksumMissing);
      }

      final finalFile = File(finalPath);
      if (Platform.isWindows && await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(finalPath);
      completed = true;
      return finalPath;
    } on UpdateException {
      rethrow;
    } on FileSystemException catch (e) {
      throw UpdateException(UpdateErrorKind.fileSystem, e.message);
    } on Object catch (e) {
      throw UpdateException(UpdateErrorKind.network, e.toString());
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } on Object {
          // Best-effort close.
        }
      }
      if (!completed) {
        await _tryDelete(partFile);
      }
    }
  }

  Future<http.StreamedResponse> _openDownloadStream(
    Uri initialUri, {
    bool Function()? isCancelled,
  }) async {
    var currentUri = initialUri;
    final deadline = _clock().add(AppConstants.updateDownloadTimeout);

    for (
      var redirects = 0;
      redirects <= AppConstants.updateMaxRedirects;
      redirects++
    ) {
      if (isCancelled?.call() == true) {
        throw const UpdateException(UpdateErrorKind.cancelled);
      }
      if (!isTrustedUpdateUri(currentUri)) {
        throw const UpdateException(UpdateErrorKind.unsafeUrl);
      }
      final remaining = deadline.difference(_clock());
      if (remaining <= Duration.zero) {
        throw const UpdateException(UpdateErrorKind.timeout);
      }

      final request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..headers['User-Agent'] = AppConstants.appUserAgent;
      final http.StreamedResponse response;
      try {
        response = await _client.send(request).timeout(remaining);
      } on TimeoutException {
        throw const UpdateException(UpdateErrorKind.timeout);
      } on Object catch (e) {
        throw UpdateException(UpdateErrorKind.network, e.toString());
      }

      if (HttpSourceSupport.defaultRedirectStatusCodes.contains(
        response.statusCode,
      )) {
        final location = response.headers['location']?.trim();
        await HttpSourceSupport.cancelStream(response.stream);
        if (location == null || location.isEmpty) {
          throw const UpdateException(UpdateErrorKind.network);
        }
        if (redirects == AppConstants.updateMaxRedirects) {
          throw const UpdateException(UpdateErrorKind.tooManyRedirects);
        }
        final next = Uri.tryParse(currentUri.resolve(location).toString());
        if (next == null) {
          throw const UpdateException(UpdateErrorKind.unsafeUrl);
        }
        currentUri = next;
        continue;
      }

      if (response.statusCode != 200) {
        await HttpSourceSupport.cancelStream(response.stream);
        if (response.statusCode == 403 || response.statusCode == 429) {
          throw UpdateException(
            UpdateErrorKind.rateLimited,
            '${response.statusCode}',
          );
        }
        throw UpdateException(
          UpdateErrorKind.network,
          '${response.statusCode}',
        );
      }
      return response;
    }
    throw const UpdateException(UpdateErrorKind.tooManyRedirects);
  }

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
    final targetDir = File(appImagePath).parent.path;
    final downloadedFile = File(downloadedPath);
    final needsCopy =
        p.normalize(downloadedFile.parent.path) != p.normalize(targetDir);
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
      if (!replaced && needsCopy) {
        await _tryDelete(stagedFile);
      }
    }
  }

  static Future<void> _tryDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }
}
