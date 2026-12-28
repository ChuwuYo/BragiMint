import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../constants.dart';
import '../models/spectrogram_models.dart';
import 'probe_service.dart';
import 'process_utils.dart';

/// Cooperative cancellation handle that aborts an active spectrogram render.
class SpectrogramCancelToken {
  bool _cancelled = false;
  final Completer<void> _cancelCompleter = Completer<void>();
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  Future<void> get cancelled => _cancelCompleter.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_cancelCompleter.isCompleted) {
      _cancelCompleter.complete();
    }
    final snapshot = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }

  void Function() onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }
}

/// Thrown internally when a spectrogram render is cancelled before completion.
class SpectrogramCancelledException implements Exception {
  const SpectrogramCancelledException();
}

/// Renders spectrogram PNG images from local audio files via FFmpeg.
class SpectrogramService {
  SpectrogramService({
    ProcessStarter? processStarter,
    Duration timeout = AppConstants.spectrogramRenderTimeout,
    Duration killGracePeriod = AppConstants.shortProcessKillGracePeriod,
    int maxOutputBytes = AppConstants.spectrogramMaxOutputBytes,
  }) : _processStarter = processStarter ?? Process.start,
       _timeout = timeout,
       _killGracePeriod = killGracePeriod,
       _maxOutputBytes = maxOutputBytes;

  static const int _maxStderrBytes = 8 * 1024;
  static const List<int> _pngSignature = [
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ];

  final ProcessStarter _processStarter;
  final Duration _timeout;
  final Duration _killGracePeriod;
  final int _maxOutputBytes;

  /// Builds the FFmpeg CLI arguments for rendering a PNG spectrogram to stdout.
  static List<String> buildArguments({
    required String filePath,
    required SpectrogramViewOptions options,
    int? sampleRate,
    int width = AppConstants.spectrogramDefaultWidth,
    int height = AppConstants.spectrogramDefaultHeight,
  }) {
    final stopHz = options.stopFrequencyHz(sampleRate: sampleRate);
    final paletteName = options.palette.name;
    final filter =
        'showspectrumpic=s=${width}x$height:mode=combined:'
        'color=$paletteName:scale=log:fscale=lin:legend=0:'
        'drange=${AppConstants.spectrogramDynamicRangeDb}:'
        'start=0:stop=$stopHz';
    return [
      '-hide_banner',
      '-nostdin',
      '-v',
      'error',
      '-i',
      filePath,
      '-filter_complex',
      '[0:a:0]$filter[spec]',
      '-map',
      '[spec]',
      '-frames:v',
      '1',
      '-f',
      'image2pipe',
      '-c:v',
      'png',
      'pipe:1',
    ];
  }

  /// Generates a PNG spectrogram for [filePath], terminating the FFmpeg process
  /// immediately on cancellation, timeout, or excessive output size.
  Future<Uint8List> generateSpectrogram({
    required String ffmpegExecutablePath,
    required String filePath,
    required SpectrogramViewOptions options,
    int? sampleRate,
    SpectrogramCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const SpectrogramCancelledException();
    }

    final arguments = buildArguments(
      filePath: filePath,
      options: options,
      sampleRate: sampleRate,
    );

    Process? process;
    var aborted = false;
    var timedOut = false;
    var outputTooLarge = false;
    Future<void>? terminationFuture;
    Timer? timeoutTimer;
    void Function()? unsubscribeCancel;
    StreamSubscription<List<int>>? stdoutSub;
    StreamSubscription<List<int>>? stderrSub;
    final runAbortCompleter = Completer<void>();

    void abortProcess() {
      if (aborted) return;
      aborted = true;
      final active = process;
      if (active != null && terminationFuture == null) {
        terminationFuture = terminateProcess(
          active,
          gracePeriod: _killGracePeriod,
        );
      }
      if (!runAbortCompleter.isCompleted) {
        runAbortCompleter.complete();
      }
    }

    final startFuture = _processStarter(ffmpegExecutablePath, arguments);
    unawaited(
      startFuture.then((lateProcess) {
        if (aborted) {
          unawaited(
            terminateProcess(lateProcess, gracePeriod: _killGracePeriod),
          );
        }
      }, onError: (Object _) {}),
    );

    final startAbortCompleter = Completer<void>();
    unsubscribeCancel = cancelToken?.onCancel(() {
      abortProcess();
      if (!startAbortCompleter.isCompleted) {
        startAbortCompleter.complete();
      }
    });
    timeoutTimer = Timer(_timeout, () {
      if (cancelToken?.isCancelled == true) return;
      timedOut = true;
      abortProcess();
      if (!startAbortCompleter.isCompleted) {
        startAbortCompleter.complete();
      }
    });

    try {
      final started = await Future.any<Process?>([
        startFuture,
        startAbortCompleter.future.then((_) => null),
      ]);
      if (started != null) {
        process = started;
      }
      if (started == null || aborted) {
        final active = process;
        if (active != null && terminationFuture == null) {
          terminationFuture = terminateProcess(
            active,
            gracePeriod: _killGracePeriod,
          );
        }
        if (cancelToken?.isCancelled == true) {
          throw const SpectrogramCancelledException();
        }
        if (timedOut) {
          _logError(
            filePath: filePath,
            stage: 'timeout',
            message: 'Timed out while starting ffmpeg',
            rawOutput: '',
          );
          throw SpectrogramException(
            SpectrogramErrorKind.timeout,
            detail: 'Timed out after ${_timeout.inSeconds}s',
          );
        }
        throw const SpectrogramCancelledException();
      }

      try {
        started.stdin.close().ignore();
      } on Object {
        // Best-effort close so subprocesses never wait on stdin.
      }

      final stdoutBuilder = BytesBuilder(copy: false);
      final stderrBuilder = BytesBuilder(copy: false);
      final stdoutDone = Completer<void>();
      final stderrDone = Completer<void>();

      stdoutSub = started.stdout.listen(
        (chunk) {
          if (aborted) return;
          if (stdoutBuilder.length + chunk.length > _maxOutputBytes) {
            outputTooLarge = true;
            abortProcess();
            return;
          }
          stdoutBuilder.add(chunk);
        },
        onDone: () {
          if (!stdoutDone.isCompleted) stdoutDone.complete();
        },
        onError: (Object _) {
          if (!stdoutDone.isCompleted) stdoutDone.complete();
        },
      );

      stderrSub = started.stderr.listen(
        (chunk) {
          final remaining = _maxStderrBytes - stderrBuilder.length;
          if (remaining <= 0) return;
          if (chunk.length <= remaining) {
            stderrBuilder.add(chunk);
          } else {
            stderrBuilder.add(chunk.sublist(0, remaining));
          }
        },
        onDone: () {
          if (!stderrDone.isCompleted) stderrDone.complete();
        },
        onError: (Object _) {
          if (!stderrDone.isCompleted) stderrDone.complete();
        },
      );

      final exitCode = await Future.any<int>([
        started.exitCode,
        runAbortCompleter.future.then((_) => -1),
      ]);
      if (aborted) {
        await terminationFuture;
      } else {
        await Future.any<void>([
          Future.wait<void>([stdoutDone.future, stderrDone.future]),
          runAbortCompleter.future,
        ]);
        if (aborted) {
          await terminationFuture;
        }
      }

      if (cancelToken?.isCancelled == true) {
        throw const SpectrogramCancelledException();
      }
      if (outputTooLarge) {
        _logError(
          filePath: filePath,
          stage: 'output_limit',
          message: 'Output exceeded $_maxOutputBytes bytes',
          rawOutput: '',
        );
        throw const SpectrogramException(SpectrogramErrorKind.invalidOutput);
      }
      if (timedOut) {
        final stderrText = _decodeBytes(stderrBuilder.takeBytes()).trim();
        _logError(
          filePath: filePath,
          stage: 'timeout',
          message: 'Timed out after ${_timeout.inSeconds}s',
          rawOutput: stderrText,
        );
        throw SpectrogramException(
          SpectrogramErrorKind.timeout,
          detail: 'Timed out after ${_timeout.inSeconds}s',
        );
      }

      final stderrText = _decodeBytes(stderrBuilder.takeBytes()).trim();
      if (exitCode != 0) {
        _logError(
          filePath: filePath,
          stage: 'ffmpeg',
          message: 'Exit code $exitCode',
          rawOutput: stderrText,
        );
        throw SpectrogramException(
          classifyStderr(stderrText),
          detail: stderrText,
        );
      }

      final bytes = stdoutBuilder.takeBytes();
      if (!isValidPng(bytes)) {
        _logError(
          filePath: filePath,
          stage: 'validate',
          message: 'Invalid PNG output (${bytes.length} bytes)',
          rawOutput: stderrText,
        );
        throw const SpectrogramException(SpectrogramErrorKind.invalidOutput);
      }

      return bytes;
    } on SpectrogramCancelledException {
      rethrow;
    } on SpectrogramException {
      rethrow;
    } on PathNotFoundException {
      throw const SpectrogramException(SpectrogramErrorKind.fileNotFound);
    } on PathAccessException {
      throw const SpectrogramException(SpectrogramErrorKind.permissionDenied);
    } on ProcessException catch (error) {
      _logError(
        filePath: filePath,
        stage: 'process_start',
        message: error.message,
        rawOutput: '$error',
      );
      throw SpectrogramException(
        SpectrogramErrorKind.processFailed,
        detail: error.message,
      );
    } finally {
      timeoutTimer.cancel();
      unsubscribeCancel?.call();
      await stdoutSub?.cancel();
      await stderrSub?.cancel();
      final pending = terminationFuture;
      if (pending != null) {
        await pending;
      }
    }
  }

  /// Checks whether [bytes] starts with the standard PNG signature.
  static bool isValidPng(Uint8List bytes) {
    if (bytes.length < _pngSignature.length) return false;
    for (var i = 0; i < _pngSignature.length; i++) {
      if (bytes[i] != _pngSignature[i]) return false;
    }
    return true;
  }

  /// Maps FFmpeg stderr output to a structured [SpectrogramErrorKind].
  static SpectrogramErrorKind classifyStderr(String stderr) {
    final lower = stderr.toLowerCase();
    if (lower.contains('matches no streams') ||
        lower.contains('does not contain any stream') ||
        lower.contains('no audio stream') ||
        lower.contains('stream map') && lower.contains('0:a:0')) {
      return SpectrogramErrorKind.noAudioStream;
    }
    if (lower.contains('no such file or directory') ||
        lower.contains('cannot find the file') ||
        lower.contains('cannot find the path')) {
      return SpectrogramErrorKind.fileNotFound;
    }
    if (lower.contains('permission denied') ||
        lower.contains('access is denied')) {
      return SpectrogramErrorKind.permissionDenied;
    }
    return SpectrogramErrorKind.processFailed;
  }

  /// Builds a sanitized PNG export filename derived from [audioFilePath].
  static String buildExportFileName(String audioFilePath) {
    final baseName = p.windows.basename(p.posix.basename(audioFilePath));
    var stem = p
        .basenameWithoutExtension(baseName)
        .replaceAll(
          AppConstants.invalidFilenameChars,
          AppConstants.invalidFilenameReplacement,
        )
        .trim();
    if (stem.isEmpty || stem == '.' || stem == '..') {
      stem = 'spectrogram';
    }
    return '${stem}_spectrogram.png';
  }

  /// Reads the file size and modification timestamp, or returns `null` when
  /// [filePath] does not point to an accessible regular file.
  static Future<SpectrogramFileFingerprint?> statFile(String filePath) async {
    try {
      final stat = await FileStat.stat(filePath);
      if (stat.type != FileSystemEntityType.file) {
        return null;
      }
      return SpectrogramFileFingerprint(
        sizeBytes: stat.size,
        modifiedMicros: stat.modified.microsecondsSinceEpoch,
      );
    } on FileSystemException {
      return null;
    }
  }

  static String _decodeBytes(List<int> bytes) {
    if (bytes.isEmpty) return '';
    try {
      return utf8.decode(bytes);
    } catch (_) {
      try {
        return systemEncoding.decode(bytes);
      } catch (_) {
        return utf8.decode(bytes, allowMalformed: true);
      }
    }
  }

  static void _logError({
    required String filePath,
    required String stage,
    required String message,
    required String rawOutput,
  }) => ProbeService.appendDiagnosticLog(
    fileName: AppConstants.spectrogramErrorLogFileName,
    stage: stage,
    fields: {'file': filePath, 'message': message},
    rawOutput: rawOutput,
    maxPreviewChars: 4000,
  );
}
