part of 'audio_provider.dart';

extension AudioProviderFileOps on AudioProvider {
  Future<void> addFilesWithMode(List<String> paths, FileAddMode mode) async {
    if (isBusy || paths.isEmpty) return;
    await addFiles(paths, replace: mode == FileAddMode.replace);
  }

  Future<void> addSingleFiles(List<String> paths) async {
    await addFilesWithMode(paths, singleFileAddMode);
  }

  Future<void> pickAndAddFiles() async {
    if (isBusy || _disposed) return;
    final paths = await _pickFiles();
    if (_disposed || isBusy || paths.isEmpty) return;
    await addSingleFiles(paths);
  }

  Future<({bool cancelled, int foundCount})> pickAndScanDirectory() async {
    if (isBusy || _disposed) return (cancelled: true, foundCount: 0);
    final dirPath = await _pickDirectory();
    if (dirPath == null || _disposed || isBusy) {
      return (cancelled: true, foundCount: 0);
    }
    return _runProcessing(() async {
      final files = await _scanDirectory(dirPath);
      if (_disposed) return (cancelled: true, foundCount: 0);
      if (files.isEmpty) {
        return (cancelled: false, foundCount: 0);
      }
      if (directoryAddMode == FileAddMode.replace) {
        await _ingestPaths(files, replace: true);
      } else {
        await _ingestPaths(files);
      }
      return (cancelled: false, foundCount: files.length);
    });
  }

  void _updateNewFileNames() {
    for (int i = 0; i < _files.length; i++) {
      final file = _files[i];
      if ((file.status == ProcessingStatus.success ||
              file.errorMessage == 'renameFailed') &&
          file.metadata != null) {
        file.newFileName = MetadataService.formatNewFileName(
          artist: file.namingArtist,
          artistPartsOverride: file.namingArtistParts,
          albumArtist: file.albumArtist,
          albumArtistPartsOverride: file.albumArtistParts,
          title: file.title,
          album: file.album,
          track: file.track,
          extension: file.extension,
          pattern: _pattern,
          unknownArtist: _unknownArtist,
          unknownTitle: _unknownTitle,
          unknownAlbum: _unknownAlbum,
          untitledTrack: _untitledTrack,
          artistSeparator: artistSeparator,
          allowedArtistSeparators: _allowedArtistSeparators,
          artistSplitDelimiters: _artistSplitDelimiters,
          maxArtistsInFileName: _maxArtistsInFileName,
          artistOverflowSuffix: _artistOverflowSuffix,
          currentFileName: file.originalFileName,
          index: i + 1,
        );
      }
    }
  }

  Future<int?> addDroppedPaths(List<String> rawPaths) async {
    if (isBusy || _disposed || rawPaths.isEmpty) return null;
    return _runProcessing(() async {
      final expanded = await _expandDroppedPaths(rawPaths);
      if (_disposed) return null;
      if (expanded.isEmpty) return 0;
      await _ingestPaths(expanded);
      return expanded.length;
    });
  }

  Future<void> addFiles(List<String> paths, {bool replace = false}) async {
    if (isBusy || paths.isEmpty) return;
    await _runProcessing(() => _ingestPaths(paths, replace: replace));
  }

  void _recordSharedPathsAdded(Iterable<String> paths, {bool replace = false}) {
    final prevRevision = _coordinator.sharedListRevision;
    final wasInSync = _syncedSharedRevision == prevRevision;
    final changed = _coordinator.recordSharedPathsAdded(
      paths,
      replace: replace,
    );
    if (replace || (wasInSync && changed)) {
      _syncedSharedRevision = _coordinator.sharedListRevision;
    }
  }

  void _recordSharedPathRemoved(String path) {
    final prevRevision = _coordinator.sharedListRevision;
    final wasInSync = _syncedSharedRevision == prevRevision;
    final changed = _coordinator.removeSharedPath(path);
    if (wasInSync && changed) {
      _syncedSharedRevision = _coordinator.sharedListRevision;
    }
  }

  Future<void> syncFromSharedList() async {
    if (_disposed || !_coordinator.shareFileList) return;
    if (isBusy) {
      _pendingSharedListSync = true;
      return;
    }
    final targetRevision = _coordinator.sharedListRevision;
    if (_syncedSharedRevision == targetRevision) return;

    final desiredPaths = FileService.filterByExtensions(
      _coordinator.sharedPaths,
      AppConstants.supportedAudioExtensions,
    );
    final desiredKeys = desiredPaths.map(_pathKey).toSet();
    final before = _files.length;
    _files.removeWhere((file) => !desiredKeys.contains(_pathKey(file.path)));
    final removedAny = _files.length != before;

    final existingKeys = _files.map((file) => _pathKey(file.path)).toSet();
    final missingPaths = <String>[];
    for (final path in desiredPaths) {
      final key = _pathKey(path);
      if (existingKeys.add(key)) {
        missingPaths.add(path);
      }
    }

    if (missingPaths.isEmpty) {
      _syncedSharedRevision = targetRevision;
      if (removedAny) {
        _updateNewFileNames();
        _safeNotifyListeners();
      }
      return;
    }

    await _runProcessing(
      () =>
          _ingestPaths(missingPaths, replace: false, syncToCoordinator: false),
    );
    if (_disposed) return;
    _syncedSharedRevision = targetRevision;
    if (_coordinator.shareFileList &&
        _coordinator.sharedListRevision != targetRevision) {
      unawaited(syncFromSharedList());
    }
  }

  Future<void> _ingestPaths(
    List<String> paths, {
    bool replace = false,
    bool syncToCoordinator = true,
  }) async {
    final existingKeys = replace
        ? <String>{}
        : _files.map((f) => _pathKey(f.path)).toSet();
    final newFiles = <AudioFile>[];
    for (final path in paths) {
      final key = _pathKey(path);
      if (!existingKeys.add(key)) continue;
      final file = File(path);
      if (await file.exists()) {
        final stat = await file.stat();
        newFiles.add(
          AudioFile(
            path: path,
            extension: p.extension(path),
            size: stat.size,
            modified: stat.modified,
            artistSplitDelimiters: _artistSplitDelimiters,
          ),
        );
      }
    }

    if (_disposed) return;
    if (replace) {
      _files = [];
    }
    if (syncToCoordinator && (newFiles.isNotEmpty || replace)) {
      _recordSharedPathsAdded(newFiles.map((f) => f.path), replace: replace);
    }
    if (newFiles.isEmpty) {
      if (replace) {
        _safeNotifyListeners();
      }
      return;
    }

    _files.addAll(newFiles);
    _sortFiles(_sortCriteria);
    _safeNotifyListeners();

    await _fetchMetadata(newFiles);
  }

  Future<void> _fetchMetadata(List<AudioFile> filesToProcess) async {
    int completed = 0;
    final total = filesToProcess.length;

    for (int i = 0; i < total; i += AppConstants.metadataConcurrency) {
      final chunk = filesToProcess
          .skip(i)
          .take(AppConstants.metadataConcurrency);
      await Future.wait(
        chunk.map((file) async {
          try {
            final metadata = await MetadataService.getMetadata(file.path);
            if (metadata != null) {
              final tagDetails = await MetadataService.getTagDetails(file.path);
              file.metadata = metadata;
              _applyTagArtists(file, tagDetails?.artists);
              _applyExtendedDetails(file, tagDetails);
              file.status = ProcessingStatus.success;
            } else {
              file.status = ProcessingStatus.error;
              file.errorMessage = 'metadataReadFailed';
            }
          } catch (e) {
            debugPrint('Error reading metadata for ${file.path}: $e');
            file.status = ProcessingStatus.error;
            file.errorMessage = e.toString();
          }
          completed++;
          _progress = completed / total;
        }),
      );
      _safeNotifyListeners();
    }

    _sortFiles(_sortCriteria);
    _updateNewFileNames();
    _safeNotifyListeners();
  }

  void removeFile(AudioFile file) {
    if (isBusy) return;
    final targetKey = _pathKey(file.path);
    final before = _files.length;
    _files.removeWhere(
      (f) => identical(f, file) || _pathKey(f.path) == targetKey,
    );
    if (_files.length != before) {
      _recordSharedPathRemoved(file.path);
      _updateNewFileNames();
      _safeNotifyListeners();
    }
  }

  Future<void> clearFiles() async {
    if (isBusy) return;
    if (_coordinator.shareFileList) {
      _coordinator.clearSharedList();
      return;
    }
    _files = [];
    _safeNotifyListeners();
  }

  Future<({int renamed, int failed})> renameAll() async {
    if (isBusy) return (renamed: 0, failed: 0);
    return _runProcessing(() async {
      final wasInSync =
          _syncedSharedRevision == _coordinator.sharedListRevision;
      final filesToRename = _files.where(_isRenameCandidate).toList();

      if (filesToRename.isEmpty) {
        if (!_coordinator.shareFileList) {
          _files.removeWhere((f) => f.status == ProcessingStatus.success);
        }
        return (renamed: 0, failed: 0);
      }

      final renameSet = filesToRename.toSet();
      final occupied = <String>{
        for (final f in _files)
          if (!renameSet.contains(f)) _pathKey(f.path),
      };

      var successCount = 0;
      final renamed = <AudioFile>[];
      final stopwatch = Stopwatch()..start();
      for (var i = 0; i < filesToRename.length; i++) {
        final file = filesToRename[i];
        final newName = p.basename(file.newFileName!);
        final targetPath = p.join(p.dirname(file.path), newName);
        final targetKey = _pathKey(targetPath);

        var success = false;
        if (!occupied.contains(targetKey)) {
          occupied.add(targetKey);
          success = await _coordinator.withFileLocks([
            file.path,
            targetPath,
          ], () => FileService.renameFile(file.path, newName));
          if (!success) occupied.remove(targetKey);
        }
        if (success) {
          successCount++;
          renamed.add(file);
          file.status = ProcessingStatus.success;
          file.errorMessage = null;
          _coordinator.notifyFileRenamed(file.path, targetPath);
          if (_coordinator.shareFileList) {
            final idx = _files.indexWhere(
              (f) =>
                  identical(f, file) || _pathKey(f.path) == _pathKey(file.path),
            );
            if (idx >= 0) {
              _files[idx] = file.withPath(
                targetPath,
                newFileName: p.basename(targetPath),
                status: ProcessingStatus.success,
                clearErrorMessage: true,
              );
            }
          }
        } else {
          file.status = ProcessingStatus.error;
          file.errorMessage = 'renameFailed';
        }
        if (_disposed) {
          return (
            renamed: successCount,
            failed: filesToRename.length - successCount,
          );
        }
        _progress = (i + 1) / filesToRename.length;

        // Throttle UI updates to ~60fps (16ms) or update on the last item
        if (stopwatch.elapsedMilliseconds > 16 ||
            i == filesToRename.length - 1) {
          _safeNotifyListeners();
          stopwatch.reset();
        }
      }

      if (_coordinator.shareFileList) {
        _sortFiles(_sortCriteria);
        _updateNewFileNames();
        if (wasInSync) {
          _syncedSharedRevision = _coordinator.sharedListRevision;
        }
      } else {
        _files.removeWhere(
          (f) => renamed.contains(f) || f.status == ProcessingStatus.success,
        );
        if (_files.isNotEmpty) {
          _updateNewFileNames();
        }
      }
      return (
        renamed: successCount,
        failed: filesToRename.length - successCount,
      );
    });
  }

  void _sortFiles(String criteria) {
    _files.sort((a, b) {
      final cmp = switch (criteria) {
        'artist' => a.trackArtist.compareTo(b.trackArtist),
        'title' => a.title.compareTo(b.title),
        'size' => a.size.compareTo(b.size),
        'modified' => a.modified.compareTo(b.modified),
        _ => a.originalFileName.compareTo(b.originalFileName),
      };
      return _sortAscending ? cmp : -cmp;
    });
  }

  void _handleCoordinatorSharedListCleared() {
    if (_disposed || isBusy) return;
    _files = [];
    _syncedSharedRevision = _coordinator.sharedListRevision;
    _pendingSharedListSync = false;
    _safeNotifyListeners();
  }

  void _handleCoordinatorArtistSplitDelimitersChanged(List<String> delimiters) {
    if (_disposed) return;
    _applyArtistSplitDelimitersLocally(delimiters);
  }

  void _handleCoordinatorLyricsChanged({
    required String filePath,
    String? embeddedLyrics,
  }) {
    if (_disposed || embeddedLyrics == null) return;
    final key = _pathKey(filePath);
    for (final file in _files) {
      if (_pathKey(file.path) == key) {
        file.lyrics = _normalizeNullableText(embeddedLyrics);
        _safeNotifyListeners();
        return;
      }
    }
  }

  void _handleCoordinatorFileReplaced(String oldPath, String newPath) {
    if (_disposed) return;
    if (isBusy) {
      _pendingReplacedFiles.add((oldPath, newPath));
      return;
    }
    _applyFileReplaced(oldPath, newPath);
  }

  void _applyFileReplaced(String oldPath, String newPath) {
    final oldKey = _pathKey(oldPath);
    final newKey = _pathKey(newPath);
    if (oldKey == newKey) {
      for (final file in _files) {
        if (_pathKey(file.path) == oldKey) {
          unawaited(_refreshReplacedFileInPlace(file));
          return;
        }
      }
      return;
    }
    final before = _files.length;
    _files.removeWhere((file) => _pathKey(file.path) == oldKey);
    if (_files.length != before) {
      _updateNewFileNames();
      _safeNotifyListeners();
    }
  }

  Future<void> _refreshReplacedFileInPlace(AudioFile file) async {
    if (_disposed) return;
    try {
      final stat = await File(file.path).stat();
      if (_disposed || stat.type == FileSystemEntityType.notFound) return;
      final metadata = await MetadataService.getMetadata(file.path);
      final details = await MetadataService.getTagDetails(file.path);
      if (_disposed || !_files.contains(file)) return;
      if (metadata != null) {
        file.metadata = metadata;
      }
      if (details != null) {
        _applyTagArtists(file, details.artists);
        _applyExtendedDetails(file, details);
      }
      _updateNewFileNames();
      _safeNotifyListeners();
    } catch (_) {}
  }
}
