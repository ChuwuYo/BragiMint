part of 'spectrogram_provider.dart';

extension SpectrogramProviderRender on SpectrogramProvider {
  bool _isRenderStale(int generation, [SpectrogramCancelToken? token]) =>
      _disposed ||
      generation != _activeRenderGeneration ||
      (token?.isCancelled ?? false);

  void _failActiveRender(
    int generation,
    SpectrogramErrorKind kind, {
    String? detail,
    bool pumpQueue = true,
    bool clearActiveResult = true,
  }) {
    if (_disposed || generation != _activeRenderGeneration) return;
    _isRendering = false;
    if (clearActiveResult) {
      _activeResult = null;
    }
    _renderErrorKind = kind;
    _renderErrorDetail = detail;
    _safeNotifyListeners();
    if (pumpQueue) {
      _pumpProbeQueue();
    } else {
      _flushPendingSharedListSync();
    }
  }

  /// Invalidates cached spectrograms and probe info if the file changed on disk.
  void _invalidateStaleTrackData(
    String key,
    SpectrogramFileFingerprint fingerprint,
  ) {
    final index = _indexOfKey(key);
    if (index < 0) return;
    final currentItem = _items[index];
    final hasCachedMismatch = _cache.entries.any(
      (entry) => entry.key.$1 == key && entry.value.fingerprint != fingerprint,
    );
    final hasProbeMismatch =
        currentItem.probeFingerprint != null &&
        currentItem.probeFingerprint != fingerprint;
    if (!hasProbeMismatch && !hasCachedMismatch) return;

    _evictAllForPathKey(key);
    _probeTokens.remove(key);
    _activeResult = null;
    _updateItemByKey(
      key,
      (item) => item.copyWith(
        probeInfo: null,
        probeFingerprint: null,
        isProbing: false,
        probeError: null,
      ),
    );
  }

  bool _tryServeCachedResult(
    _SpectrogramCacheKey cacheKey,
    SpectrogramFileFingerprint fingerprint,
    String trackPath,
  ) {
    final cached = _cache.remove(cacheKey);
    if (cached == null) {
      return false;
    }
    if (cached.fingerprint != fingerprint) {
      _cacheTotalBytes -= cached.pngBytes.length;
      return false;
    }
    _cache[cacheKey] = cached;
    _activeResult = cached;
    _isRendering = false;
    _renderErrorKind = null;
    _renderErrorDetail = null;
    _safeNotifyListeners();
    ensureTrackProbed(trackPath);
    _pumpProbeQueue();
    return true;
  }

  Future<AudioProbeInfo?> _probeTrackIfNeeded(
    String key,
    String trackPath,
    SpectrogramFileFingerprint fingerprint,
    int generation,
    SpectrogramCancelToken cancelToken,
  ) async {
    final idx = _indexOfKey(key);
    if (idx < 0) return null;
    final existing = _items[idx].probeInfo;
    if (existing != null || _probeService == null) {
      return existing;
    }
    try {
      final probed = await _probeService!.probeFile(trackPath);
      if (_isRenderStale(generation, cancelToken)) return null;
      _probeTokens.remove(key);
      _updateItemByKey(
        key,
        (item) => item.copyWith(
          probeInfo: probed,
          probeFingerprint: fingerprint,
          isProbing: false,
          probeError: null,
        ),
      );
      return probed;
    } on Object {
      // Proceed to FFmpeg so render errors are classified consistently.
      return null;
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
    if (_indexOfKey(key) < 0) return;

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
    _isRendering = true;
    final cancelToken = SpectrogramCancelToken();
    _activeCancelToken = cancelToken;
    _safeNotifyListeners();

    try {
      if (_ffmpegProvider.hasActiveBinaryOperation) {
        await _ffmpegProvider.waitForBinaryMutation();
        if (_isRenderStale(generation, cancelToken)) return;
      }
      if (binaryPaths == null) {
        await refreshBinaryStatus();
        if (_isRenderStale(generation, cancelToken)) return;
        if (binaryPaths == null) {
          _failActiveRender(
            generation,
            SpectrogramErrorKind.binaryMissing,
            pumpQueue: false,
          );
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
      if (_isRenderStale(generation, cancelToken)) return;
      if (fingerprint == null) {
        _evictAllForPathKey(key);
        _failActiveRender(
          generation,
          SpectrogramErrorKind.fileNotFound,
          pumpQueue: false,
        );
        return;
      }

      if (_indexOfKey(key) < 0) {
        _isRendering = false;
        _safeNotifyListeners();
        _pumpProbeQueue();
        return;
      }

      _invalidateStaleTrackData(key, fingerprint);

      final cacheKey = (key, options);
      if (!forceRegenerate &&
          _tryServeCachedResult(cacheKey, fingerprint, trackPath)) {
        return;
      }

      final probeInfo = await _probeTrackIfNeeded(
        key,
        trackPath,
        fingerprint,
        generation,
        cancelToken,
      );
      if (_isRenderStale(generation, cancelToken)) return;

      if (_indexOfKey(key) < 0) {
        _isRendering = false;
        _safeNotifyListeners();
        _pumpProbeQueue();
        return;
      }

      final resolvedBinaryPaths = binaryPaths;
      if (resolvedBinaryPaths == null) {
        _failActiveRender(generation, SpectrogramErrorKind.binaryMissing);
        return;
      }

      final pngBytes = await _spectrogramService.generateSpectrogram(
        ffmpegExecutablePath: resolvedBinaryPaths.ffmpegPath,
        filePath: trackPath,
        options: options,
        sampleRate: probeInfo?.sampleRate,
        cancelToken: cancelToken,
      );
      if (_isRenderStale(generation, cancelToken)) return;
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
      _failActiveRender(generation, error.kind, detail: error.detail);
    } on PathNotFoundException {
      _failActiveRender(generation, SpectrogramErrorKind.fileNotFound);
    } on PathAccessException {
      _failActiveRender(generation, SpectrogramErrorKind.permissionDenied);
    } on TimeoutException {
      _failActiveRender(generation, SpectrogramErrorKind.timeout);
    } on Object catch (error) {
      _failActiveRender(
        generation,
        SpectrogramErrorKind.processFailed,
        detail: error.toString(),
      );
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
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
        (_cacheTotalBytes > _cacheMaxTotalBytes && _cache.length > 1)) {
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
}
