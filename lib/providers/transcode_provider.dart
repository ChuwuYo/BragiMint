import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../constants.dart';
import '../models/transcode_item.dart';
import '../models/transcode_request.dart';
import '../models/audio_probe_info.dart';
import '../services/ffmpeg_binary_service.dart';
import '../services/file_service.dart';
import '../services/file_task_coordinator.dart';
import '../services/probe_service.dart';
import '../services/transcode_command_builder.dart';
import '../services/transcode_rule_engine.dart';
import '../services/transcode_task_queue.dart';
import 'ffmpeg_binary_provider.dart';

export 'ffmpeg_binary_provider.dart' show CustomBinaryPickResult;

part 'transcode_provider_execution.dart';

class TranscodeBatchSummary {
  const TranscodeBatchSummary({
    required this.succeeded,
    required this.failed,
    this.cancelled = false,
    this.outputDirectoryMissing = false,
  });

  final int succeeded;
  final int failed;
  final bool cancelled;
  final bool outputDirectoryMissing;
}

class TranscodeProvider extends ChangeNotifier {
  final FileTaskCoordinator _coordinator;
  late final FileTaskListener _coordinatorListener;
  final FfmpegBinaryProvider _ffmpegProvider;
  final bool _ownsFfmpegProvider;
  final TranscodeRuleEngine _ruleEngine;
  final TranscodeCommandBuilder _commandBuilder;
  final bool Function(String path) _directoryExists;
  final bool Function(String path) _fileExists;
  final ProbeCommandRunner? _probeRunner;
  final Future<List<String>> Function({List<String>? allowedExtensions})
  _pickFiles;
  final Future<String?> Function() _pickDirectory;
  final Future<List<String>> Function(
    String path, {
    List<String>? allowedExtensions,
  })
  _scanDirectory;
  final Future<List<String>> Function(
    List<String> rawPaths, {
    List<String>? allowedExtensions,
  })
  _expandDroppedPaths;

  static bool _defaultDirectoryExists(String path) =>
      Directory(path).existsSync();
  static bool _defaultFileExists(String path) => File(path).existsSync();

  ProbeService? _probeService;
  String? _lastSyncedFfmpegPath;
  String? _lastSyncedFfprobePath;
  FfmpegBinaryErrorKind? _lastSyncedBinaryErrorKind;
  String? _lastSyncedBinaryErrorPath;
  bool _lastFfmpegBusy = false;

  final List<TranscodeItem> _items = [];
  bool _isBusy = false;
  late final SharedFileListCursor _sharedCursor = SharedFileListCursor(
    _coordinator,
    allowedExtensions: AppConstants.supportedTranscodeInputExtensions,
  );
  double _progress = 0.0;
  String? _outputDirectory;
  TranscodeItemFilter _filter = AppConstants.defaultTranscodeItemFilter;
  String _sortCriteria = AppConstants.defaultTranscodeSortCriteria;
  bool _sortAscending = AppConstants.defaultSortAscending;
  TranscodeOutputFormat _outputFormat =
      AppConstants.defaultTranscodeOutputFormat;
  TranscodeLosslessPreset _losslessPreset =
      AppConstants.defaultTranscodeLosslessPreset;
  int _mp3BitRateKbps = AppConstants.defaultTranscodeMp3BitRateKbps;
  bool _allowFormatOnlyConversion =
      AppConstants.defaultAllowFormatOnlyConversion;
  bool _enableDither = AppConstants.defaultEnableTranscodeDither;
  TranscodeOutputMode _outputMode = AppConstants.defaultTranscodeOutputMode;
  int _concurrency = AppConstants.defaultTranscodeConcurrency;
  List<TranscodeItem>? _cachedDisplayItems;

  @override
  void notifyListeners() {
    _cachedDisplayItems = null;
    super.notifyListeners();
  }

  TranscodeProvider({
    FileTaskCoordinator? coordinator,
    FfmpegBinaryProvider? ffmpegProvider,
    FfmpegBinaryService? binaryService,
    TranscodeRuleEngine? ruleEngine,
    TranscodeCommandBuilder? commandBuilder,
    bool Function(String path)? directoryExists,
    bool Function(String path)? fileExists,
    ProbeCommandRunner? probeRunner,
    @visibleForTesting
    Future<List<String>> Function({List<String>? allowedExtensions})? pickFiles,
    @visibleForTesting Future<String?> Function()? pickDirectory,
    @visibleForTesting Future<String?> Function()? pickExecutableFile,
    @visibleForTesting
    Future<List<String>> Function(
      String path, {
      List<String>? allowedExtensions,
    })?
    scanDirectory,
    @visibleForTesting
    Future<List<String>> Function(
      List<String> rawPaths, {
      List<String>? allowedExtensions,
    })?
    expandDroppedPaths,
  }) : _coordinator = coordinator ?? FileTaskCoordinator(),
       _ownsFfmpegProvider = ffmpegProvider == null,
       _ffmpegProvider =
           ffmpegProvider ??
           FfmpegBinaryProvider(
             binaryService: binaryService,
             pickDirectory: pickDirectory,
             pickExecutableFile: pickExecutableFile,
           ),
       _ruleEngine = ruleEngine ?? const TranscodeRuleEngine(),
       _commandBuilder = commandBuilder ?? const TranscodeCommandBuilder(),
       _directoryExists = directoryExists ?? _defaultDirectoryExists,
       _fileExists = fileExists ?? _defaultFileExists,
       _probeRunner = probeRunner,
       _pickFiles = pickFiles ?? FileService.pickFiles,
       _pickDirectory = pickDirectory ?? FileService.pickDirectory,
       _scanDirectory = scanDirectory ?? FileService.scanDirectory,
       _expandDroppedPaths =
           expandDroppedPaths ?? FileService.expandDroppedAudioPaths {
    _coordinatorListener = FileTaskListener(
      onFileRenamed: _handleCoordinatorFileRenamed,
      onSharedListCleared: _handleCoordinatorSharedListCleared,
      isBusy: () => _isBusy,
      currentFilePaths: () => _items.map((item) => item.inputPath),
    );
    _coordinator.addListener(_coordinatorListener);
    _syncBinaryStateFromProvider(notify: false);
    _ffmpegProvider.addListener(_handleFfmpegProviderChanged);
  }

  FfmpegBinaryProvider get ffmpegProvider => _ffmpegProvider;
  List<TranscodeItem> get items => List.unmodifiable(_items);
  bool get isBusy => _isBusy;
  double get progress => _progress;
  String? get binaryError => _ffmpegProvider.binaryError;
  FfmpegBinaryPaths? get binaryPaths => _ffmpegProvider.binaryPaths;
  FfmpegToolStatus get ffmpegStatus => _ffmpegProvider.ffmpegStatus;
  FfmpegToolStatus get ffprobeStatus => _ffmpegProvider.ffprobeStatus;
  bool get isValidatingBinary => _ffmpegProvider.isValidatingBinary;
  FfmpegBinaryErrorKind? get binaryErrorKind => _ffmpegProvider.binaryErrorKind;
  String? get binaryErrorPath => _ffmpegProvider.binaryErrorPath;
  String? get customFfmpegPath => _ffmpegProvider.customFfmpegPath;
  String? get customFfprobePath => _ffmpegProvider.customFfprobePath;
  bool get hasCustomBinaryPath => _ffmpegProvider.hasCustomBinaryPath;
  String? get outputDirectory => _outputDirectory;
  TranscodeOutputFormat get outputFormat => _outputFormat;
  TranscodeLosslessPreset get losslessPreset => _losslessPreset;
  int get mp3BitRateKbps => _mp3BitRateKbps;
  bool get allowFormatOnlyConversion => _allowFormatOnlyConversion;
  bool get enableDither => _enableDither;
  TranscodeOutputMode get outputMode => _outputMode;
  int get concurrency => _concurrency;
  int get totalFilesCount => _items.length;
  ListState get listState =>
      AppConstants.resolveListState(totalFilesCount, displayItems.length);
  int get runnableCount => _items.where((item) => item.canRun).length;
  TranscodeItemFilter get filter => _filter;
  String get sortCriteria => _sortCriteria;
  bool get sortAscending => _sortAscending;

  List<TranscodeItem> get displayItems {
    final cached = _cachedDisplayItems;
    if (cached != null) return cached;
    Iterable<TranscodeItem> result = _items;
    if (_filter != TranscodeItemFilter.all) {
      result = result.where(
        (item) => switch (_filter) {
          TranscodeItemFilter.ready => item.status == TranscodeItemStatus.ready,
          TranscodeItemFilter.skipped =>
            item.status == TranscodeItemStatus.skipped,
          TranscodeItemFilter.success =>
            item.status == TranscodeItemStatus.success,
          TranscodeItemFilter.error => item.status == TranscodeItemStatus.error,
          TranscodeItemFilter.all => true,
        },
      );
    }
    final list = result.toList();
    _sortItems(list);
    return _cachedDisplayItems = List<TranscodeItem>.unmodifiable(list);
  }

  bool get canStart =>
      !_isBusy &&
      runnableCount > 0 &&
      binaryPaths != null &&
      !isOutputDirectoryMissing &&
      !_ffmpegProvider.hasActiveBinaryOperation;

  bool get isOutputDirectoryMissing =>
      _outputMode == TranscodeOutputMode.outputDirectory &&
      _outputDirectory != null &&
      !_directoryExists(_outputDirectory!);

  String _pathKey(String path) => FileService.canonicalPathKey(path);

  TranscodeRequest get currentRequest => TranscodeRequest(
    outputFormat: _outputFormat,
    losslessPreset: _losslessPreset,
    mp3BitRateKbps: _mp3BitRateKbps,
    allowFormatOnlyConversion: _allowFormatOnlyConversion,
    enableDither: _enableDither,
    outputMode: _outputMode,
    outputDirectory: _outputDirectory,
    concurrency: _concurrency,
  );

  void setFilter(TranscodeItemFilter filter) {
    if (_filter == filter) return;
    _filter = filter;
    _safeNotifyListeners();
  }

  void setSortCriteria(String criteria) {
    if (_sortCriteria == criteria) return;
    _sortCriteria = criteria;
    _safeNotifyListeners();
  }

  void setSortAscending(bool ascending) {
    if (_sortAscending == ascending) return;
    _sortAscending = ascending;
    _safeNotifyListeners();
  }

  Future<void> refreshBinaryStatus({
    bool force = false,
    bool validateCustom = false,
  }) => _ffmpegProvider.refreshBinaryStatus(
    force: force,
    validateCustom: validateCustom,
  );

  void _handleFfmpegProviderChanged() {
    if (_disposed) return;
    _syncBinaryStateFromProvider(notify: true);
  }

  void _syncBinaryStateFromProvider({required bool notify}) {
    final paths = _ffmpegProvider.binaryPaths;
    final nextFfmpegPath = paths?.ffmpegPath;
    final nextFfprobePath = paths?.ffprobePath;
    final nextErrorKind = _ffmpegProvider.binaryErrorKind;
    final nextErrorPath = _ffmpegProvider.binaryErrorPath;
    final nextFfmpegBusy = _ffmpegProvider.hasActiveBinaryOperation;

    final pathsChanged =
        nextFfmpegPath != _lastSyncedFfmpegPath ||
        nextFfprobePath != _lastSyncedFfprobePath ||
        nextErrorKind != _lastSyncedBinaryErrorKind ||
        nextErrorPath != _lastSyncedBinaryErrorPath;
    final busyChanged = nextFfmpegBusy != _lastFfmpegBusy;
    if (!pathsChanged && !busyChanged) return;

    _lastFfmpegBusy = nextFfmpegBusy;
    if (!pathsChanged) {
      if (notify) _safeNotifyListeners();
      return;
    }

    _lastSyncedFfmpegPath = nextFfmpegPath;
    _lastSyncedFfprobePath = nextFfprobePath;
    _lastSyncedBinaryErrorKind = nextErrorKind;
    _lastSyncedBinaryErrorPath = nextErrorPath;

    _probeService = paths == null
        ? null
        : ProbeService(
            ffprobeExecutablePath: paths.ffprobePath,
            runner: _probeRunner,
          );

    if (!notify) return;
    if (!_isBusy && _items.isNotEmpty) {
      _refreshDecisions(reevaluateCompleted: true);
      return;
    }
    _safeNotifyListeners();
  }

  void setOutputFormat(TranscodeOutputFormat format) {
    if (_outputFormat == format) return;
    _outputFormat = format;
    _refreshDecisions(reevaluateCompleted: true);
  }

  void setLosslessPreset(TranscodeLosslessPreset preset) {
    if (_losslessPreset == preset) return;
    _losslessPreset = preset;
    _refreshDecisions(reevaluateCompleted: true);
  }

  void setMp3BitRateKbps(int value) {
    if (_mp3BitRateKbps == value) return;
    _mp3BitRateKbps = value;
    _refreshDecisions(reevaluateCompleted: true);
  }

  void setAllowFormatOnlyConversion(bool value) {
    if (_allowFormatOnlyConversion == value) return;
    _allowFormatOnlyConversion = value;
    _refreshDecisions(reevaluateCompleted: true);
  }

  void setEnableDither(bool value) {
    if (_enableDither == value) return;
    _enableDither = value;
    _safeNotifyListeners();
  }

  void setOutputMode(TranscodeOutputMode mode) {
    if (_outputMode == mode) return;
    _outputMode = mode;
    _refreshDecisions(reevaluateCompleted: true);
  }

  void setOutputDirectory(String? path) {
    final normalized = path?.trim();
    final effective = normalized?.isEmpty == true ? null : normalized;
    final unchanged = _outputDirectory == effective;
    if (unchanged &&
        (_outputMode != TranscodeOutputMode.outputDirectory ||
            effective == null)) {
      return;
    }
    _outputDirectory = effective;
    _refreshDecisions(reevaluateCompleted: true);
  }

  void setConcurrency(int value) {
    final normalized = value
        .clamp(
          AppConstants.transcodeConcurrencyMin,
          AppConstants.transcodeConcurrencyMax,
        )
        .toInt();
    if (_concurrency == normalized) return;
    _concurrency = normalized;
    _safeNotifyListeners();
  }

  bool trySetConcurrency(String text) {
    final value = int.tryParse(text.trim());
    if (value == null ||
        value < AppConstants.transcodeConcurrencyMin ||
        value > AppConstants.transcodeConcurrencyMax) {
      return false;
    }
    setConcurrency(value);
    return true;
  }

  void _finishBusy() {
    _isBusy = false;
    if (_sharedCursor.consumePendingSync() && !_disposed) {
      unawaited(syncFromSharedList());
    }
  }

  Future<void> syncFromSharedList() async {
    if (_disposed || !_coordinator.shareFileList) return;
    if (_isBusy) {
      _sharedCursor.markPendingSync();
      return;
    }
    final diff = _sharedCursor.computeDiff(
      _items.map((item) => item.inputPath),
    );
    if (diff == null) return;

    final before = _items.length;
    _items.removeWhere(
      (item) => !diff.desiredKeys.contains(_pathKey(item.inputPath)),
    );
    final removedAny = _items.length != before;

    if (diff.missingPaths.isEmpty) {
      _sharedCursor.markSynced(diff.revision);
      if (removedAny) {
        _refreshDecisions();
      }
      return;
    }

    _isBusy = true;
    _progress = 0.0;
    _safeNotifyListeners();
    var synced = false;
    try {
      await refreshBinaryStatus();
      if (_disposed) return;
      if (_probeService == null) {
        if (removedAny) {
          _refreshDecisions();
        }
        return;
      }
      await _ingestPaths(
        diff.missingPaths,
        replace: false,
        syncToCoordinator: false,
      );
      if (!_disposed) {
        _sharedCursor.markSynced(diff.revision);
        synced = true;
      }
    } finally {
      _finishBusy();
      _progress = 0.0;
      _safeNotifyListeners();
    }
    if (!synced || _disposed || _isBusy) return;
    if (_sharedCursor.needsSync) {
      unawaited(syncFromSharedList());
    }
  }

  Future<void> clearItems() async {
    if (_isBusy || _disposed) return;
    if (_coordinator.shareFileList) {
      _coordinator.clearSharedList();
      return;
    }
    _items.clear();
    _progress = 0.0;
    _safeNotifyListeners();
  }

  void removeItem(String inputPath) {
    if (_isBusy || _disposed) return;
    final before = _items.length;
    _items.removeWhere(
      (item) => _pathKey(item.inputPath) == _pathKey(inputPath),
    );
    if (_items.length != before) {
      _sharedCursor.recordRemoved(inputPath);
      _refreshDecisions();
    }
  }

  Future<int?> addDroppedPaths(List<String> rawPaths) async {
    if (_isBusy || _disposed || rawPaths.isEmpty) return null;
    _isBusy = true;
    _progress = 0.0;
    _safeNotifyListeners();

    try {
      await refreshBinaryStatus();
      if (_disposed || _probeService == null) {
        return null;
      }
      final expanded = await _expandDroppedPaths(
        rawPaths,
        allowedExtensions: AppConstants.supportedTranscodeInputExtensions,
      );
      if (_disposed) return null;
      if (expanded.isEmpty) return 0;
      await _ingestPaths(expanded, replace: false);
      return expanded.length;
    } finally {
      _finishBusy();
      _progress = 0.0;
      _safeNotifyListeners();
    }
  }

  Future<void> addFiles(List<String> paths, {bool replace = false}) async {
    if (_isBusy || _disposed || paths.isEmpty) return;
    _isBusy = true;
    _progress = 0.0;
    _safeNotifyListeners();

    try {
      await refreshBinaryStatus();
      if (_disposed || _probeService == null) {
        return;
      }
      await _ingestPaths(paths, replace: replace);
    } finally {
      _finishBusy();
      _progress = 0.0;
      _safeNotifyListeners();
    }
  }

  Future<void> _ingestPaths(
    List<String> paths, {
    required bool replace,
    bool syncToCoordinator = true,
  }) async {
    final existingPaths = replace
        ? <String>{}
        : _items.map((item) => _pathKey(item.inputPath)).toSet();
    final newItems = <TranscodeItem>[];
    for (final path in paths) {
      if (existingPaths.add(_pathKey(path))) {
        newItems.add(
          TranscodeItem(inputPath: path, status: TranscodeItemStatus.probing),
        );
      }
    }
    if (syncToCoordinator && (newItems.isNotEmpty || replace)) {
      _sharedCursor.recordAdded(
        newItems.map((item) => item.inputPath),
        replace: replace,
      );
    }
    if (newItems.isEmpty) {
      if (replace) {
        _items.clear();
        _safeNotifyListeners();
      }
      return;
    }

    ProbeService.resetProbeErrorLog();

    if (replace) {
      _items.clear();
    }
    _items.addAll(newItems);
    _safeNotifyListeners();

    var completed = 0;
    for (
      int index = 0;
      index < newItems.length;
      index += AppConstants.transcodeProbeConcurrency
    ) {
      final chunk = newItems
          .skip(index)
          .take(AppConstants.transcodeProbeConcurrency)
          .toList(growable: false);
      await Future.wait(chunk.map(_probeAndDecide));
      if (_disposed) return;
      completed += chunk.length;
      _progress = completed / newItems.length;
      _safeNotifyListeners();
    }

    if (!_disposed) {
      _refreshDecisions();
    }
  }

  Future<void> pickAndAddFiles() async {
    if (_isBusy || _disposed) return;
    final paths = await _pickFiles(
      allowedExtensions: AppConstants.supportedTranscodeInputExtensions,
    );
    if (_disposed || _isBusy || paths.isEmpty) return;
    await addFiles(
      paths,
      replace: _coordinator.singleFileAddMode == FileAddMode.replace,
    );
  }

  Future<({bool cancelled, int foundCount})> pickAndScanDirectory() async {
    if (_isBusy || _disposed) return (cancelled: true, foundCount: 0);
    _isBusy = true;
    _progress = 0.0;
    _safeNotifyListeners();
    try {
      final dirPath = await _pickDirectory();
      if (dirPath == null || _disposed) {
        return (cancelled: true, foundCount: 0);
      }
      await refreshBinaryStatus();
      if (_disposed || _probeService == null) {
        return (cancelled: true, foundCount: 0);
      }
      final files = await _scanDirectory(
        dirPath,
        allowedExtensions: AppConstants.supportedTranscodeInputExtensions,
      );
      if (_disposed) return (cancelled: true, foundCount: 0);
      if (files.isEmpty) {
        return (cancelled: false, foundCount: 0);
      }
      await _ingestPaths(
        files,
        replace: _coordinator.directoryAddMode == FileAddMode.replace,
      );
      return (cancelled: false, foundCount: files.length);
    } finally {
      _finishBusy();
      _progress = 0.0;
      _safeNotifyListeners();
    }
  }

  Future<void> pickOutputDirectory() async {
    if (_isBusy || _disposed) return;
    final path = await _pickDirectory();
    if (_disposed || path == null) return;
    setOutputDirectory(path);
  }

  TranscodeTaskQueue? _activeQueue;
  bool _cancelRequested = false;
  bool _disposed = false;

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _handleCoordinatorSharedListCleared() {
    if (_disposed || _isBusy) return;
    _items.clear();
    _progress = 0.0;
    _sharedCursor.markCleared();
    _safeNotifyListeners();
  }

  void _handleCoordinatorFileRenamed(String oldPath, String newPath) {
    if (_disposed) return;
    final oldKey = _pathKey(oldPath);
    final index = _items.indexWhere(
      (item) => _pathKey(item.inputPath) == oldKey,
    );
    if (index < 0) return;
    final current = _items[index];
    if (current.status == TranscodeItemStatus.running) {
      return;
    }
    final newKey = _pathKey(newPath);
    if (oldKey != newKey &&
        _items.any((item) => _pathKey(item.inputPath) == newKey)) {
      if (current.status == TranscodeItemStatus.queued) {
        return;
      }
      _items.removeAt(index);
      _refreshDecisions();
      return;
    }
    final oldProbe = current.probeInfo;
    final updatedProbe = oldProbe == null
        ? null
        : AudioProbeInfo(
            path: newPath,
            extension: p.extension(newPath),
            codecName: oldProbe.codecName,
            kind: oldProbe.kind,
            sampleFormat: oldProbe.sampleFormat,
            sampleRate: oldProbe.sampleRate,
            bitDepth: oldProbe.bitDepth,
            bitRate: oldProbe.bitRate,
            durationSeconds: oldProbe.durationSeconds,
          );
    if (current.status == TranscodeItemStatus.queued) {
      current.updateQueuedInput(newPath, updatedProbe: updatedProbe);
      _safeNotifyListeners();
      return;
    }
    _items[index] = TranscodeItem(
      inputPath: newPath,
      probeInfo: updatedProbe,
      decision: current.decision,
      plannedOutputPath: current.plannedOutputPath,
      tempOutputPath: current.tempOutputPath,
      actualOutputPath: current.actualOutputPath,
      status: current.status,
      progress: current.progress,
      message: current.message,
    );
    _refreshDecisions();
  }

  @override
  void dispose() {
    _disposed = true;
    _ffmpegProvider.removeListener(_handleFfmpegProviderChanged);
    if (_ownsFfmpegProvider) {
      _ffmpegProvider.dispose();
    }
    _coordinator.removeListener(_coordinatorListener);
    _activeQueue?.cancel();
    super.dispose();
  }
}
