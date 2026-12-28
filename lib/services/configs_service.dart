import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import '../models/app_configs.dart';
import '../constants.dart';
import 'file_service.dart';
import 'platform_paths.dart';

class AppConfigsStore {
  AppConfigsStore({
    @visibleForTesting List<File>? currentConfigFiles,
    @visibleForTesting List<File>? legacyConfigFiles,
    @visibleForTesting File? exeConfigFile,
    @visibleForTesting File? userConfigFile,
    @visibleForTesting bool? isSystemLocationOverride,
    @visibleForTesting
    Future<bool> Function(File file, String content)? writeOverride,
  }) : _currentConfigFiles = currentConfigFiles,
       _legacyConfigFiles = legacyConfigFiles,
       _exeConfigFile = exeConfigFile,
       _userConfigFile = userConfigFile,
       _isSystemLocationOverride = isSystemLocationOverride,
       _writeOverride = writeOverride;

  static const _fileName = AppConstants.settingsFileName;
  final List<File>? _currentConfigFiles;
  final List<File>? _legacyConfigFiles;
  final File? _exeConfigFile;
  final File? _userConfigFile;
  final bool? _isSystemLocationOverride;
  final Future<bool> Function(File file, String content)? _writeOverride;
  AppConfigs? _lastQueued;
  AppConfigs? _lastSaved;
  Timer? _debounce;
  Future<bool>? _inFlightSave;

  void setBaseline(AppConfigs settings) {
    _lastQueued = settings;
    _lastSaved = settings;
  }

  Future<AppConfigs?> load() async {
    final isInstalled = _isSystemLocation();
    final exeFile = _exeConfigFile ?? File(_exeConfigPath(_fileName));
    final userFile =
        _userConfigFile ??
        File(_userConfigPath(AppConstants.appName, _fileName));
    final currentCandidates =
        _currentConfigFiles ??
        (isInstalled ? [userFile, exeFile] : [exeFile, userFile]);
    var hasCurrentFile = false;
    for (final file in currentCandidates) {
      try {
        if (await file.exists()) {
          hasCurrentFile = true;
        }
      } on FileSystemException {
        // Permission or I/O errors while probing a current config path must
        // not silently fall back to legacy ReMusic settings.
        hasCurrentFile = true;
      } on Object {
        // Treat unexpected errors as non-fatal and continue probing candidates.
      }
      final settings = await _tryRead(file);
      if (settings != null) return settings;
    }
    // If a current settings file already exists (even if unreadable/corrupt),
    // do not silently fall back to legacy ReMusic settings.
    if (hasCurrentFile) return null;

    // Read-only migration fallback for users upgrading from ReMusic.
    final legacyExeFile = File(
      _exeConfigPath(AppConstants.legacySettingsFileName),
    );
    final legacyUserFile = File(
      _userConfigPath(
        AppConstants.legacyAppName,
        AppConstants.legacySettingsFileName,
      ),
    );
    final legacyCandidates =
        _legacyConfigFiles ??
        (isInstalled
            ? [legacyUserFile, legacyExeFile]
            : [legacyExeFile, legacyUserFile]);
    for (final file in legacyCandidates) {
      final settings = await _tryRead(file);
      if (settings != null) return settings;
    }
    return null;
  }

  void scheduleSave(AppConfigs settings) {
    if (_lastSaved == settings && _lastQueued == settings) return;
    _lastQueued = settings;
    _debounce?.cancel();
    _debounce = Timer(AppConstants.settingsSaveDebounce, () {
      unawaited(_runQueuedSave());
    });
  }

  /// Cancels any pending debounce timer and waits until the latest queued
  /// settings snapshot is written to disk.
  ///
  /// Returns `false` if a write fails so shutdown paths never retry forever.
  Future<bool> flush() async {
    while (true) {
      _debounce?.cancel();
      _debounce = null;
      final inFlight = _inFlightSave;
      if (inFlight != null) {
        final saved = await inFlight;
        if (!saved && _lastQueued != null && _lastSaved != _lastQueued) {
          return false;
        }
        continue;
      }
      final toSave = _lastQueued;
      if (toSave == null || _lastSaved == toSave) return true;
      final saved = await _runQueuedSave();
      if (!saved) return false;
    }
  }

  Future<bool> _runQueuedSave() async {
    final existing = _inFlightSave;
    if (existing != null) return existing;
    final toSave = _lastQueued;
    if (toSave == null || _lastSaved == toSave) return true;
    final future = _save(toSave);
    _inFlightSave = future;
    var saved = false;
    try {
      saved = await future;
      if (saved) _lastSaved = toSave;
      return saved;
    } finally {
      if (identical(_inFlightSave, future)) {
        _inFlightSave = null;
      }
      if (saved && _lastQueued != null && _lastSaved != _lastQueued) {
        _debounce?.cancel();
        _debounce = Timer(AppConstants.settingsSaveDebounce, () {
          unawaited(_runQueuedSave());
        });
      }
    }
  }

  Future<AppConfigs?> _tryRead(File file) async {
    try {
      if (!await file.exists()) return null;
      final text = await file.readAsString();
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) return null;
      return AppConfigs.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  Future<bool> saveForTesting(AppConfigs settings) => _save(settings);

  Future<bool> _save(AppConfigs settings) async {
    final content = const JsonEncoder.withIndent(
      AppConstants.jsonIndent,
    ).convert(settings.toJson());
    final exeFile = _exeConfigFile ?? File(_exeConfigPath(_fileName));
    final userFile =
        _userConfigFile ??
        File(_userConfigPath(AppConstants.appName, _fileName));

    // In portable (non-installed) directories, prefer the exe directory when
    // its config already exists or no per-user config exists yet. Installed
    // builds (including custom Setup.exe directories) always prefer user data.
    final preferExe =
        !_isSystemLocation() &&
        (exeFile.existsSync() || !userFile.existsSync());

    if (preferExe) {
      if (await _tryWrite(exeFile, content)) return true;
      return _tryWrite(userFile, content);
    }

    if (await _tryWrite(userFile, content)) return true;
    return _tryWrite(exeFile, content);
  }

  static int _tempFileCounter = 0;

  Future<bool> _tryWrite(File file, String content) async {
    final override = _writeOverride;
    if (override != null) return override(file, content);
    File? tempFile;
    try {
      await file.parent.create(recursive: true);
      final id =
          '${pid}_${DateTime.now().microsecondsSinceEpoch}_${_tempFileCounter++}';
      tempFile = File('${file.path}.tmp.$id');
      await tempFile.writeAsString(content, flush: true);
      await FileService.replaceFileAtomically(tempFile.path, file.path);
      return true;
    } catch (_) {
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
      return false;
    }
  }

  String _exeConfigPath(String fileName) {
    return p.join(PlatformPaths.executableDir(), 'configs', fileName);
  }

  bool _isSystemLocation() =>
      _isSystemLocationOverride ??
      PlatformPaths.isSystemLocation(
        PlatformPaths.executableDir(),
        isLinux: Platform.isLinux,
      );

  String _userConfigPath(String appFolder, String fileName) {
    return userConfigPath(appFolder, fileName);
  }

  /// Per-user config location: `%LOCALAPPDATA%`/`%APPDATA%` on Windows,
  /// `$XDG_CONFIG_HOME` or `$HOME/.config` on Linux.
  @visibleForTesting
  static String userConfigPath(
    String appFolder,
    String fileName, {
    Map<String, String>? environment,
    bool? isLinux,
  }) {
    final env = environment ?? Platform.environment;
    final base = (isLinux ?? Platform.isLinux)
        ? PlatformPaths.xdgDir('XDG_CONFIG_HOME', '.config', environment: env)
        : PlatformPaths.windowsUserDataDir(environment: env);
    return p.join(base ?? Directory.current.path, appFolder, fileName);
  }
}
