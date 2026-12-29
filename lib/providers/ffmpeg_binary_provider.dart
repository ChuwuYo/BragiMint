import 'dart:async';

import 'package:flutter/foundation.dart';

import '../constants.dart';
import '../services/ffmpeg_binary_service.dart';
import '../services/ffmpeg_installer_service.dart';
import '../services/file_service.dart';
import '../services/http_download_support.dart';

enum CustomBinaryPickResult {
  applied,
  cancelled,
  notFoundInFolder,
  incompleteFolder,
  invalidBinary,
}

/// Global owner of `ffmpeg` / `ffprobe` resolution, custom path overrides,
/// executable validation/capabilities, and one-click Windows installation.
class FfmpegBinaryProvider extends ChangeNotifier {
  FfmpegBinaryProvider({
    FfmpegBinaryService? binaryService,
    FfmpegInstallerService? installerService,
    bool Function()? hasActiveTasks,
    DateTime Function()? clock,
    Future<String?> Function()? pickDirectory,
    Future<String?> Function()? pickExecutableFile,
    bool autoRefresh = true,
  }) : _binaryService = binaryService ?? const FfmpegBinaryService(),
       _ownsInstallerService = installerService == null,
       _installerService =
           installerService ??
           FfmpegInstallerService(
             binaryService: binaryService ?? const FfmpegBinaryService(),
             clock: clock,
           ),
       _hasActiveTasks = hasActiveTasks,
       _clock = clock ?? DateTime.now,
       _pickDirectory = pickDirectory ?? FileService.pickDirectory,
       _pickExecutableFile =
           pickExecutableFile ?? FileService.pickExecutableFile {
    if (autoRefresh) {
      unawaited(refreshBinaryStatus());
    }
  }

  final FfmpegBinaryService _binaryService;
  final FfmpegInstallerService _installerService;
  final bool _ownsInstallerService;
  final bool Function()? _hasActiveTasks;
  final DateTime Function() _clock;
  final Future<String?> Function() _pickDirectory;
  final Future<String?> Function() _pickExecutableFile;

  FfmpegBinaryPaths? _binaryPaths;
  FfmpegToolStatus _ffmpegStatus = const FfmpegToolStatus.missing();
  FfmpegToolStatus _ffprobeStatus = const FfmpegToolStatus.missing();
  String? _binaryError;
  FfmpegBinaryErrorKind? _binaryErrorKind;
  String? _binaryErrorPath;
  String? _customFfmpegPath;
  String? _customFfprobePath;
  FfmpegSourceMode _sourceMode = AppConstants.defaultFfmpegSourceMode;
  bool _hasBundledBinariesOnDisk = false;

  int _refreshGeneration = 0;
  Future<void>? _activeRefresh;
  bool _isRefreshing = false;
  bool _pendingBypassCache = false;
  bool _isValidatingBinary = false;
  bool _isRemovingBundled = false;
  bool _isInstallRunning = false;
  bool _isCommittingInstall = false;
  bool _lastExternalTasksBusy = false;
  Completer<void>? _binaryMutationDone;
  bool _hasResolvedOnce = false;

  FfmpegInstallState _installState = FfmpegInstallState.idle;
  double _installProgress = 0;
  int _downloadedBytes = 0;
  int _totalBytes = 0;
  FfmpegInstallErrorKind? _installErrorKind;
  CancelToken? _activeInstallToken;
  DateTime? _lastProgressNotifyAt;
  double _lastNotifiedProgress = 0;
  bool _disposed = false;

  FfmpegBinaryPaths? get binaryPaths => _binaryPaths;
  FfmpegToolStatus get ffmpegStatus => _ffmpegStatus;
  FfmpegToolStatus get ffprobeStatus => _ffprobeStatus;
  String? get resolvedFfmpegPath =>
      _ffmpegStatus.isFound ? _ffmpegStatus.path : null;
  String? get resolvedFfprobePath =>
      _ffprobeStatus.isFound ? _ffprobeStatus.path : null;
  String? get binaryError => _binaryError;
  FfmpegBinaryErrorKind? get binaryErrorKind => _binaryErrorKind;
  String? get binaryErrorPath => _binaryErrorPath;
  String? get customFfmpegPath => _customFfmpegPath;
  String? get customFfprobePath => _customFfprobePath;
  FfmpegSourceMode get sourceMode => _sourceMode;
  bool get hasCustomBinaryPath =>
      _customFfmpegPath != null || _customFfprobePath != null;

  bool get isRefreshing => _isRefreshing;
  bool get isValidatingBinary => _isValidatingBinary;
  bool get hasResolvedOnce => _hasResolvedOnce;

  FfmpegInstallState get installState => _installState;
  double get installProgress => _installProgress;
  int get downloadedBytes => _downloadedBytes;
  int get totalBytes => _totalBytes;
  FfmpegInstallErrorKind? get installErrorKind => _installErrorKind;
  bool get isInstalling =>
      _installState == FfmpegInstallState.fetchingChecksum ||
      _installState == FfmpegInstallState.downloading ||
      _installState == FfmpegInstallState.verifying ||
      _installState == FfmpegInstallState.extracting ||
      _installState == FfmpegInstallState.validating;

  bool get hasBundledBinary =>
      _hasBundledBinariesOnDisk ||
      _ffmpegStatus.source == FfmpegBinarySource.bundled ||
      _ffprobeStatus.source == FfmpegBinarySource.bundled;

  bool get supportsOneClickInstall => _installerService.supportsOneClickInstall;
  String? get linuxInstallCommand =>
      _installerService.resolveLinuxInstallCommand();
  bool get hasActiveBinaryOperation =>
      _isValidatingBinary ||
      _isRemovingBundled ||
      _isInstallRunning ||
      isInstalling;
  bool get isLocked =>
      (_hasActiveTasks?.call() ?? false) || hasActiveBinaryOperation;

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void notifyExternalTasksChanged() {
    if (_disposed) return;
    final busy = _hasActiveTasks?.call() ?? false;
    if (busy == _lastExternalTasksBusy) return;
    _lastExternalTasksBusy = busy;
    _safeNotifyListeners();
  }

  Future<void> waitForBinaryMutation() async {
    while (!_disposed && _binaryMutationDone != null) {
      await _binaryMutationDone!.future;
    }
  }

  Future<String?> ensureFfmpegPath() async {
    if (_disposed) return null;
    await waitForBinaryMutation();
    if (_disposed) return null;
    if (!_hasResolvedOnce && _activeRefresh == null) {
      await refreshBinaryStatus();
    }
    while (!_disposed && _activeRefresh != null) {
      await _activeRefresh;
    }
    return _disposed ? null : resolvedFfmpegPath;
  }

  Future<void> refreshBinaryStatus({
    bool force = false,
    bool validateCustom = false,
  }) {
    if (_disposed) return Future.value();
    final bypassCache = _pendingBypassCache || force || validateCustom;
    _pendingBypassCache = bypassCache;
    final generation = ++_refreshGeneration;
    late final Future<void> run;
    run = _runRefresh(generation: generation, bypassCache: bypassCache)
        .whenComplete(() {
          if (identical(_activeRefresh, run)) {
            _activeRefresh = null;
          }
        });
    _activeRefresh = run;
    return run;
  }

  Future<void> _awaitSupersededRefresh(int generation) async {
    while (!_disposed && generation != _refreshGeneration) {
      final active = _activeRefresh;
      if (active == null) return;
      await active;
    }
  }

  Future<void> _runRefresh({
    required int generation,
    required bool bypassCache,
  }) async {
    if (_disposed) return;
    _isRefreshing = true;
    final customFfmpeg = _customFfmpegPath;
    final customFfprobe = _customFfprobePath;
    final sourceMode = _sourceMode;

    try {
      final resolution = await _binaryService.resolveDetailed(
        customFfmpegPath: customFfmpeg,
        customFfprobePath: customFfprobe,
        sourceMode: sourceMode,
        validateExecutables: true,
        probeCapabilities: true,
        bypassValidationCache: bypassCache,
      );
      if (_disposed) return;
      if (generation != _refreshGeneration) {
        await _awaitSupersededRefresh(generation);
        return;
      }

      _binaryPaths = resolution.paths;
      _ffmpegStatus = resolution.effectiveFfmpegStatus;
      _ffprobeStatus = resolution.effectiveFfprobeStatus;
      _hasBundledBinariesOnDisk = resolution.hasBundledBinaries;
      _binaryErrorKind = resolution.errorKind;
      _binaryErrorPath = resolution.errorPath;
      _binaryError = resolution.errorMessage;
      _hasResolvedOnce = true;
      _isRefreshing = false;
      _pendingBypassCache = false;
      _safeNotifyListeners();
    } finally {
      if (generation == _refreshGeneration && _isRefreshing) {
        _isRefreshing = false;
        _pendingBypassCache = false;
        _safeNotifyListeners();
      }
    }
  }

  Future<void> setCustomBinaryPaths({
    String? ffmpegPath,
    String? ffprobePath,
    FfmpegSourceMode? sourceMode,
    bool validateExecutable = true,
  }) async {
    if (_disposed || isLocked) return;
    final nextFfmpeg = FfmpegBinaryService.normalizeOptionalPath(ffmpegPath);
    final nextFfprobe = FfmpegBinaryService.normalizeOptionalPath(ffprobePath);
    final nextSourceMode = sourceMode ?? _sourceMode;
    final shouldValidate =
        validateExecutable && (nextFfmpeg != null || nextFfprobe != null);
    if (nextFfmpeg == _customFfmpegPath &&
        nextFfprobe == _customFfprobePath &&
        nextSourceMode == _sourceMode &&
        !shouldValidate) {
      return;
    }
    _customFfmpegPath = nextFfmpeg;
    _customFfprobePath = nextFfprobe;
    _sourceMode = nextSourceMode;
    _resetInstallFeedbackFields();
    await refreshBinaryStatus(force: shouldValidate);
  }

  Future<void> setSourceMode(FfmpegSourceMode mode) => setCustomBinaryPaths(
    ffmpegPath: null,
    ffprobePath: null,
    sourceMode: mode,
    validateExecutable: false,
  );

  Future<void> resetCustomBinaryPaths() {
    if (_disposed || isLocked) return Future.value();
    return setCustomBinaryPaths(
      ffmpegPath: null,
      ffprobePath: null,
      sourceMode: AppConstants.defaultFfmpegSourceMode,
      validateExecutable: false,
    );
  }

  Future<CustomBinaryPickResult> _runBinaryPick(
    Future<CustomBinaryPickResult> Function() action,
  ) async {
    if (_disposed || isLocked) {
      return CustomBinaryPickResult.cancelled;
    }
    _isValidatingBinary = true;
    _safeNotifyListeners();
    var applied = false;
    try {
      final result = await action();
      applied = result == CustomBinaryPickResult.applied;
      return result;
    } finally {
      _isValidatingBinary = false;
      if (applied) {
        _resetInstallFeedbackFields();
        await refreshBinaryStatus(force: true);
      } else {
        _safeNotifyListeners();
      }
    }
  }

  Future<CustomBinaryPickResult> _pickAndSetCustomBinary(
    String expectedTool,
    void Function(String path) assign,
  ) => _runBinaryPick(() async {
    final selected = FfmpegBinaryService.normalizeOptionalPath(
      await _pickExecutableFile(),
    );
    if (_disposed || selected == null) return CustomBinaryPickResult.cancelled;
    final valid = await _binaryService.validateBinary(
      selected,
      expectedTool: expectedTool,
    );
    if (_disposed) return CustomBinaryPickResult.cancelled;
    if (!valid) return CustomBinaryPickResult.invalidBinary;
    assign(selected);
    return CustomBinaryPickResult.applied;
  });

  Future<CustomBinaryPickResult> pickAndSetCustomFfmpeg() =>
      _pickAndSetCustomBinary(AppConstants.ffmpegBaseName, (path) {
        _customFfmpegPath = path;
      });

  Future<CustomBinaryPickResult> pickAndSetCustomFfprobe() =>
      _pickAndSetCustomBinary(AppConstants.ffprobeBaseName, (path) {
        _customFfprobePath = path;
      });

  Future<CustomBinaryPickResult> pickAndSetCustomBinaryFolder() =>
      _runBinaryPick(() async {
        final selectedDir = FfmpegBinaryService.normalizeOptionalPath(
          await _pickDirectory(),
        );
        if (_disposed || selectedDir == null) {
          return CustomBinaryPickResult.cancelled;
        }
        final matched = await _binaryService.matchBinariesInDirectory(
          selectedDir,
        );
        if (matched.ffmpegPath == null && matched.ffprobePath == null) {
          return CustomBinaryPickResult.notFoundInFolder;
        }
        if (matched.ffmpegPath == null || matched.ffprobePath == null) {
          return CustomBinaryPickResult.incompleteFolder;
        }
        final ffmpegValid = await _binaryService.validateBinary(
          matched.ffmpegPath!,
          expectedTool: AppConstants.ffmpegBaseName,
        );
        if (_disposed) return CustomBinaryPickResult.cancelled;
        if (!ffmpegValid) return CustomBinaryPickResult.invalidBinary;
        final ffprobeValid = await _binaryService.validateBinary(
          matched.ffprobePath!,
          expectedTool: AppConstants.ffprobeBaseName,
        );
        if (_disposed) return CustomBinaryPickResult.cancelled;
        if (!ffprobeValid) return CustomBinaryPickResult.invalidBinary;
        _customFfmpegPath = matched.ffmpegPath;
        _customFfprobePath = matched.ffprobePath;
        return CustomBinaryPickResult.applied;
      });

  Future<bool> openBinaryDownloadPage() => _binaryService.openDownloadPage();

  Future<bool> openBinaryFolder() => _binaryService.openBinaryFolder();

  Future<bool> openBinaryContainingFolder(String? binaryPath) {
    final normalized = FfmpegBinaryService.normalizeOptionalPath(binaryPath);
    if (normalized == null) return Future.value(false);
    return _binaryService.openContainingFolder(normalized);
  }

  Future<bool> removeBundledBinaries() async {
    if (_disposed || isLocked) return false;
    final mutationDone = Completer<void>();
    _binaryMutationDone = mutationDone;
    _isRemovingBundled = true;
    _resetInstallFeedbackFields();
    _safeNotifyListeners();
    var removed = false;
    try {
      removed = await _binaryService.removeBundledBinaries();
    } finally {
      _isRemovingBundled = false;
      if (!_disposed) {
        await refreshBinaryStatus(force: true);
      }
      if (identical(_binaryMutationDone, mutationDone)) {
        _binaryMutationDone = null;
      }
      if (!mutationDone.isCompleted) {
        mutationDone.complete();
      }
      _safeNotifyListeners();
    }
    return removed;
  }

  Future<bool> copyLinuxInstallCommand() async {
    final command = linuxInstallCommand;
    if (command == null) return false;
    return _installerService.copyTextToClipboard(command);
  }

  Future<void> startOneClickInstall({bool preferChinaMirror = false}) async {
    if (_disposed ||
        _isInstallRunning ||
        isInstalling ||
        _isValidatingBinary ||
        _isRemovingBundled) {
      return;
    }
    if (_hasActiveTasks?.call() == true) {
      _installState = FfmpegInstallState.error;
      _installErrorKind = FfmpegInstallErrorKind.busyTasks;
      _safeNotifyListeners();
      return;
    }

    final token = CancelToken();
    final mutationDone = Completer<void>();
    _binaryMutationDone = mutationDone;
    _activeInstallToken = token;
    _isInstallRunning = true;
    _isCommittingInstall = false;
    _installState = FfmpegInstallState.fetchingChecksum;
    _installProgress = 0;
    _downloadedBytes = 0;
    _totalBytes = 0;
    _installErrorKind = null;
    _lastProgressNotifyAt = null;
    _lastNotifiedProgress = 0;
    _safeNotifyListeners();

    try {
      await _installerService.installWindowsBuild(
        cancelToken: token,
        preferChinaMirror: preferChinaMirror,
        onCommitting: () {
          if (!_disposed && identical(_activeInstallToken, token)) {
            _isCommittingInstall = true;
          }
        },
        onStage: (stage) {
          if (_disposed || !identical(_activeInstallToken, token)) return;
          _installState = switch (stage) {
            FfmpegInstallStage.fetchingChecksum =>
              FfmpegInstallState.fetchingChecksum,
            FfmpegInstallStage.downloading => FfmpegInstallState.downloading,
            FfmpegInstallStage.verifyingChecksum =>
              FfmpegInstallState.verifying,
            FfmpegInstallStage.extracting => FfmpegInstallState.extracting,
            FfmpegInstallStage.validating => FfmpegInstallState.validating,
          };
          _safeNotifyListeners();
        },
        onProgress: (received, total) {
          if (_disposed || !identical(_activeInstallToken, token)) return;
          _downloadedBytes = received;
          _totalBytes = total;
          _installProgress = total > 0
              ? (received / total).clamp(0.0, 1.0)
              : 0.0;
          final now = _clock();
          final shouldNotify =
              _lastProgressNotifyAt == null ||
              (_installProgress - _lastNotifiedProgress).abs() >=
                  AppConstants.updateProgressNotifyMinDelta ||
              now.difference(_lastProgressNotifyAt!) >=
                  AppConstants.updateProgressNotifyInterval ||
              (total > 0 && received >= total);
          if (shouldNotify) {
            _lastProgressNotifyAt = now;
            _lastNotifiedProgress = _installProgress;
            _safeNotifyListeners();
          }
        },
      );
      if (_disposed || !identical(_activeInstallToken, token)) {
        return;
      }
      _customFfmpegPath = null;
      _customFfprobePath = null;
      _sourceMode = AppConstants.defaultFfmpegSourceMode;
      _installState = FfmpegInstallState.installed;
      _installErrorKind = null;
      _installProgress = 1.0;
      _activeInstallToken = null;
      await refreshBinaryStatus(force: true);
    } on FfmpegInstallException catch (e) {
      if (_disposed || !identical(_activeInstallToken, token)) return;
      _activeInstallToken = null;
      if (e.kind == FfmpegInstallErrorKind.cancelled) {
        _installState = FfmpegInstallState.cancelled;
        _installErrorKind = null;
      } else {
        _installState = FfmpegInstallState.error;
        _installErrorKind = e.kind;
      }
    } on Object {
      if (_disposed || !identical(_activeInstallToken, token)) return;
      _activeInstallToken = null;
      _installState = FfmpegInstallState.error;
      _installErrorKind = FfmpegInstallErrorKind.network;
    } finally {
      if (identical(_activeInstallToken, token)) {
        _activeInstallToken = null;
      }
      _isCommittingInstall = false;
      _isInstallRunning = false;
      if (identical(_binaryMutationDone, mutationDone)) {
        _binaryMutationDone = null;
      }
      if (!mutationDone.isCompleted) {
        mutationDone.complete();
      }
      _safeNotifyListeners();
    }
  }

  void _resetInstallFeedbackFields() {
    if (isInstalling) return;
    _installState = FfmpegInstallState.idle;
    _installErrorKind = null;
    _installProgress = 0;
    _downloadedBytes = 0;
    _totalBytes = 0;
  }

  void clearInstallFeedback() {
    if (_disposed || isInstalling) return;
    if (_installState == FfmpegInstallState.idle && _installErrorKind == null) {
      return;
    }
    _resetInstallFeedbackFields();
    _safeNotifyListeners();
  }

  bool cancelInstall() {
    final token = _activeInstallToken;
    if (token == null ||
        token.isCancelled ||
        _isCommittingInstall ||
        !isInstalling) {
      return false;
    }
    token.cancel();
    _installState = FfmpegInstallState.cancelled;
    _installErrorKind = null;
    _safeNotifyListeners();
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _activeInstallToken?.cancel();
    _activeInstallToken = null;
    final pendingMutation = _binaryMutationDone;
    _binaryMutationDone = null;
    if (pendingMutation != null && !pendingMutation.isCompleted) {
      pendingMutation.complete();
    }
    if (_ownsInstallerService) {
      _installerService.dispose();
    }
    super.dispose();
  }
}
