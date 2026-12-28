import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../constants.dart';
import '../models/audio_probe_info.dart';
import '../models/spectrogram_models.dart';
import '../services/ffmpeg_binary_service.dart';
import '../services/file_service.dart';
import '../services/file_task_coordinator.dart';
import '../services/probe_service.dart';
import '../services/spectrogram_service.dart';

typedef _SpectrogramCacheKey = (String pathKey, SpectrogramViewOptions options);

/// Manages track import, lazy probing, cached spectrogram rendering, view
/// preferences, and PNG export for the spectrogram analysis page.
class SpectrogramProvider extends ChangeNotifier {
  SpectrogramProvider({
    FileTaskCoordinator? coordinator,
    FfmpegBinaryService? binaryService,
    SpectrogramService? spectrogramService,
    String? Function()? customFfmpegPathResolver,
    String? Function()? customFfprobePathResolver,
    ProbeCommandRunner? probeRunner,
    Future<SpectrogramFileFingerprint?> Function(String path)? fileStatResolver,
    Future<List<String>> Function({List<String>? allowedExtensions})? pickFiles,
    Future<String?> Function()? pickDirectory,
    Future<List<String>> Function(
      String dirPath, {
      List<String>? allowedExtensions,
    })?
    scanDirectory,
    Future<List<String>> Function(
      List<String> rawPaths, {
      List<String>? allowedExtensions,
    })?
    expandDroppedPaths,
    Future<String?> Function({
      required String fileName,
      required Uint8List bytes,
      String mimeType,
      String? dialogTitle,
      String? initialDirectory,
      List<String>? allowedExtensions,
    })?
    saveBinaryFile,
  }) : _coordinator = coordinator ?? FileTaskCoordinator(),
       _binaryService = binaryService ?? const FfmpegBinaryService(),
       _spectrogramService = spectrogramService ?? SpectrogramService(),
       _customFfmpegPathResolver = customFfmpegPathResolver,
       _customFfprobePathResolver = customFfprobePathResolver,
       _probeRunner = probeRunner,
       _fileStatResolver = fileStatResolver ?? SpectrogramService.statFile,
       _pickFiles = pickFiles ?? FileService.pickFiles,
       _pickDirectory = pickDirectory ?? FileService.pickDirectory,
       _scanDirectory = scanDirectory ?? FileService.scanDirectory,
       _expandDroppedPaths =
           expandDroppedPaths ?? FileService.expandDroppedAudioPaths,
       _saveBinaryFile = saveBinaryFile ?? FileService.saveBinaryFile {
    _coordinatorListener = FileTaskListener(
      onFileRenamed: _handleCoordinatorFileRenamed,
      onFileReplaced: _handleCoordinatorFileReplaced,
    );
    _coordinator.addListener(_coordinatorListener);
    unawaited(refreshBinaryStatus());
  }

  final FileTaskCoordinator _coordinator;
  late final FileTaskListener _coordinatorListener;
  final FfmpegBinaryService _binaryService;
  final SpectrogramService _spectrogramService;
  final String? Function()? _customFfmpegPathResolver;
  final String? Function()? _customFfprobePathResolver;
  final ProbeCommandRunner? _probeRunner;
  final Future<SpectrogramFileFingerprint?> Function(String path)
  _fileStatResolver;
  final Future<List<String>> Function({List<String>? allowedExtensions})
  _pickFiles;
  final Future<String?> Function() _pickDirectory;
  final Future<List<String>> Function(
    String dirPath, {
    List<String>? allowedExtensions,
  })
  _scanDirectory;
  final Future<List<String>> Function(
    List<String> rawPaths, {
    List<String>? allowedExtensions,
  })
  _expandDroppedPaths;
  final Future<String?> Function({
    required String fileName,
    required Uint8List bytes,
    String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
  })
  _saveBinaryFile;

  FfmpegBinaryPaths? _binaryPaths;
  ProbeService? _probeService;
  String? _binaryError;
  FfmpegBinaryErrorKind? _binaryErrorKind;
  String? _binaryErrorPath;
  int _binaryRefreshGeneration = 0;

  final List<SpectrogramTrackItem> _items = [];
  final LinkedHashMap<_SpectrogramCacheKey, SpectrogramResult> _cache =
      LinkedHashMap<_SpectrogramCacheKey, SpectrogramResult>();
  int _cacheTotalBytes = 0;

  final Queue<String> _probeQueue = Queue<String>();
  final Set<String> _queuedProbeKeys = {};
  int _activeProbes = 0;

  String? _selectedPathKey;
  SpectrogramColorPalette _colorPalette =
      AppConstants.defaultSpectrogramColorPalette;
  SpectrogramFrequencyRange _frequencyRange =
      AppConstants.defaultSpectrogramFrequencyRange;
  SpectrogramResult? _activeResult;
  bool _isRendering = false;
  int _activeImportCount = 0;
  bool _isPickingDialog = false;
  SpectrogramErrorKind? _renderErrorKind;
  String? _renderErrorDetail;
  SpectrogramCancelToken? _activeCancelToken;
  int _activeRenderGeneration = 0;
  bool _disposed = false;

  List<SpectrogramTrackItem> get items => List.unmodifiable(_items);
  int get totalFilesCount => _items.length;
  ListState get listState =>
      AppConstants.resolveListState(_items.length, _items.length);

  SpectrogramColorPalette get colorPalette => _colorPalette;
  SpectrogramFrequencyRange get frequencyRange => _frequencyRange;
  SpectrogramViewOptions get viewOptions => SpectrogramViewOptions(
    palette: _colorPalette,
    frequencyRange: _frequencyRange,
  );

  FfmpegBinaryPaths? get binaryPaths => _binaryPaths;
  String? get binaryError => _binaryError;
  FfmpegBinaryErrorKind? get binaryErrorKind => _binaryErrorKind;
  String? get binaryErrorPath => _binaryErrorPath;

  SpectrogramResult? get activeResult => _activeResult;
  bool get isRendering => _isRendering;
  bool get isImporting => _activeImportCount > 0;
  bool get isBusy => _isRendering || isImporting;
  SpectrogramErrorKind? get renderErrorKind => _renderErrorKind;
  String? get renderErrorDetail => _renderErrorDetail;
  bool get isDetailMode => _selectedPathKey != null;

  int get selectedIndex {
    final key = _selectedPathKey;
    if (key == null) return -1;
    return _items.indexWhere((item) => _pathKey(item.filePath) == key);
  }

  SpectrogramTrackItem? get selectedTrack {
    final index = selectedIndex;
    return index >= 0 ? _items[index] : null;
  }

  bool get hasPreviousTrack => selectedIndex > 0;
  bool get hasNextTrack {
    final index = selectedIndex;
    return index >= 0 && index < _items.length - 1;
  }

  int get cachedCount {
    final options = viewOptions;
    var count = 0;
    for (final item in _items) {
      if (_cache.containsKey((_pathKey(item.filePath), options))) {
        count++;
      }
    }
    return count;
  }

  bool hasCachedSpectrogram(String filePath) =>
      _cache.containsKey((_pathKey(filePath), viewOptions));

  String _pathKey(String path) => FileService.canonicalPathKey(path);

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> refreshBinaryStatus({bool validateCustom = false}) async {
    if (_disposed) return;
    final generation = ++_binaryRefreshGeneration;
    final customFfmpeg = _customFfmpegPathResolver?.call();
    final customFfprobe = _customFfprobePathResolver?.call();

    var resolution = await _binaryService.resolveDetailed(
      customFfmpegPath: customFfmpeg,
      customFfprobePath: customFfprobe,
    );
    if (_disposed || generation != _binaryRefreshGeneration) return;

    if (resolution.isFound && validateCustom) {
      final paths = resolution.paths!;
      if (customFfmpeg != null) {
        final valid = await _binaryService.validateBinary(
          paths.ffmpegPath,
          expectedTool: AppConstants.ffmpegBaseName,
        );
        if (_disposed || generation != _binaryRefreshGeneration) return;
        if (!valid) {
          resolution = FfmpegBinaryResolution.error(
            FfmpegBinaryErrorKind.customFfmpegInvalid,
            errorPath: paths.ffmpegPath,
            ffmpegStatus: FfmpegToolStatus.invalid(paths.ffmpegPath),
            ffprobeStatus: resolution.effectiveFfprobeStatus,
          );
        }
      }
      if (resolution.isFound && customFfprobe != null) {
        final valid = await _binaryService.validateBinary(
          paths.ffprobePath,
          expectedTool: AppConstants.ffprobeBaseName,
        );
        if (_disposed || generation != _binaryRefreshGeneration) return;
        if (!valid) {
          resolution = FfmpegBinaryResolution.error(
            FfmpegBinaryErrorKind.customFfprobeInvalid,
            errorPath: paths.ffprobePath,
            ffmpegStatus: resolution.effectiveFfmpegStatus,
            ffprobeStatus: FfmpegToolStatus.invalid(paths.ffprobePath),
          );
        }
      }
    }

    _binaryPaths = resolution.paths;
    _probeService = _binaryPaths == null
        ? null
        : ProbeService(
            ffprobeExecutablePath: _binaryPaths!.ffprobePath,
            runner: _probeRunner,
          );
    _binaryErrorKind = resolution.errorKind;
    _binaryErrorPath = resolution.errorPath;
    _binaryError = resolution.errorMessage;
    final shouldRecoverBinaryError =
        _binaryPaths != null &&
        _renderErrorKind == SpectrogramErrorKind.binaryMissing;
    if (shouldRecoverBinaryError) {
      _renderErrorKind = null;
      _renderErrorDetail = null;
    }
    _safeNotifyListeners();
    if (shouldRecoverBinaryError && selectedTrack != null && !_isRendering) {
      unawaited(openTrack(selectedTrack!.filePath));
    } else if (_probeService != null) {
      _pumpProbeQueue();
    }
  }

  Future<bool> openBinaryDownloadPage() => _binaryService.openDownloadPage();

  Future<bool> openBinaryFolder() => _binaryService.openBinaryFolder();

  /// Adds [paths] to the track list immediately without triggering spectrogram
  /// rendering. Returns the number of newly added tracks.
  int addFiles(List<String> paths, {bool replace = false}) {
    if (_disposed || paths.isEmpty) return 0;

    if (replace) {
      _cancelActiveRender();
      _isRendering = false;
      _selectedPathKey = null;
      _activeResult = null;
      _renderErrorKind = null;
      _renderErrorDetail = null;
      _items.clear();
      _probeQueue.clear();
      _queuedProbeKeys.clear();
    }

    final existingKeys = _items.map((item) => _pathKey(item.filePath)).toSet();
    var added = 0;
    for (final rawPath in paths) {
      final path = rawPath.trim();
      if (path.isEmpty) continue;
      final key = _pathKey(path);
      if (existingKeys.add(key)) {
        _items.add(_buildTrackItem(path));
        added++;
      }
    }

    if (added > 0 || replace) {
      _safeNotifyListeners();
      _pumpProbeQueue();
    }
    return added;
  }

  /// Expands dropped files and directories asynchronously, then appends any
  /// matching audio files to the list without starting spectrogram rendering.
  Future<int> addDroppedPaths(List<String> rawPaths) async {
    if (_disposed || rawPaths.isEmpty) return 0;
    _activeImportCount++;
    _safeNotifyListeners();
    try {
      final expanded = await _expandDroppedPaths(
        rawPaths,
        allowedExtensions: AppConstants.supportedSpectrogramExtensions,
      );
      if (_disposed || expanded.isEmpty) return 0;
      return addFiles(expanded);
    } finally {
      _activeImportCount = (_activeImportCount - 1).clamp(0, 1000);
      _safeNotifyListeners();
    }
  }

  Future<int> pickAndAddFiles() async {
    if (_disposed || _isPickingDialog) return 0;
    _isPickingDialog = true;
    try {
      final paths = await _pickFiles(
        allowedExtensions: AppConstants.supportedSpectrogramExtensions,
      );
      if (_disposed || paths.isEmpty) return 0;
      return addFiles(
        paths,
        replace: _coordinator.singleFileAddMode == FileAddMode.replace,
      );
    } finally {
      _isPickingDialog = false;
    }
  }

  Future<({bool cancelled, int foundCount})> pickAndScanDirectory() async {
    if (_disposed || _isPickingDialog) {
      return (cancelled: true, foundCount: 0);
    }
    _isPickingDialog = true;
    _activeImportCount++;
    _safeNotifyListeners();
    try {
      final dirPath = await _pickDirectory();
      if (dirPath == null || _disposed) {
        return (cancelled: true, foundCount: 0);
      }
      final files = await _scanDirectory(
        dirPath,
        allowedExtensions: AppConstants.supportedSpectrogramExtensions,
      );
      if (_disposed) return (cancelled: true, foundCount: 0);
      if (files.isEmpty) {
        return (cancelled: false, foundCount: 0);
      }
      addFiles(
        files,
        replace: _coordinator.directoryAddMode == FileAddMode.replace,
      );
      return (cancelled: false, foundCount: files.length);
    } finally {
      _isPickingDialog = false;
      _activeImportCount = (_activeImportCount - 1).clamp(0, 1000);
      _safeNotifyListeners();
    }
  }

  /// Schedules a low-priority metadata probe for a visible list item.
  void ensureTrackProbed(String filePath) {
    if (_disposed || _probeService == null) return;
    final key = _pathKey(filePath);
    final index = _indexOfKey(key);
    if (index < 0) return;
    final item = _items[index];
    if (item.probeInfo != null || item.isProbing || item.probeError != null) {
      return;
    }
    if (_queuedProbeKeys.add(key)) {
      _probeQueue.add(key);
      _pumpProbeQueue();
    }
  }

  void _pumpProbeQueue() {
    if (_disposed || _isRendering || _probeService == null) return;
    while (_activeProbes < AppConstants.spectrogramProbeConcurrency &&
        _probeQueue.isNotEmpty) {
      final key = _probeQueue.removeFirst();
      _queuedProbeKeys.remove(key);
      final index = _indexOfKey(key);
      if (index < 0) continue;
      final item = _items[index];
      if (item.probeInfo != null || item.isProbing || item.probeError != null) {
        continue;
      }
      _activeProbes++;
      unawaited(_runProbe(key));
    }
  }

  Future<void> _runProbe(String key) async {
    final probeService = _probeService;
    if (probeService == null || _disposed) {
      _activeProbes = (_activeProbes - 1).clamp(0, 100);
      return;
    }
    final index = _indexOfKey(key);
    if (index < 0) {
      _activeProbes = (_activeProbes - 1).clamp(0, 100);
      return;
    }
    final filePath = _items[index].filePath;
    _items[index] = _items[index].copyWith(isProbing: true, probeError: null);
    _safeNotifyListeners();

    try {
      final fingerprint = await _fileStatResolver(filePath);
      if (_disposed) return;
      if (fingerprint == null) {
        _updateItemByKey(
          key,
          (item) => item.copyWith(
            isProbing: false,
            probeError: SpectrogramErrorKind.fileNotFound.name,
          ),
        );
        return;
      }
      final info = await probeService.probeFile(filePath);
      if (_disposed) return;
      _updateItemByKey(
        key,
        (item) => item.copyWith(
          probeInfo: info,
          probeFingerprint: fingerprint,
          isProbing: false,
          probeError: null,
        ),
      );
    } on Object catch (error) {
      if (_disposed) return;
      _updateItemByKey(
        key,
        (item) => item.copyWith(isProbing: false, probeError: error.toString()),
      );
    } finally {
      _activeProbes = (_activeProbes - 1).clamp(0, 100);
      _safeNotifyListeners();
      _pumpProbeQueue();
    }
  }

  /// Opens [filePath] in detail view, returning immediately from cache when
  /// the file fingerprint matches, or rendering on demand via FFmpeg.
  Future<void> openTrack(
    String filePath, {
    bool forceRegenerate = false,
  }) async {
    if (_disposed) return;
    final key = _pathKey(filePath);
    final index = _indexOfKey(key);
    if (index < 0) return;

    final switchingTrack = _selectedPathKey != key;
    _cancelActiveRender();
    final generation = ++_activeRenderGeneration;
    _selectedPathKey = key;
    _renderErrorKind = null;
    _renderErrorDetail = null;
    if (switchingTrack) {
      _activeResult = null;
    }
    final options = viewOptions;
    _safeNotifyListeners();

    if (_binaryPaths == null) {
      await refreshBinaryStatus();
      if (_disposed || generation != _activeRenderGeneration) return;
      if (_binaryPaths == null) {
        _isRendering = false;
        _activeResult = null;
        _renderErrorKind = SpectrogramErrorKind.binaryMissing;
        _safeNotifyListeners();
        return;
      }
    }

    final idxAfterBinary = _indexOfKey(key);
    if (idxAfterBinary < 0) {
      _isRendering = false;
      _safeNotifyListeners();
      _pumpProbeQueue();
      return;
    }

    final trackPath = _items[idxAfterBinary].filePath;
    final fingerprint = await _fileStatResolver(trackPath);
    if (_disposed || generation != _activeRenderGeneration) return;
    if (fingerprint == null) {
      _evictAllForPathKey(key);
      _activeResult = null;
      _isRendering = false;
      _renderErrorKind = SpectrogramErrorKind.fileNotFound;
      _safeNotifyListeners();
      return;
    }

    final idxAfterStat = _indexOfKey(key);
    if (idxAfterStat < 0) {
      _isRendering = false;
      _safeNotifyListeners();
      _pumpProbeQueue();
      return;
    }

    // Invalidate cached spectrograms and probe info if the file changed on disk.
    final currentItem = _items[idxAfterStat];
    final cachedForAnyView = _cache.entries.firstWhere(
      (entry) => entry.key.$1 == key,
      orElse: () => MapEntry(
        (key, options),
        SpectrogramResult(
          filePath: trackPath,
          options: options,
          fingerprint: fingerprint,
          pngBytes: Uint8List(0),
          generatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      ),
    );
    final hasFingerprintMismatch =
        (currentItem.probeFingerprint != null &&
            currentItem.probeFingerprint != fingerprint) ||
        (_cache.containsKey(cachedForAnyView.key) &&
            cachedForAnyView.value.fingerprint != fingerprint);
    if (hasFingerprintMismatch) {
      _evictAllForPathKey(key);
      _activeResult = null;
      _updateItemByKey(
        key,
        (item) => item.copyWith(
          probeInfo: null,
          probeFingerprint: null,
          probeError: null,
        ),
      );
    }

    final cacheKey = (key, options);
    if (!forceRegenerate) {
      final cached = _cache.remove(cacheKey);
      if (cached != null && cached.fingerprint == fingerprint) {
        _cache[cacheKey] = cached;
        _activeResult = cached;
        _isRendering = false;
        _renderErrorKind = null;
        _renderErrorDetail = null;
        _safeNotifyListeners();
        ensureTrackProbed(trackPath);
        _pumpProbeQueue();
        return;
      }
    }

    _isRendering = true;
    final cancelToken = SpectrogramCancelToken();
    _activeCancelToken = cancelToken;
    _safeNotifyListeners();

    try {
      final idxBeforeProbe = _indexOfKey(key);
      if (idxBeforeProbe < 0) {
        if (generation == _activeRenderGeneration) {
          _isRendering = false;
          _safeNotifyListeners();
          _pumpProbeQueue();
        }
        return;
      }
      final itemBeforeProbe = _items[idxBeforeProbe];
      AudioProbeInfo? probeInfo = itemBeforeProbe.probeInfo;
      if (probeInfo == null && _probeService != null) {
        try {
          probeInfo = await _probeService!.probeFile(trackPath);
          if (_disposed ||
              generation != _activeRenderGeneration ||
              cancelToken.isCancelled) {
            return;
          }
          _updateItemByKey(
            key,
            (item) => item.copyWith(
              probeInfo: probeInfo,
              probeFingerprint: fingerprint,
              isProbing: false,
              probeError: null,
            ),
          );
        } on Object {
          // Proceed to FFmpeg so render errors are classified consistently.
        }
      }

      if (_disposed ||
          generation != _activeRenderGeneration ||
          cancelToken.isCancelled) {
        return;
      }

      if (_indexOfKey(key) < 0) {
        _isRendering = false;
        _safeNotifyListeners();
        _pumpProbeQueue();
        return;
      }

      final binaryPaths = _binaryPaths;
      if (binaryPaths == null) {
        _isRendering = false;
        _activeResult = null;
        _renderErrorKind = SpectrogramErrorKind.binaryMissing;
        _safeNotifyListeners();
        _pumpProbeQueue();
        return;
      }
      final ffmpegPath = binaryPaths.ffmpegPath;
      final pngBytes = await _spectrogramService.generateSpectrogram(
        ffmpegExecutablePath: ffmpegPath,
        filePath: trackPath,
        options: options,
        sampleRate: probeInfo?.sampleRate,
        cancelToken: cancelToken,
      );
      if (_disposed ||
          generation != _activeRenderGeneration ||
          cancelToken.isCancelled) {
        return;
      }
      if (_selectedPathKey != key || _indexOfKey(key) < 0) {
        _isRendering = false;
        _safeNotifyListeners();
        _pumpProbeQueue();
        return;
      }

      final result = SpectrogramResult(
        filePath: trackPath,
        options: options,
        fingerprint: fingerprint,
        pngBytes: pngBytes,
        probeInfo: probeInfo,
        generatedAt: DateTime.now(),
      );
      _putInCache(cacheKey, result);
      _activeResult = result;
      _isRendering = false;
      _renderErrorKind = null;
      _renderErrorDetail = null;
      _safeNotifyListeners();
      _pumpProbeQueue();
    } on SpectrogramCancelledException {
      if (!_disposed && generation == _activeRenderGeneration) {
        _isRendering = false;
        _safeNotifyListeners();
        _pumpProbeQueue();
      }
    } on SpectrogramException catch (error) {
      if (!_disposed && generation == _activeRenderGeneration) {
        _isRendering = false;
        _activeResult = null;
        _renderErrorKind = error.kind;
        _renderErrorDetail = error.detail;
        _safeNotifyListeners();
        _pumpProbeQueue();
      }
    } on PathNotFoundException {
      if (!_disposed && generation == _activeRenderGeneration) {
        _isRendering = false;
        _activeResult = null;
        _renderErrorKind = SpectrogramErrorKind.fileNotFound;
        _safeNotifyListeners();
        _pumpProbeQueue();
      }
    } on PathAccessException {
      if (!_disposed && generation == _activeRenderGeneration) {
        _isRendering = false;
        _activeResult = null;
        _renderErrorKind = SpectrogramErrorKind.permissionDenied;
        _safeNotifyListeners();
        _pumpProbeQueue();
      }
    } on TimeoutException {
      if (!_disposed && generation == _activeRenderGeneration) {
        _isRendering = false;
        _activeResult = null;
        _renderErrorKind = SpectrogramErrorKind.timeout;
        _safeNotifyListeners();
        _pumpProbeQueue();
      }
    } on Object catch (error) {
      if (!_disposed && generation == _activeRenderGeneration) {
        _isRendering = false;
        _activeResult = null;
        _renderErrorKind = SpectrogramErrorKind.processFailed;
        _renderErrorDetail = error.toString();
        _safeNotifyListeners();
        _pumpProbeQueue();
      }
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
  }

  /// Returns to the track list while preserving loaded items and caches.
  void backToList() {
    _cancelActiveRender();
    _selectedPathKey = null;
    _activeResult = null;
    _renderErrorKind = null;
    _renderErrorDetail = null;
    _isRendering = false;
    _safeNotifyListeners();
    _pumpProbeQueue();
  }

  /// Cancels any in-flight spectrogram render without discarding list items.
  void cancelActiveAnalysis({bool notify = true}) {
    _cancelActiveRender();
    var changed = false;
    if (_isRendering) {
      _isRendering = false;
      changed = true;
    }
    if (_selectedPathKey != null &&
        _activeResult == null &&
        _renderErrorKind == null) {
      _selectedPathKey = null;
      changed = true;
    }
    if (changed && notify) {
      _safeNotifyListeners();
    }
    if (notify) {
      _pumpProbeQueue();
    } else {
      scheduleMicrotask(_pumpProbeQueue);
    }
  }

  Future<void> openPreviousTrack() async {
    final index = selectedIndex;
    if (index <= 0) return;
    await openTrack(_items[index - 1].filePath);
  }

  Future<void> openNextTrack() async {
    final index = selectedIndex;
    if (index < 0 || index >= _items.length - 1) return;
    await openTrack(_items[index + 1].filePath);
  }

  Future<void> regenerateCurrent() async {
    final track = selectedTrack;
    if (track == null) return;
    await openTrack(track.filePath, forceRegenerate: true);
  }

  void setColorPalette(SpectrogramColorPalette palette) {
    if (_colorPalette == palette) return;
    _colorPalette = palette;
    _safeNotifyListeners();
    final track = selectedTrack;
    if (track != null) {
      unawaited(openTrack(track.filePath));
    }
  }

  void setFrequencyRange(SpectrogramFrequencyRange range) {
    if (_frequencyRange == range) return;
    _frequencyRange = range;
    _safeNotifyListeners();
    final track = selectedTrack;
    if (track != null) {
      unawaited(openTrack(track.filePath));
    }
  }

  /// Opens a Save As dialog for the currently displayed spectrogram PNG.
  Future<String?> exportCurrentPng({
    String? dialogTitle,
    Uint8List? pngBytesOverride,
  }) async {
    final result = _activeResult;
    if (result == null || _isRendering) return null;
    return _saveBinaryFile(
      fileName: SpectrogramService.buildExportFileName(result.filePath),
      bytes: pngBytesOverride ?? result.pngBytes,
      mimeType: 'image/png',
      dialogTitle: dialogTitle,
      initialDirectory: p.dirname(result.filePath),
      allowedExtensions: const ['png'],
    );
  }

  void removeItem(String filePath) {
    if (_disposed) return;
    final key = _pathKey(filePath);
    final index = _indexOfKey(key);
    if (index < 0) return;
    _items.removeAt(index);
    _evictAllForPathKey(key);
    _queuedProbeKeys.remove(key);
    _probeQueue.remove(key);
    if (_selectedPathKey == key) {
      _cancelActiveRender();
      _selectedPathKey = null;
      _activeResult = null;
      _renderErrorKind = null;
      _renderErrorDetail = null;
      _isRendering = false;
      _safeNotifyListeners();
      _pumpProbeQueue();
      return;
    }
    _safeNotifyListeners();
  }

  void clearItems() {
    if (_disposed) return;
    _cancelActiveRender();
    _items.clear();
    _cache.clear();
    _cacheTotalBytes = 0;
    _probeQueue.clear();
    _queuedProbeKeys.clear();
    _selectedPathKey = null;
    _activeResult = null;
    _renderErrorKind = null;
    _renderErrorDetail = null;
    _isRendering = false;
    _safeNotifyListeners();
  }

  void _cancelActiveRender() {
    _activeRenderGeneration++;
    final token = _activeCancelToken;
    _activeCancelToken = null;
    token?.cancel();
  }

  void _putInCache(_SpectrogramCacheKey key, SpectrogramResult result) {
    final existing = _cache.remove(key);
    if (existing != null) {
      _cacheTotalBytes -= existing.pngBytes.length;
    }
    _cache[key] = result;
    _cacheTotalBytes += result.pngBytes.length;

    while (_cache.length > AppConstants.spectrogramCacheMaxEntries ||
        (_cacheTotalBytes > AppConstants.spectrogramCacheMaxTotalBytes &&
            _cache.length > 1)) {
      final oldestKey = _cache.keys.first;
      final oldest = _cache.remove(oldestKey);
      if (oldest != null) {
        _cacheTotalBytes -= oldest.pngBytes.length;
      }
    }
  }

  void _evictAllForPathKey(String pathKey) {
    final keysToRemove = _cache.keys
        .where((entryKey) => entryKey.$1 == pathKey)
        .toList(growable: false);
    for (final entryKey in keysToRemove) {
      final removed = _cache.remove(entryKey);
      if (removed != null) {
        _cacheTotalBytes -= removed.pngBytes.length;
      }
    }
  }

  int _indexOfKey(String key) =>
      _items.indexWhere((item) => _pathKey(item.filePath) == key);

  void _updateItemByKey(
    String key,
    SpectrogramTrackItem Function(SpectrogramTrackItem current) updater,
  ) {
    final index = _indexOfKey(key);
    if (index < 0) return;
    _items[index] = updater(_items[index]);
  }

  SpectrogramTrackItem _buildTrackItem(String filePath) {
    final ext = p.extension(filePath).toLowerCase().replaceAll('.', '');
    return SpectrogramTrackItem(
      filePath: filePath,
      fileName: p.basename(filePath),
      extension: ext,
    );
  }

  void _handleCoordinatorFileRenamed(String oldPath, String newPath) {
    if (_disposed) return;
    final oldKey = _pathKey(oldPath);
    final newKey = _pathKey(newPath);
    final index = _indexOfKey(oldKey);
    if (index < 0) return;

    final wasSelected = _selectedPathKey == oldKey;
    final wasRendering = wasSelected && _isRendering;
    if (wasRendering) {
      _cancelActiveRender();
      _isRendering = false;
    }

    final current = _items[index];
    if (oldKey != newKey && _indexOfKey(newKey) >= 0) {
      _items.removeAt(index);
      _evictAllForPathKey(oldKey);
      if (wasSelected) {
        _selectedPathKey = newKey;
        _activeResult = _cache[(newKey, viewOptions)];
        _renderErrorKind = null;
        _renderErrorDetail = null;
      }
      _safeNotifyListeners();
      if (wasSelected && _activeResult == null) {
        unawaited(openTrack(newPath));
      }
      return;
    }

    final oldProbe = current.probeInfo;
    final newExt = p.extension(newPath).toLowerCase().replaceAll('.', '');
    final updatedProbe = oldProbe == null
        ? null
        : AudioProbeInfo(
            path: newPath,
            extension: newExt,
            codecName: oldProbe.codecName,
            kind: oldProbe.kind,
            sampleFormat: oldProbe.sampleFormat,
            sampleRate: oldProbe.sampleRate,
            bitDepth: oldProbe.bitDepth,
            bitRate: oldProbe.bitRate,
            channels: oldProbe.channels,
            durationSeconds: oldProbe.durationSeconds,
          );
    _items[index] = current.copyWith(
      filePath: newPath,
      fileName: p.basename(newPath),
      extension: newExt,
      probeInfo: updatedProbe,
    );

    if (oldKey != newKey) {
      final migrated = <(_SpectrogramCacheKey, SpectrogramResult)>[];
      final toRemove = <_SpectrogramCacheKey>[];
      for (final entry in _cache.entries) {
        if (entry.key.$1 == oldKey) {
          toRemove.add(entry.key);
          migrated.add((
            (newKey, entry.key.$2),
            SpectrogramResult(
              filePath: newPath,
              options: entry.value.options,
              fingerprint: entry.value.fingerprint,
              pngBytes: entry.value.pngBytes,
              probeInfo: updatedProbe ?? entry.value.probeInfo,
              generatedAt: entry.value.generatedAt,
            ),
          ));
        }
      }
      for (final key in toRemove) {
        _cache.remove(key);
      }
      for (final (key, value) in migrated) {
        _cache[key] = value;
      }
      if (wasSelected) {
        _selectedPathKey = newKey;
        final currentResult = _activeResult;
        if (currentResult != null) {
          _activeResult = SpectrogramResult(
            filePath: newPath,
            options: currentResult.options,
            fingerprint: currentResult.fingerprint,
            pngBytes: currentResult.pngBytes,
            probeInfo: updatedProbe ?? currentResult.probeInfo,
            generatedAt: currentResult.generatedAt,
          );
        }
      }
    }
    _safeNotifyListeners();
    if (wasRendering) {
      unawaited(openTrack(newPath));
    }
  }

  void _handleCoordinatorFileReplaced(String oldPath, String newPath) {
    if (_disposed) return;
    final oldKey = _pathKey(oldPath);
    final newKey = _pathKey(newPath);
    _evictAllForPathKey(oldKey);
    if (newKey != oldKey) {
      _evictAllForPathKey(newKey);
    }

    var changed = false;
    var activeAffected = false;
    final oldIndex = _indexOfKey(oldKey);
    final newIndex = _indexOfKey(newKey);

    if (oldIndex >= 0) {
      changed = true;
      if (_selectedPathKey == oldKey) {
        activeAffected = true;
      }
      if (oldKey != newKey) {
        if (newIndex >= 0) {
          _items.removeAt(oldIndex);
          _updateItemByKey(
            newKey,
            (item) => item.copyWith(
              probeInfo: null,
              probeFingerprint: null,
              probeError: null,
            ),
          );
          if (_selectedPathKey == oldKey) {
            _selectedPathKey = newKey;
          }
        } else {
          _items[oldIndex] = _buildTrackItem(newPath);
          if (_selectedPathKey == oldKey) {
            _selectedPathKey = newKey;
          }
        }
      } else {
        _updateItemByKey(
          oldKey,
          (item) => item.copyWith(
            probeInfo: null,
            probeFingerprint: null,
            probeError: null,
          ),
        );
      }
    } else if (newIndex >= 0) {
      changed = true;
      _updateItemByKey(
        newKey,
        (item) => item.copyWith(
          probeInfo: null,
          probeFingerprint: null,
          probeError: null,
        ),
      );
      if (_selectedPathKey == newKey) {
        activeAffected = true;
      }
    }

    if (!changed) return;
    if (activeAffected) {
      _activeResult = null;
      _renderErrorKind = null;
      _renderErrorDetail = null;
    }
    _safeNotifyListeners();
    if (activeAffected && selectedTrack != null) {
      unawaited(openTrack(selectedTrack!.filePath, forceRegenerate: true));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _coordinator.removeListener(_coordinatorListener);
    _cancelActiveRender();
    _cache.clear();
    _cacheTotalBytes = 0;
    super.dispose();
  }
}
