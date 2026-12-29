import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../constants.dart';
import 'file_service.dart';
import 'http_source_support.dart';

/// Cooperative cancellation handle that aborts active stream downloads immediately.
class CancelToken {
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

enum DownloadErrorKind {
  network,
  rateLimited,
  unsafeUrl,
  tooManyRedirects,
  tooLarge,
  timeout,
  checksumMismatch,
  fileSystem,
  cancelled,
}

class DownloadException implements Exception {
  const DownloadException(this.kind, [this.detail]);

  final DownloadErrorKind kind;
  final String? detail;

  @override
  String toString() => detail == null
      ? 'DownloadException($kind)'
      : 'DownloadException($kind: $detail)';
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// Shared streaming HTTPS downloader with allowlist, deadline, cancellation,
/// symlink refusal, SHA-256 verification, and atomic file replacement.
abstract final class HttpDownloadSupport {
  static final RegExp _sha256LinePattern = RegExp(
    r'^([0-9a-fA-F]{64})(?:\s+.*)?$',
  );

  static bool isTrustedHttpsUri(Uri uri, List<String> allowedHostSuffixes) {
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    return allowedHostSuffixes.any(
      (suffix) => host == suffix || host.endsWith('.$suffix'),
    );
  }

  static String? parseSha256Text(String raw) {
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final match = _sha256LinePattern.firstMatch(trimmed);
      return match?.group(1)?.toLowerCase();
    }
    return null;
  }

  static Future<String> downloadToFile({
    required http.Client client,
    required Uri uri,
    required String targetPath,
    required int maxBytes,
    required Duration timeout,
    required bool Function(Uri uri) isTrustedUri,
    Map<String, String> headers = const {},
    int maxRedirects = AppConstants.httpMaxRedirects,
    int expectedSize = 0,
    String? expectedSha256,
    String partFileSuffix = AppConstants.updatePartFileSuffix,
    DateTime Function()? clock,
    CancelToken? cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onVerifying,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const DownloadException(DownloadErrorKind.cancelled);
    }
    if (expectedSize > maxBytes) {
      throw const DownloadException(DownloadErrorKind.tooLarge);
    }

    final now = clock ?? DateTime.now;
    final targetFile = File(targetPath);
    try {
      await targetFile.parent.create(recursive: true);
    } on FileSystemException catch (e) {
      throw DownloadException(DownloadErrorKind.fileSystem, e.message);
    }

    final partFile = File('$targetPath$partFileSuffix');
    if (FileSystemEntity.isLinkSync(partFile.path) ||
        FileSystemEntity.isLinkSync(targetPath)) {
      throw const DownloadException(
        DownloadErrorKind.fileSystem,
        'Refusing to write through symbolic link',
      );
    }

    final opened = await HttpSourceSupport.openBoundedHttpsStream(
      client,
      uri,
      timeout: timeout,
      clock: now,
      maxRedirects: maxRedirects,
      headers: headers,
      swallowSendErrors: true,
      isCancelled: () => cancelToken?.isCancelled ?? false,
      cancelFuture: cancelToken?.cancelled,
      validateUri: (target, _, _) => isTrustedUri(target),
    );
    if (cancelToken?.isCancelled == true) {
      if (opened case BoundedStreamSuccess(:final response)) {
        await HttpSourceSupport.cancelStream(response.stream);
      }
      throw const DownloadException(DownloadErrorKind.cancelled);
    }

    final http.StreamedResponse response;
    final DateTime deadline;
    switch (opened) {
      case BoundedStreamHttpError(
        :final statusCode,
        :final retryAfterHeader,
        :final rateLimitRemainingHeader,
      ):
        throw httpErrorToException(
          statusCode,
          retryAfterHeader: retryAfterHeader,
          rateLimitRemainingHeader: rateLimitRemainingHeader,
        );
      case BoundedStreamRejected(:final reason):
        throw rejectedFailureToException(reason);
      case BoundedStreamSuccess(
        response: final res,
        deadline: final streamDeadline,
      ):
        response = res;
        deadline = streamDeadline;
    }

    final totalBytes =
        response.contentLength != null && response.contentLength! > 0
        ? response.contentLength!
        : expectedSize;
    if (totalBytes > maxBytes) {
      await HttpSourceSupport.cancelStream(response.stream);
      throw const DownloadException(DownloadErrorKind.tooLarge);
    }

    final remaining = deadline.difference(now());
    if (remaining <= Duration.zero) {
      await HttpSourceSupport.cancelStream(response.stream);
      throw const DownloadException(DownloadErrorKind.timeout);
    }

    IOSink? sink;
    var received = 0;
    final normalizedExpectedSha = expectedSha256?.trim().toLowerCase();
    final shouldVerifySha256 =
        normalizedExpectedSha != null && normalizedExpectedSha.isNotEmpty;
    final digestSink = shouldVerifySha256 ? _DigestSink() : null;
    final hasher = shouldVerifySha256
        ? sha256.startChunkedConversion(digestSink!)
        : null;
    var completed = false;
    var streamSubscribed = false;
    StreamSubscription<List<int>>? sub;
    Timer? timer;
    void Function()? detachCancel;

    try {
      sink = partFile.openWrite();
      final completer = Completer<void>();

      void finishError(Object error, [StackTrace? stack]) {
        if (completer.isCompleted) return;
        timer?.cancel();
        if (sub != null) {
          unawaited(sub.cancel().catchError((Object _) {}));
        }
        completer.completeError(error, stack ?? StackTrace.current);
      }

      void finishOk() {
        if (completer.isCompleted) return;
        timer?.cancel();
        completer.complete();
      }

      timer = Timer(remaining, () {
        finishError(const DownloadException(DownloadErrorKind.timeout));
      });

      if (cancelToken != null) {
        detachCancel = cancelToken.onCancel(() {
          finishError(const DownloadException(DownloadErrorKind.cancelled));
        });
      }

      unawaited(
        sink.done.catchError((Object error, StackTrace stack) {
          finishError(
            error is FileSystemException
                ? DownloadException(DownloadErrorKind.fileSystem, error.message)
                : DownloadException(
                    DownloadErrorKind.fileSystem,
                    error.toString(),
                  ),
            stack,
          );
        }),
      );

      if (!completer.isCompleted) {
        streamSubscribed = true;
        sub = response.stream.listen(
          (chunk) {
            if (completer.isCompleted) return;
            if (cancelToken?.isCancelled == true) {
              finishError(const DownloadException(DownloadErrorKind.cancelled));
              return;
            }
            if (now().isAfter(deadline)) {
              finishError(const DownloadException(DownloadErrorKind.timeout));
              return;
            }
            received += chunk.length;
            if (received > maxBytes) {
              finishError(const DownloadException(DownloadErrorKind.tooLarge));
              return;
            }
            hasher?.add(chunk);
            sink!.add(chunk);
            onProgress?.call(received, totalBytes);
          },
          onError: (Object error, StackTrace stack) {
            if (error is DownloadException) {
              finishError(error, stack);
            } else {
              finishError(
                DownloadException(DownloadErrorKind.network, error.toString()),
                stack,
              );
            }
          },
          onDone: finishOk,
          cancelOnError: true,
        );
      }

      await completer.future;
      if (cancelToken?.isCancelled == true) {
        throw const DownloadException(DownloadErrorKind.cancelled);
      }
      if (expectedSize > 0 && received != expectedSize) {
        throw DownloadException(
          DownloadErrorKind.network,
          'Incomplete download ($received / $expectedSize)',
        );
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (cancelToken?.isCancelled == true) {
        throw const DownloadException(DownloadErrorKind.cancelled);
      }

      if (shouldVerifySha256) {
        onVerifying?.call();
        hasher!.close();
        final actualHex = digestSink!.value!.toString().toLowerCase();
        if (actualHex != normalizedExpectedSha) {
          throw const DownloadException(DownloadErrorKind.checksumMismatch);
        }
        if (cancelToken?.isCancelled == true) {
          throw const DownloadException(DownloadErrorKind.cancelled);
        }
      }

      await FileService.replaceFileAtomically(partFile.path, targetPath);
      completed = true;
      return targetPath;
    } on DownloadException {
      rethrow;
    } on FileSystemException catch (e) {
      throw DownloadException(DownloadErrorKind.fileSystem, e.message);
    } on Object catch (e) {
      throw DownloadException(DownloadErrorKind.network, e.toString());
    } finally {
      timer?.cancel();
      detachCancel?.call();
      if (sub != null) {
        unawaited(sub.cancel().catchError((Object _) {}));
      } else if (!streamSubscribed) {
        unawaited(HttpSourceSupport.cancelStream(response.stream));
      }
      if (sink != null) {
        try {
          await sink.close();
        } on Object {
          // Best-effort close.
        }
      }
      if (!completed) {
        await _tryDelete(partFile);
      }
    }
  }

  static Future<bool?> verifyFileSha256(
    String filePath,
    String expectedSha256, {
    bool deleteOnMismatch = false,
  }) async {
    if (FileSystemEntity.isLinkSync(filePath)) return false;
    final file = File(filePath);
    try {
      if (!await file.exists()) return null;
      final digest = await sha256.bind(file.openRead()).first;
      final matches =
          digest.toString().toLowerCase() == expectedSha256.toLowerCase();
      if (!matches && deleteOnMismatch) {
        await _tryDelete(file);
      }
      return matches;
    } on FileSystemException {
      return null;
    }
  }

  static DownloadException httpErrorToException(
    int statusCode, {
    String? retryAfterHeader,
    String? rateLimitRemainingHeader,
  }) {
    final isRateLimited =
        statusCode == 429 ||
        (statusCode == 403 &&
            (rateLimitRemainingHeader?.trim() == '0' ||
                (retryAfterHeader != null &&
                    retryAfterHeader.trim().isNotEmpty)));
    if (isRateLimited) {
      return DownloadException(DownloadErrorKind.rateLimited, '$statusCode');
    }
    return DownloadException(DownloadErrorKind.network, '$statusCode');
  }

  static DownloadException rejectedFailureToException(
    BoundedFetchFailure reason,
  ) => switch (reason) {
    BoundedFetchFailure.timeout => const DownloadException(
      DownloadErrorKind.timeout,
    ),
    BoundedFetchFailure.unsafeUri => const DownloadException(
      DownloadErrorKind.unsafeUrl,
    ),
    BoundedFetchFailure.tooManyRedirects => const DownloadException(
      DownloadErrorKind.tooManyRedirects,
    ),
    BoundedFetchFailure.tooLarge => const DownloadException(
      DownloadErrorKind.tooLarge,
    ),
    BoundedFetchFailure.cancelled => const DownloadException(
      DownloadErrorKind.cancelled,
    ),
    BoundedFetchFailure.redirectFailed || BoundedFetchFailure.streamError =>
      const DownloadException(DownloadErrorKind.network),
  };

  static Future<void> _tryDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }
}
