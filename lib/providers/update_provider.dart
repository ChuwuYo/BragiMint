import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../constants.dart';
import '../models/app_update_info.dart';
import '../services/update_service.dart';

class UpdateProvider extends ChangeNotifier {
  UpdateProvider({
    UpdateService? service,
    String currentVersion = AppConstants.appVersion,
    DateTime Function()? clock,
    Future<bool> Function()? beforeExit,
    bool Function()? hasActiveTasks,
  }) : _service = service ?? UpdateService(),
       _currentVersionRaw = currentVersion,
       _clock = clock ?? DateTime.now,
       _beforeExit = beforeExit,
       _hasActiveTasks = hasActiveTasks;

  final UpdateService _service;
  final String _currentVersionRaw;
  final DateTime Function() _clock;
  final Future<bool> Function()? _beforeExit;
  final bool Function()? _hasActiveTasks;

  bool _autoCheckUpdates = AppConstants.defaultAutoCheckUpdates;
  String? _lastUpdateCheckAt;
  String? _skippedUpdateVersion;

  UpdateCheckStatus _status = UpdateCheckStatus.idle;
  UpdateActionState _actionState = UpdateActionState.idle;
  AppUpdateRelease? _availableRelease;
  String _availableReleaseNotes = '';
  UpdateAsset? _targetAsset;
  bool _canAutoApplyAppImage = false;
  double _downloadProgress = 0;
  int _downloadedBytes = 0;
  int _totalBytes = 0;
  String? _downloadedFilePath;
  String? _verifiedInstallerPath;
  ({String name, int size, String sha256})? _verifiedInstallerKey;
  AppUpdateRelease? _installedAppImageRelease;
  UpdateErrorKind? _errorKind;
  bool _isRestarting = false;
  int _downloadGeneration = 0;
  UpdateCancelToken? _activeCancelToken;
  DateTime? _lastProgressNotifyAt;
  double _lastNotifiedProgress = 0;
  bool _disposed = false;
  Future<void>? _activeCheck;

  InstallChannel get installChannel => _service.detectInstallChannel();

  String get currentVersion => _currentVersionRaw;

  bool get autoCheckUpdates => _autoCheckUpdates;

  String? get lastUpdateCheckAt => _lastUpdateCheckAt;

  String? get skippedUpdateVersion => _skippedUpdateVersion;

  UpdateCheckStatus get status => _status;

  UpdateActionState get actionState => _actionState;

  AppUpdateRelease? get availableRelease => _availableRelease;

  /// Pre-summarized release notes cached when [_availableRelease] changes.
  String get availableReleaseNotes => _availableReleaseNotes;

  UpdateAsset? get targetAsset => _targetAsset;

  bool get canAutoApplyAppImage => _canAutoApplyAppImage;

  /// Whether the current channel supports direct install/replace inside the app.
  bool get supportsDirectApply => switch (installChannel) {
    InstallChannel.windowsInstaller => true,
    InstallChannel.linuxAppImage => _canAutoApplyAppImage,
    _ => false,
  };

  double get downloadProgress => _downloadProgress;

  int get downloadedBytes => _downloadedBytes;

  int get totalBytes => _totalBytes;

  String? get downloadedFilePath => _downloadedFilePath;

  UpdateErrorKind? get errorKind => _errorKind;

  bool get isChecking => _status == UpdateCheckStatus.checking;

  bool get isRestarting => _isRestarting;

  bool get isActionBusy =>
      _actionState == UpdateActionState.downloading ||
      _actionState == UpdateActionState.verifying ||
      _actionState == UpdateActionState.installing ||
      _isRestarting;

  bool get hasAvailableUpdate =>
      _status == UpdateCheckStatus.available && _availableRelease != null;

  bool get isCurrentUpdateSkipped {
    final version = _availableRelease?.version.normalized;
    return version != null && _skippedUpdateVersion == version;
  }

  /// Controls the subtle dot badge on the Settings navigation item.
  bool get hasUnseenUpdate => hasAvailableUpdate && !isCurrentUpdateSkipped;

  String? get debInstallCommand {
    if (installChannel != InstallChannel.linuxDeb ||
        _downloadedFilePath == null) {
      return null;
    }
    return UpdateService.buildDebInstallCommand(_downloadedFilePath!);
  }

  void setAutoCheckUpdates(bool value) {
    if (_autoCheckUpdates == value) return;
    _autoCheckUpdates = value;
    _notifySafely();
  }

  void setLastUpdateCheckAt(String? isoUtc) {
    final normalized = isoUtc != null && isoUtc.trim().isNotEmpty
        ? DateTime.tryParse(isoUtc.trim())?.toUtc().toIso8601String()
        : null;
    if (_lastUpdateCheckAt == normalized) return;
    _lastUpdateCheckAt = normalized;
    _notifySafely();
  }

  void setSkippedUpdateVersion(String? version) {
    final normalized = version?.trim();
    var next = normalized == null || normalized.isEmpty ? null : normalized;
    if (next != null) {
      final skipped = AppVersion.tryParse(next);
      final current = AppVersion.tryParse(_currentVersionRaw);
      if (skipped != null && current != null && !skipped.isNewerThan(current)) {
        next = null;
      }
    }
    if (_skippedUpdateVersion == next) return;
    _skippedUpdateVersion = next;
    _notifySafely();
  }

  void skipCurrentUpdate() {
    final version = _availableRelease?.version.normalized;
    if (version == null) return;
    _skippedUpdateVersion = version;
    _notifySafely();
  }

  void clearSkippedVersion() {
    if (_skippedUpdateVersion == null) return;
    _skippedUpdateVersion = null;
    _notifySafely();
  }

  /// Runs a silent background update check when enabled and past the throttle interval.
  Future<void> maybeAutoCheckOnStartup() async {
    if (!_autoCheckUpdates || _disposed || isActionBusy) return;
    if (_lastUpdateCheckAt != null) {
      final last = DateTime.tryParse(_lastUpdateCheckAt!);
      if (last != null) {
        final elapsed = _clock().toUtc().difference(last.toUtc());
        if (!elapsed.isNegative &&
            elapsed < AppConstants.updateAutoCheckInterval) {
          return;
        }
      }
    }
    await checkForUpdates(manual: false);
  }

  Future<void> checkForUpdates({bool manual = true}) {
    if (isActionBusy) return Future.value();
    final ongoing = _activeCheck;
    if (ongoing != null) return ongoing;
    final future = _performCheck(manual: manual);
    _activeCheck = future;
    future.whenComplete(() {
      if (identical(_activeCheck, future)) {
        _activeCheck = null;
      }
    });
    return future;
  }

  Future<void> _performCheck({required bool manual}) async {
    if (_disposed || isActionBusy) return;
    final generationAtStart = _downloadGeneration;
    _status = UpdateCheckStatus.checking;
    _errorKind = null;
    if (manual && _actionState != UpdateActionState.readyToRestart) {
      _actionState = UpdateActionState.idle;
    }
    _notifySafely();

    final current = AppVersion.tryParse(_currentVersionRaw);
    if (current == null) {
      _status = manual ? UpdateCheckStatus.error : UpdateCheckStatus.idle;
      _errorKind = manual ? UpdateErrorKind.invalidResponse : null;
      _notifySafely();
      return;
    }

    try {
      final release = await _service.fetchLatestRelease();
      if (_disposed ||
          isActionBusy ||
          generationAtStart != _downloadGeneration) {
        return;
      }
      _lastUpdateCheckAt = _clock().toUtc().toIso8601String();

      if (_actionState == UpdateActionState.readyToRestart &&
          _installedAppImageRelease != null) {
        _setAvailableRelease(_installedAppImageRelease);
        _status = UpdateCheckStatus.available;
        _errorKind = null;
        _notifySafely();
        return;
      }

      if (release.version.isNewerThan(current)) {
        final channel = installChannel;
        final appImagePath = channel == InstallChannel.linuxAppImage
            ? _service.currentAppImagePath()
            : null;
        var writableAppImage = false;
        if (channel == InstallChannel.linuxAppImage && appImagePath != null) {
          writableAppImage = await _service.isDirectoryWritable(
            p.dirname(appImagePath),
          );
        }
        if (_disposed ||
            isActionBusy ||
            generationAtStart != _downloadGeneration) {
          return;
        }
        _setAvailableRelease(release);
        _targetAsset = UpdateService.resolveTargetAsset(release, channel);
        _canAutoApplyAppImage = writableAppImage;
        _status = UpdateCheckStatus.available;
        _errorKind = null;
      } else {
        _setAvailableRelease(null);
        _targetAsset = null;
        _canAutoApplyAppImage = false;
        if (_actionState != UpdateActionState.readyToRestart) {
          _downloadedFilePath = null;
          _actionState = UpdateActionState.idle;
        }
        _status = UpdateCheckStatus.upToDate;
        _errorKind = null;
      }
    } on UpdateException catch (e) {
      if (_disposed ||
          isActionBusy ||
          generationAtStart != _downloadGeneration) {
        return;
      }
      if (manual) {
        _status = UpdateCheckStatus.error;
        _errorKind = e.kind;
      } else {
        if (e.kind == UpdateErrorKind.rateLimited) {
          _lastUpdateCheckAt = _clock().toUtc().toIso8601String();
        }
        _status = _availableRelease != null
            ? UpdateCheckStatus.available
            : UpdateCheckStatus.idle;
      }
    } on Object {
      if (_disposed ||
          isActionBusy ||
          generationAtStart != _downloadGeneration) {
        return;
      }
      if (manual) {
        _status = UpdateCheckStatus.error;
        _errorKind = UpdateErrorKind.network;
      } else {
        _status = _availableRelease != null
            ? UpdateCheckStatus.available
            : UpdateCheckStatus.idle;
      }
    }

    _notifySafely();
  }

  /// Downloads the platform asset, verifies SHA-256, and applies it when supported.
  Future<void> startDownloadAndApply() async {
    final asset = _targetAsset;
    if (asset == null || isActionBusy) return;

    final channel = installChannel;
    if (channel == InstallChannel.windowsInstaller &&
        _verifiedInstallerPath != null &&
        asset.hasSha256 &&
        _verifiedInstallerKey == _installerCacheKey(asset)) {
      if (_hasActiveTasks?.call() == true) {
        _actionState = UpdateActionState.error;
        _errorKind = UpdateErrorKind.busyTasks;
        _notifySafely();
        return;
      }
      final cachedPath = _verifiedInstallerPath!;
      _errorKind = null;
      _actionState = UpdateActionState.verifying;
      _notifySafely();
      final verified = await _service.verifyCachedFileSha256(
        cachedPath,
        asset.sha256!,
      );
      if (_disposed) return;
      if (verified == true) {
        _downloadedFilePath = cachedPath;
        await _launchVerifiedWindowsInstaller(cachedPath);
        return;
      }
      _clearVerifiedInstaller();
      if (verified == false) {
        _downloadedFilePath = null;
        _actionState = UpdateActionState.error;
        _errorKind = UpdateErrorKind.checksumMismatch;
        _notifySafely();
        return;
      }
    }

    final appImagePath = channel == InstallChannel.linuxAppImage
        ? _service.currentAppImagePath()
        : null;
    final initialDirectApply =
        channel == InstallChannel.windowsInstaller ||
        (channel == InstallChannel.linuxAppImage &&
            _canAutoApplyAppImage &&
            appImagePath != null);

    _downloadGeneration++;
    final cancelToken = UpdateCancelToken();
    _activeCancelToken = cancelToken;
    _lastProgressNotifyAt = null;
    _lastNotifiedProgress = 0;
    _errorKind = null;
    _downloadProgress = 0;
    _downloadedBytes = 0;
    _totalBytes = asset.size;
    _downloadedFilePath = null;
    _clearVerifiedInstaller();
    _installedAppImageRelease = null;
    _actionState = UpdateActionState.downloading;
    if (_status == UpdateCheckStatus.checking) {
      _status = _availableRelease != null
          ? UpdateCheckStatus.available
          : UpdateCheckStatus.idle;
    }
    _notifySafely();

    try {
      final destination = await _service.resolveDownloadDirectory(
        channel: channel,
        appImagePath: initialDirectApply ? appImagePath : null,
      );
      final effectiveDirectAppImage =
          channel == InstallChannel.linuxAppImage &&
          destination.canDirectApplyAppImage &&
          appImagePath != null;
      if (channel == InstallChannel.linuxAppImage) {
        _canAutoApplyAppImage = effectiveDirectAppImage;
      }
      final requireSha256 =
          channel == InstallChannel.windowsInstaller || effectiveDirectAppImage;
      final stagingFileName = effectiveDirectAppImage
          ? UpdateService.appImageStagingFileName(asset.name)
          : null;

      final filePath = await _service.downloadAsset(
        asset,
        targetDirectory: destination.directory,
        targetFileName: stagingFileName,
        requireSha256: requireSha256,
        cancelToken: cancelToken,
        onProgress: _handleDownloadProgress,
        onVerifying: () {
          _actionState = UpdateActionState.verifying;
          _downloadProgress = 1;
          _notifySafely();
        },
      );
      if (_disposed) return;
      if (cancelToken.isCancelled) {
        _actionState = UpdateActionState.cancelled;
        _errorKind = null;
        _notifySafely();
        return;
      }
      _downloadedFilePath = filePath;

      if (channel == InstallChannel.windowsInstaller) {
        if (asset.hasSha256) {
          _verifiedInstallerPath = filePath;
          _verifiedInstallerKey = _installerCacheKey(asset);
        }
        await _launchVerifiedWindowsInstaller(filePath);
        return;
      }

      if (effectiveDirectAppImage) {
        _actionState = UpdateActionState.installing;
        _notifySafely();
        await _service.applyAppImageUpdate(
          downloadedPath: filePath,
          appImagePath: appImagePath,
        );
        if (_disposed) return;
        _installedAppImageRelease = _availableRelease;
        _downloadedFilePath = appImagePath;
        _actionState = UpdateActionState.readyToRestart;
        _notifySafely();
        return;
      }

      _actionState = UpdateActionState.downloaded;
      _notifySafely();
    } on UpdateException catch (e) {
      if (_disposed) return;
      if (e.kind == UpdateErrorKind.cancelled) {
        _actionState = UpdateActionState.cancelled;
        _errorKind = null;
      } else {
        _actionState = UpdateActionState.error;
        _errorKind = e.kind;
      }
      _notifySafely();
    } on Object {
      if (_disposed) return;
      _actionState = UpdateActionState.error;
      _errorKind = UpdateErrorKind.network;
      _notifySafely();
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
  }

  void _handleDownloadProgress(int received, int total) {
    _downloadedBytes = received;
    _totalBytes = total;
    final nextProgress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
    _downloadProgress = nextProgress;

    final now = _clock();
    final elapsed = _lastProgressNotifyAt == null
        ? AppConstants.updateProgressNotifyInterval
        : now.difference(_lastProgressNotifyAt!);
    final delta = (nextProgress - _lastNotifiedProgress).abs();
    if (nextProgress >= 1.0 ||
        delta >= AppConstants.updateProgressNotifyMinDelta ||
        elapsed >= AppConstants.updateProgressNotifyInterval) {
      _lastProgressNotifyAt = now;
      _lastNotifiedProgress = nextProgress;
      _notifySafely();
    }
  }

  bool cancelDownload() {
    final token = _activeCancelToken;
    if (_actionState != UpdateActionState.downloading ||
        token == null ||
        token.isCancelled) {
      return false;
    }
    token.cancel();
    return true;
  }

  void clearActionFeedback() {
    if (_disposed || isActionBusy) return;
    if (_actionState == UpdateActionState.cancelled ||
        _actionState == UpdateActionState.error) {
      _actionState = UpdateActionState.idle;
      _errorKind = null;
      _notifySafely();
    } else if (_actionState == UpdateActionState.readyToRestart &&
        _errorKind != null) {
      _errorKind = null;
      _notifySafely();
    }
  }

  Future<bool> openReleasePage() {
    final url =
        _availableRelease?.htmlUrl ??
        Uri.parse(AppConstants.githubReleasesLatestPageUrl);
    return _service.launcher.openUrl(url);
  }

  Future<bool> openDownloadedLocation() async {
    final path = _downloadedFilePath;
    if (path == null) return false;
    return _service.launcher.revealFile(path);
  }

  Future<bool> copyDebInstallCommand() {
    final cmd = debInstallCommand;
    if (cmd == null) return Future.value(false);
    return _service.launcher.copyToClipboard(cmd);
  }

  Future<bool> relaunchAppImage() async {
    if (isActionBusy || _actionState != UpdateActionState.readyToRestart) {
      return false;
    }
    if (_hasActiveTasks?.call() == true) {
      _errorKind = UpdateErrorKind.busyTasks;
      _notifySafely();
      return false;
    }
    final path = _downloadedFilePath ?? _service.currentAppImagePath();
    if (path == null) return false;
    _isRestarting = true;
    _errorKind = null;
    _notifySafely();
    try {
      final flushed = await (_beforeExit?.call() ?? Future.value(true));
      if (!flushed) {
        _errorKind = UpdateErrorKind.fileSystem;
        return false;
      }
      final launched = await _service.launcher.launchExecutable(path);
      if (!launched) {
        _errorKind = UpdateErrorKind.launchFailed;
        return false;
      }
      _service.launcher.exitApp();
      return true;
    } finally {
      _isRestarting = false;
      _notifySafely();
    }
  }

  ({String name, int size, String sha256}) _installerCacheKey(
    UpdateAsset asset,
  ) =>
      (name: asset.name, size: asset.size, sha256: asset.sha256!.toLowerCase());

  void _clearVerifiedInstaller() {
    _verifiedInstallerPath = null;
    _verifiedInstallerKey = null;
  }

  Future<void> _launchVerifiedWindowsInstaller(String filePath) async {
    if (_hasActiveTasks?.call() == true) {
      _actionState = UpdateActionState.error;
      _errorKind = UpdateErrorKind.busyTasks;
      _notifySafely();
      return;
    }
    _actionState = UpdateActionState.installing;
    _notifySafely();
    final flushed = await (_beforeExit?.call() ?? Future.value(true));
    if (!flushed) {
      _actionState = UpdateActionState.error;
      _errorKind = UpdateErrorKind.fileSystem;
      _notifySafely();
      return;
    }
    final started = await _service.launcher.launchWindowsInstaller(filePath);
    if (!started) {
      _actionState = UpdateActionState.error;
      _errorKind = UpdateErrorKind.launchFailed;
      _notifySafely();
      return;
    }
    _service.launcher.exitApp();
  }

  void _setAvailableRelease(AppUpdateRelease? release) {
    if (_availableRelease?.version != release?.version) {
      _clearVerifiedInstaller();
    }
    _availableRelease = release;
    _availableReleaseNotes = release == null
        ? ''
        : UpdateService.summarizeReleaseNotes(release.body);
  }

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _activeCancelToken?.cancel();
    _service.dispose();
    super.dispose();
  }
}
