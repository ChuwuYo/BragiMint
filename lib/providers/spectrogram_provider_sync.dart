part of 'spectrogram_provider.dart';

extension SpectrogramProviderSync on SpectrogramProvider {
  void _flushPendingSharedListSync() {
    if (_disposed || isBusy || !_sharedCursor.consumePendingSync()) return;
    syncFromSharedList();
  }

  void syncFromSharedList() {
    if (_disposed || !_coordinator.shareFileList) return;
    if (isBusy) {
      _sharedCursor.markPendingSync();
      return;
    }
    final diff = _sharedCursor.computeDiff(_items.map((item) => item.filePath));
    if (diff == null) return;

    final removedKeys = <String>[];
    _items.removeWhere((item) {
      final key = _pathKey(item.filePath);
      final shouldRemove = !diff.desiredKeys.contains(key);
      if (shouldRemove) removedKeys.add(key);
      return shouldRemove;
    });

    var removedSelected = false;
    for (final key in removedKeys) {
      _evictAllForPathKey(key);
      _queuedProbeKeys.remove(key);
      _probeQueue.remove(key);
      _probeTokens.remove(key);
      if (_selectedPathKey == key) {
        removedSelected = true;
      }
    }
    if (removedSelected) {
      _cancelActiveRender();
      _selectedPathKey = null;
      _activeResult = null;
      _renderErrorKind = null;
      _renderErrorDetail = null;
      _isRendering = false;
    }

    for (final path in diff.missingPaths) {
      _items.add(_buildTrackItem(path));
    }

    _sharedCursor.markSynced(diff.revision);
    if (diff.missingPaths.isNotEmpty || removedKeys.isNotEmpty) {
      _safeNotifyListeners();
      _pumpProbeQueue();
    }
  }

  void _handleCoordinatorSharedListCleared() {
    if (_disposed || isBusy) return;
    _clearItemsLocally();
    _sharedCursor.markCleared();
  }

  void _handleCoordinatorFileRenamed(String oldPath, String newPath) {
    if (_disposed) return;
    final oldKey = _pathKey(oldPath);
    final newKey = _pathKey(newPath);
    final index = _indexOfKey(oldKey);
    if (index < 0) return;

    final wasSelected = _selectedPathKey == oldKey;
    final destWasSelected = oldKey != newKey && _selectedPathKey == newKey;
    final wasRendering = (wasSelected || destWasSelected) && _isRendering;
    if (wasRendering) {
      _cancelActiveRender();
      _isRendering = false;
    }

    final current = _items[index];
    final newExt = p.extension(newPath).toLowerCase().replaceAll('.', '');
    if (oldKey != newKey && _indexOfKey(newKey) >= 0) {
      _items.removeAt(index);
      _probeTokens.remove(oldKey);
      _queuedProbeKeys.remove(oldKey);
      _probeQueue.remove(oldKey);
      _probeTokens.remove(newKey);
      _queuedProbeKeys.remove(newKey);
      _probeQueue.remove(newKey);
      _evictAllForPathKey(oldKey);
      _evictAllForPathKey(newKey);
      _updateItemByKey(
        newKey,
        (item) => item.copyWith(
          filePath: newPath,
          fileName: p.basename(newPath),
          extension: newExt,
          probeInfo: null,
          probeFingerprint: null,
          isProbing: false,
          probeError: null,
        ),
      );
      if (wasSelected || destWasSelected) {
        _selectedPathKey = newKey;
        _activeResult = null;
        _renderErrorKind = null;
        _renderErrorDetail = null;
      }
      _safeNotifyListeners();
      if (wasSelected || destWasSelected) {
        unawaited(openTrack(newPath, forceRegenerate: true));
      }
      return;
    }

    final oldProbe = current.probeInfo;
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
    _probeTokens.remove(oldKey);
    _queuedProbeKeys.remove(oldKey);
    _probeQueue.remove(oldKey);
    _items[index] = current.copyWith(
      filePath: newPath,
      fileName: p.basename(newPath),
      extension: newExt,
      probeInfo: updatedProbe,
      isProbing: false,
    );

    if (oldKey != newKey) {
      final migrated = <(_SpectrogramCacheKey, SpectrogramResult)>[];
      for (final entry in _cache.entries) {
        if (entry.key.$1 == oldKey) {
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
      _evictAllForPathKey(oldKey);
      for (final (key, value) in migrated) {
        _putInCache(key, value);
      }
    } else {
      final matchingKeys = _cache.keys
          .where((entryKey) => entryKey.$1 == oldKey)
          .toList(growable: false);
      for (final entryKey in matchingKeys) {
        final existing = _cache[entryKey];
        if (existing == null) continue;
        _cache[entryKey] = SpectrogramResult(
          filePath: newPath,
          options: existing.options,
          fingerprint: existing.fingerprint,
          pngBytes: existing.pngBytes,
          probeInfo: updatedProbe ?? existing.probeInfo,
          generatedAt: existing.generatedAt,
        );
      }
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
    _probeTokens.remove(oldKey);
    _queuedProbeKeys.remove(oldKey);
    _probeQueue.remove(oldKey);
    if (newKey != oldKey) {
      _evictAllForPathKey(newKey);
      _probeTokens.remove(newKey);
      _queuedProbeKeys.remove(newKey);
      _probeQueue.remove(newKey);
    }

    var changed = false;
    var activeAffected = false;
    final oldIndex = _indexOfKey(oldKey);
    final newIndex = _indexOfKey(newKey);

    if (oldIndex >= 0) {
      changed = true;
      if (_selectedPathKey == oldKey ||
          (oldKey != newKey && newIndex >= 0 && _selectedPathKey == newKey)) {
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
              isProbing: false,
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
            isProbing: false,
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
          isProbing: false,
          probeError: null,
        ),
      );
      if (_selectedPathKey == newKey) {
        activeAffected = true;
      }
    }

    if (!changed) return;
    if (activeAffected) {
      if (_isRendering) {
        _cancelActiveRender();
        _isRendering = false;
      }
      _activeResult = null;
      _renderErrorKind = null;
      _renderErrorDetail = null;
    }
    _safeNotifyListeners();
    if (activeAffected && selectedTrack != null) {
      unawaited(openTrack(selectedTrack!.filePath, forceRegenerate: true));
    }
  }
}
