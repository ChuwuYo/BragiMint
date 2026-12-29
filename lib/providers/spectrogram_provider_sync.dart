part of 'spectrogram_provider.dart';

extension SpectrogramProviderSync on SpectrogramProvider {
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
    _probeTokens.remove(oldKey);
    if (newKey != oldKey) {
      _evictAllForPathKey(newKey);
      _probeTokens.remove(newKey);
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
