import 'dart:async';

import 'package:flutter/foundation.dart';

import '../constants.dart';
import 'file_service.dart';

/// Listener interface for cross-workbench file and metadata mutations.
class FileTaskListener {
  const FileTaskListener({
    this.onFileRenamed,
    this.onFileReplaced,
    this.onMetadataChanged,
    this.onLyricsChanged,
    this.onArtistSplitDelimitersChanged,
    this.onSharedListCleared,
    this.isBusy,
    this.currentFilePaths,
  });

  final void Function(String oldPath, String newPath)? onFileRenamed;
  final void Function(String oldPath, String newPath)? onFileReplaced;
  final void Function({
    required String filePath,
    required String title,
    required List<String> artists,
    List<String>? rawArtists,
    required String album,
    String? embeddedLyrics,
  })?
  onMetadataChanged;
  final void Function({required String filePath, String? embeddedLyrics})?
  onLyricsChanged;
  final void Function(List<String> delimiters)? onArtistSplitDelimitersChanged;
  final void Function()? onSharedListCleared;
  final bool Function()? isBusy;
  final Iterable<String> Function()? currentFilePaths;
}

/// Coordinates per-file write serialization and cross-provider state sync
/// across [AudioProvider], [LyricsProvider], and [TranscodeProvider].
class FileTaskCoordinator {
  final Map<String, Future<void>> _tailByKey = {};
  final Map<String, int> _activeCountByKey = {};
  final List<FileTaskListener> _listeners = [];

  FileAddMode singleFileAddMode = AppConstants.defaultSingleFileAddMode;
  FileAddMode directoryAddMode = AppConstants.defaultDirectoryAddMode;
  bool _shareFileList = AppConstants.defaultShareFileList;
  final Map<String, String> _sharedPaths = <String, String>{};
  int _sharedListRevision = 0;
  List<String> _artistSplitDelimiters = List<String>.from(
    AppConstants.defaultArtistSplitDelimiters,
  );

  List<String> get artistSplitDelimiters =>
      List<String>.unmodifiable(_artistSplitDelimiters);

  bool get shareFileList => _shareFileList;
  int get sharedListRevision => _sharedListRevision;
  List<String> get sharedPaths =>
      List<String>.unmodifiable(_sharedPaths.values);
  bool get hasSharedFiles => _sharedPaths.isNotEmpty;
  bool get isAnyWorkbenchBusy =>
      _listeners.any((listener) => listener.isBusy?.call() ?? false);
  bool get hasAnyWorkbenchFiles =>
      _sharedPaths.isNotEmpty ||
      _listeners.any(
        (listener) => listener.currentFilePaths?.call().isNotEmpty ?? false,
      );
  bool get canClearSharedList =>
      _shareFileList && hasAnyWorkbenchFiles && !isAnyWorkbenchBusy;
  bool get isSharedClearBlockedByBusy =>
      _shareFileList && hasAnyWorkbenchFiles && isAnyWorkbenchBusy;

  void setShareFileList(bool enabled, {Iterable<String>? seedPaths}) {
    if (_shareFileList == enabled) return;
    _shareFileList = enabled;
    _sharedPaths.clear();
    if (enabled) {
      final sourcePaths =
          seedPaths ??
          _listeners.expand(
            (listener) => listener.currentFilePaths?.call() ?? const <String>[],
          );
      for (final path in sourcePaths) {
        final key = FileService.canonicalPathKey(path);
        if (key.isEmpty) continue;
        _sharedPaths.putIfAbsent(key, () => path);
      }
    }
    _sharedListRevision++;
  }

  bool recordSharedPathsAdded(Iterable<String> paths, {bool replace = false}) {
    if (!_shareFileList) return false;
    if (replace) {
      final next = <String, String>{};
      for (final path in paths) {
        final key = FileService.canonicalPathKey(path);
        if (key.isEmpty) continue;
        next.putIfAbsent(key, () => path);
      }
      if (listEquals(_sharedPaths.keys.toList(), next.keys.toList()) &&
          listEquals(_sharedPaths.values.toList(), next.values.toList())) {
        return false;
      }
      _sharedPaths
        ..clear()
        ..addAll(next);
      _sharedListRevision++;
      return true;
    }

    var changed = false;
    for (final path in paths) {
      final key = FileService.canonicalPathKey(path);
      if (key.isEmpty || _sharedPaths.containsKey(key)) continue;
      _sharedPaths[key] = path;
      changed = true;
    }
    if (changed) {
      _sharedListRevision++;
    }
    return changed;
  }

  bool removeSharedPath(String path) {
    if (!_shareFileList) return false;
    final key = FileService.canonicalPathKey(path);
    if (key.isEmpty) return false;
    if (_sharedPaths.remove(key) == null) return false;
    _sharedListRevision++;
    return true;
  }

  bool clearSharedList() {
    if (!_shareFileList || isAnyWorkbenchBusy) return false;
    _sharedPaths.clear();
    _sharedListRevision++;
    for (final listener in List<FileTaskListener>.of(_listeners)) {
      listener.onSharedListCleared?.call();
    }
    return true;
  }

  void _replaceSharedPath(String oldPath, String newPath) {
    if (!_shareFileList) return;
    final oldKey = FileService.canonicalPathKey(oldPath);
    final newKey = FileService.canonicalPathKey(newPath);
    if (oldKey.isEmpty || newKey.isEmpty || !_sharedPaths.containsKey(oldKey)) {
      return;
    }
    if (oldKey == newKey) {
      if (_sharedPaths[oldKey] == newPath) return;
      _sharedPaths[oldKey] = newPath;
      _sharedListRevision++;
      return;
    }
    final next = <String, String>{};
    for (final entry in _sharedPaths.entries) {
      if (entry.key == oldKey) {
        next.putIfAbsent(newKey, () => newPath);
      } else if (entry.key == newKey) {
        continue;
      } else {
        next[entry.key] = entry.value;
      }
    }
    _sharedPaths
      ..clear()
      ..addAll(next);
    _sharedListRevision++;
  }

  bool isFileLocked(String path) =>
      (_activeCountByKey[FileService.canonicalPathKey(path)] ?? 0) > 0;

  void addListener(FileTaskListener listener) {
    if (!_listeners.contains(listener)) {
      _listeners.add(listener);
    }
  }

  void removeListener(FileTaskListener listener) {
    _listeners.remove(listener);
  }

  Future<T> withFileLock<T>(String path, Future<T> Function() action) {
    return withFileLocks([path], action);
  }

  /// Acquires per-file async locks in sorted canonical-key order to prevent
  /// deadlocks when an operation touches two paths (e.g. rename or replace).
  Future<T> withFileLocks<T>(
    Iterable<String> paths,
    Future<T> Function() action,
  ) {
    final keys =
        paths
            .where((path) => path.trim().isNotEmpty)
            .map(FileService.canonicalPathKey)
            .toSet()
            .toList()
          ..sort();
    if (keys.isEmpty) {
      return action();
    }
    return _acquireKeys(keys, 0, action);
  }

  Future<T> _acquireKeys<T>(
    List<String> keys,
    int index,
    Future<T> Function() action,
  ) async {
    if (index >= keys.length) {
      return await action();
    }
    final key = keys[index];
    final previous = _tailByKey[key];
    final gate = Completer<void>();
    _tailByKey[key] = gate.future;
    _activeCountByKey[key] = (_activeCountByKey[key] ?? 0) + 1;

    try {
      if (previous != null) {
        await previous;
      }
      return await _acquireKeys(keys, index + 1, action);
    } finally {
      if (!gate.isCompleted) {
        gate.complete();
      }
      final nextCount = (_activeCountByKey[key] ?? 1) - 1;
      if (nextCount <= 0) {
        _activeCountByKey.remove(key);
        if (identical(_tailByKey[key], gate.future)) {
          _tailByKey.remove(key);
        }
      } else {
        _activeCountByKey[key] = nextCount;
      }
    }
  }

  void updateArtistSplitDelimiters(Iterable<String> delimiters) {
    final sanitized = AppConstants.sanitizeArtistSplitDelimiters(delimiters);
    if (listEquals(_artistSplitDelimiters, sanitized)) return;
    _artistSplitDelimiters = sanitized;
    final snapshot = List<String>.unmodifiable(_artistSplitDelimiters);
    for (final listener in List<FileTaskListener>.of(_listeners)) {
      listener.onArtistSplitDelimitersChanged?.call(snapshot);
    }
  }

  void notifyFileRenamed(String oldPath, String newPath) {
    _replaceSharedPath(oldPath, newPath);
    for (final listener in List<FileTaskListener>.of(_listeners)) {
      listener.onFileRenamed?.call(oldPath, newPath);
    }
  }

  void notifyFileReplaced(String oldPath, String newPath) {
    _replaceSharedPath(oldPath, newPath);
    for (final listener in List<FileTaskListener>.of(_listeners)) {
      listener.onFileReplaced?.call(oldPath, newPath);
    }
  }

  void notifyMetadataChanged({
    required String filePath,
    required String title,
    required List<String> artists,
    List<String>? rawArtists,
    required String album,
    String? embeddedLyrics,
  }) {
    for (final listener in List<FileTaskListener>.of(_listeners)) {
      listener.onMetadataChanged?.call(
        filePath: filePath,
        title: title,
        artists: artists,
        rawArtists: rawArtists,
        album: album,
        embeddedLyrics: embeddedLyrics,
      );
    }
  }

  void notifyLyricsChanged({required String filePath, String? embeddedLyrics}) {
    for (final listener in List<FileTaskListener>.of(_listeners)) {
      listener.onLyricsChanged?.call(
        filePath: filePath,
        embeddedLyrics: embeddedLyrics,
      );
    }
  }
}

/// Tracks a workbench's revision and lazy extension-filtered diff against
/// [FileTaskCoordinator]'s shared path list.
class SharedFileListCursor {
  SharedFileListCursor(this._coordinator, {required this.allowedExtensions});

  final FileTaskCoordinator _coordinator;
  final List<String> allowedExtensions;

  int _syncedRevision = -1;
  bool _pendingSync = false;

  bool get isInSync => _syncedRevision == _coordinator.sharedListRevision;
  bool get needsSync => _coordinator.shareFileList && !isInSync;

  void reset() {
    _syncedRevision = -1;
    _pendingSync = false;
  }

  void markSynced([int? revision]) {
    final target = revision ?? _coordinator.sharedListRevision;
    if (target > _syncedRevision) {
      _syncedRevision = target;
    }
  }

  void markCleared() {
    _syncedRevision = _coordinator.sharedListRevision;
    _pendingSync = false;
  }

  void markPendingSync() => _pendingSync = true;

  bool consumePendingSync() {
    if (!_pendingSync) return false;
    _pendingSync = false;
    return true;
  }

  void recordAdded(Iterable<String> paths, {bool replace = false}) {
    final prevRevision = _coordinator.sharedListRevision;
    final wasInSync = _syncedRevision == prevRevision;
    final changed = _coordinator.recordSharedPathsAdded(
      paths,
      replace: replace,
    );
    if (replace || (wasInSync && changed)) {
      _syncedRevision = _coordinator.sharedListRevision;
    }
  }

  void recordRemoved(String path) {
    final prevRevision = _coordinator.sharedListRevision;
    final wasInSync = _syncedRevision == prevRevision;
    final changed = _coordinator.removeSharedPath(path);
    if (wasInSync && changed) {
      _syncedRevision = _coordinator.sharedListRevision;
    }
  }

  ({int revision, Set<String> desiredKeys, List<String> missingPaths})?
  computeDiff(Iterable<String> currentPaths) {
    if (!_coordinator.shareFileList) return null;
    final targetRevision = _coordinator.sharedListRevision;
    if (_syncedRevision == targetRevision) return null;

    final desiredPaths = FileService.filterByExtensions(
      _coordinator.sharedPaths,
      allowedExtensions,
    );
    final desiredKeys = desiredPaths.map(FileService.canonicalPathKey).toSet();
    final existingKeys = currentPaths
        .map(FileService.canonicalPathKey)
        .where(desiredKeys.contains)
        .toSet();
    final missingPaths = <String>[];
    for (final path in desiredPaths) {
      final key = FileService.canonicalPathKey(path);
      if (existingKeys.add(key)) {
        missingPaths.add(path);
      }
    }
    return (
      revision: targetRevision,
      desiredKeys: desiredKeys,
      missingPaths: missingPaths,
    );
  }
}
