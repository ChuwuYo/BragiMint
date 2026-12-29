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

part 'spectrogram_provider_render.dart';
part 'spectrogram_provider_sync.dart';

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
    int cacheMaxTotalBytes = AppConstants.spectrogramCacheMaxTotalBytes,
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
       _saveBinaryFile = saveBinaryFile ?? FileService.saveBinaryFile,
       _cacheMaxTotalBytes = cacheMaxTotalBytes {
    _coordinatorListener = FileTaskListener(
      onFileRenamed: _handleCoordinatorFileRenamed,
      onFileReplaced: _handleCoordinatorFileReplaced,
      onSharedListCleared: _handleCoordinatorSharedListCleared,
      isBusy: () => isBusy,
      currentFilePaths: () => _items.map((item) => item.filePath),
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
  final int _cacheMaxTotalBytes;
  int _cacheTotalBytes = 0;

  @visibleForTesting
  int get cacheTotalBytes => _cacheTotalBytes;

  final Queue<String> _probeQueue = Queue<String>();
  final Set<String> _queuedProbeKeys = {};
  final Map<String, int> _probeTokens = {};
  int _probeTokenCounter = 0;
  int _activeProbes = 0;

  bool _isProbeStale(String key, int token) =>
      _disposed || _probeTokens[key] != token;

  String? _selectedPathKey;
  SpectrogramColorPalette _colorPalette =
      AppConstants.defaultSpectrogramColorPalette;
  SpectrogramFrequencyRange _frequencyRange =
      AppConstants.defaultSpectrogramFrequencyRange;
  SpectrogramResult? _activeResult;
  bool _isRendering = false;
  int _activeImportCount = 0;
  bool _isPickingDialog = false;
  late final SharedFileListCursor _sharedCursor = SharedFileListCursor(
    _coordinator,
    allowedExtensions: AppConstants.supportedSpectrogramExtensions,
  );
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
  int addFiles(List<String> paths, {bool replace = false}) =>
      _addFilesInternal(paths, replace: replace, syncToCoordinator: true);

  int _addFilesInternal(
    List<String> paths, {
    bool replace = false,
    bool syncToCoordinator = true,
  }) {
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
      _probeTokens.clear();
    }

    final existingKeys = _items.map((item) => _pathKey(item.filePath)).toSet();
    final addedPaths = <String>[];
    for (final rawPath in paths) {
      if (rawPath.trim().isEmpty) continue;
      final key = _pathKey(rawPath);
      if (existingKeys.add(key)) {
        _items.add(_buildTrackItem(rawPath));
        addedPaths.add(rawPath);
      }
    }

    if (syncToCoordinator && (addedPaths.isNotEmpty || replace)) {
      _sharedCursor.recordAdded(addedPaths, replace: replace);
    }

    if (addedPaths.isNotEmpty || replace) {
      _safeNotifyListeners();
      _pumpProbeQueue();
    }
    return addedPaths.length;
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
      _flushPendingSharedListSync();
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
      _flushPendingSharedListSync();
      _safeNotifyListeners();
    }
  }

  /// Schedules a low-priority metadata probe for a visible list item.
  void ensureTrackProbed(String filePath) {
    if (_disposed) return;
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
    _flushPendingSharedListSync();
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
    final token = ++_probeTokenCounter;
    _probeTokens[key] = token;
    _items[index] = _items[index].copyWith(isProbing: true, probeError: null);
    _safeNotifyListeners();

    var committed = false;
    try {
      final fingerprint = await _fileStatResolver(filePath);
      if (_isProbeStale(key, token)) return;
      if (fingerprint == null) {
        _updateItemByKey(
          key,
          (item) => item.copyWith(
            isProbing: false,
            probeError: SpectrogramErrorKind.fileNotFound.name,
          ),
        );
        committed = true;
        return;
      }
      final info = await probeService.probeFile(filePath);
      if (_isProbeStale(key, token)) return;
      _updateItemByKey(
        key,
        (item) => item.copyWith(
          probeInfo: info,
          probeFingerprint: fingerprint,
          isProbing: false,
          probeError: null,
        ),
      );
      committed = true;
    } on Object catch (error) {
      if (_isProbeStale(key, token)) return;
      _updateItemByKey(
        key,
        (item) => item.copyWith(isProbing: false, probeError: error.toString()),
      );
      committed = true;
    } finally {
      if (_probeTokens[key] == token) {
        _probeTokens.remove(key);
      }
      _activeProbes = (_activeProbes - 1).clamp(0, 100);
      if (committed) {
        _safeNotifyListeners();
      }
      _pumpProbeQueue();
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
    if (_activeResult != null && _activeResult!.options != viewOptions) {
      _activeResult = null;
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
    SpectrogramResult? expectedResult,
  }) async {
    final result = _activeResult;
    if (result == null || _isRendering) return null;
    if (expectedResult != null && !identical(result, expectedResult)) {
      return null;
    }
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
    _sharedCursor.recordRemoved(filePath);
    _evictAllForPathKey(key);
    _queuedProbeKeys.remove(key);
    _probeQueue.remove(key);
    _probeTokens.remove(key);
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
    if (_coordinator.shareFileList) {
      _coordinator.clearSharedList();
      return;
    }
    _clearItemsLocally();
  }

  void _clearItemsLocally() {
    _cancelActiveRender();
    _items.clear();
    _cache.clear();
    _cacheTotalBytes = 0;
    _probeQueue.clear();
    _queuedProbeKeys.clear();
    _probeTokens.clear();
    _selectedPathKey = null;
    _activeResult = null;
    _renderErrorKind = null;
    _renderErrorDetail = null;
    _isRendering = false;
    _safeNotifyListeners();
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

  @override
  void dispose() {
    _disposed = true;
    _coordinator.removeListener(_coordinatorListener);
    _cancelActiveRender();
    _probeTokens.clear();
    _cache.clear();
    _cacheTotalBytes = 0;
    super.dispose();
  }
}
