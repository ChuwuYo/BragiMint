import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../constants.dart';
import '../models/app_update_info.dart';
import '../services/update/update_service.dart';

class UpdateProvider extends ChangeNotifier {
  UpdateProvider({
    UpdateService? service,
    String currentVersion = AppConstants.appVersion,
    DateTime Function()? clock,
  }) : _service = service ?? UpdateService(),
       _currentVersionRaw = currentVersion,
       _clock = clock ?? DateTime.now;

  final UpdateService _service;
  final String _currentVersionRaw;
  final DateTime Function() _clock;

  bool _autoCheckUpdates = AppConstants.defaultAutoCheckUpdates;
  String? _lastUpdateCheckAt;
  String? _skippedUpdateVersion;

  UpdateCheckStatus _status = UpdateCheckStatus.idle;
  UpdateActionState _actionState = UpdateActionState.idle;
  AppUpdateRelease? _availableRelease;
  UpdateAsset? _targetAsset;
  bool _canAutoApplyAppImage = false;
  double _downloadProgress = 0;
  int _downloadedBytes = 0;
  int _totalBytes = 0;
  String? _downloadedFilePath;
  UpdateErrorKind? _errorKind;
  String? _dismissedBannerVersion;
  bool _cancelRequested = false;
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

  bool get isActionBusy =>
      _actionState == UpdateActionState.downloading ||
      _actionState == UpdateActionState.verifying ||
      _actionState == UpdateActionState.installing;

  bool get hasAvailableUpdate =>
      _status == UpdateCheckStatus.available && _availableRelease != null;

  bool get isCurrentUpdateSkipped {
    final version = _availableRelease?.version.normalized;
    return version != null && _skippedUpdateVersion == version;
  }

  /// Controls the subtle dot badge on the Settings navigation item.
  bool get hasUnseenUpdate => hasAvailableUpdate && !isCurrentUpdateSkipped;

  /// Controls the dismissible top banner on the Home page.
  bool get shouldShowUpdateBanner {
    if (!hasAvailableUpdate) return false;
    final version = _availableRelease!.version.normalized;
    return version != _skippedUpdateVersion &&
        version != _dismissedBannerVersion;
  }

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
    final next = normalized == null || normalized.isEmpty ? null : normalized;
    if (_skippedUpdateVersion == next) return;
    _skippedUpdateVersion = next;
    _notifySafely();
  }

  void skipCurrentUpdate() {
    final version = _availableRelease?.version.normalized;
    if (version == null) return;
    _skippedUpdateVersion = version;
    _dismissedBannerVersion = version;
    _notifySafely();
  }

  void clearSkippedVersion() {
    if (_skippedUpdateVersion == null) return;
    _skippedUpdateVersion = null;
    _dismissedBannerVersion = null;
    _notifySafely();
  }

  void dismissBanner() {
    final version = _availableRelease?.version.normalized;
    if (version == null) return;
    _dismissedBannerVersion = version;
    _notifySafely();
  }

  /// Runs a silent background update check when enabled and past the throttle interval.
  Future<void> maybeAutoCheckOnStartup() async {
    if (!_autoCheckUpdates || _disposed) return;
    if (_lastUpdateCheckAt != null) {
      final last = DateTime.tryParse(_lastUpdateCheckAt!);
      if (last != null &&
          _clock().toUtc().difference(last.toUtc()) <
              AppConstants.updateAutoCheckInterval) {
        return;
      }
    }
    await checkForUpdates(manual: false);
  }

  Future<void> checkForUpdates({bool manual = true}) {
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
    if (_disposed) return;
    _status = UpdateCheckStatus.checking;
    _errorKind = null;
    if (manual) {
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
      if (_disposed) return;
      _lastUpdateCheckAt = _clock().toUtc().toIso8601String();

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
        if (_disposed) return;
        _availableRelease = release;
        _targetAsset = UpdateService.resolveTargetAsset(release, channel);
        _canAutoApplyAppImage = writableAppImage;
        _status = UpdateCheckStatus.available;
        _errorKind = null;
        if (manual && _dismissedBannerVersion == release.version.normalized) {
          _dismissedBannerVersion = null;
        }
      } else {
        _availableRelease = null;
        _targetAsset = null;
        _canAutoApplyAppImage = false;
        _downloadedFilePath = null;
        _actionState = UpdateActionState.idle;
        _status = UpdateCheckStatus.upToDate;
        _errorKind = null;
      }
    } on UpdateException catch (e) {
      if (_disposed) return;
      if (manual) {
        _status = UpdateCheckStatus.error;
        _errorKind = e.kind;
      } else {
        // Keep silent on background failures; preserve any prior result.
        _status = _availableRelease != null
            ? UpdateCheckStatus.available
            : UpdateCheckStatus.idle;
      }
    } on Object {
      if (_disposed) return;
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
    final appImagePath = channel == InstallChannel.linuxAppImage
        ? _service.currentAppImagePath()
        : null;
    final directApply =
        channel == InstallChannel.windowsInstaller ||
        (channel == InstallChannel.linuxAppImage &&
            _canAutoApplyAppImage &&
            appImagePath != null);

    _cancelRequested = false;
    _errorKind = null;
    _downloadProgress = 0;
    _downloadedBytes = 0;
    _totalBytes = asset.size;
    _downloadedFilePath = null;
    _actionState = UpdateActionState.downloading;
    _notifySafely();

    try {
      final downloadDir = await _service.resolveDownloadDirectory(
        channel: channel,
        appImagePath: directApply ? appImagePath : null,
      );
      final filePath = await _service.downloadAsset(
        asset,
        targetDirectory: downloadDir,
        requireSha256: directApply,
        isCancelled: () => _cancelRequested || _disposed,
        onProgress: (received, total) {
          _downloadedBytes = received;
          _totalBytes = total;
          _downloadProgress = total > 0
              ? (received / total).clamp(0.0, 1.0)
              : 0;
          _notifySafely();
        },
        onVerifying: () {
          _actionState = UpdateActionState.verifying;
          _downloadProgress = 1;
          _notifySafely();
        },
      );
      if (_disposed) return;
      _downloadedFilePath = filePath;

      if (channel == InstallChannel.windowsInstaller) {
        _actionState = UpdateActionState.installing;
        _notifySafely();
        final started = await _service.launcher.launchWindowsInstaller(
          filePath,
        );
        if (!started) {
          _actionState = UpdateActionState.error;
          _errorKind = UpdateErrorKind.launchFailed;
          _notifySafely();
          return;
        }
        _service.launcher.exitApp();
        return;
      }

      if (channel == InstallChannel.linuxAppImage &&
          _canAutoApplyAppImage &&
          appImagePath != null) {
        _actionState = UpdateActionState.installing;
        _notifySafely();
        await _service.applyAppImageUpdate(
          downloadedPath: filePath,
          appImagePath: appImagePath,
        );
        if (_disposed) return;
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
    }
  }

  void cancelDownload() {
    if (_actionState == UpdateActionState.downloading) {
      _cancelRequested = true;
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

  Future<bool> relaunchAppImage() async {
    final path = _downloadedFilePath ?? _service.currentAppImagePath();
    if (path == null) return false;
    final launched = await _service.launcher.launchExecutable(path);
    if (!launched) {
      _actionState = UpdateActionState.error;
      _errorKind = UpdateErrorKind.launchFailed;
      _notifySafely();
      return false;
    }
    _service.launcher.exitApp();
    return true;
  }

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelRequested = true;
    _service.dispose();
    super.dispose();
  }
}
