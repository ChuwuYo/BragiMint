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

typedef ContentRange = ({int start, int end, int total});

class _IdleStallException implements Exception {
  const _IdleStallException();
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// Shared streaming HTTPS downloader with allowlist, overall deadline, idle
/// stall detection, RFC 9110 Range/If-Range resume, bounded retries,
/// cancellation, symlink refusal, SHA-256 verification, and atomic replace.
abstract final class HttpDownloadSupport {
  static final RegExp _sha256LinePattern = RegExp(
    r'^([0-9a-fA-F]{64})(?:\s+.*)?$',
  );
  static final RegExp _contentRangePattern = RegExp(
    r'^bytes\s+(\d+)-(\d+)/(\d+)$',
    caseSensitive: false,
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

  static ContentRange? parseContentRange(String? header) {
    if (header == null) return null;
    final match = _contentRangePattern.firstMatch(header.trim());
    if (match == null) return null;
    final start = int.tryParse(match.group(1)!);
    final end = int.tryParse(match.group(2)!);
    final total = int.tryParse(match.group(3)!);
    if (start == null || end == null || total == null) return null;
    if (start < 0 || end < start || total <= end) return null;
    return (start: start, end: end, total: total);
  }

  static String? extractRangeValidator(Map<String, String> headers) {
    final etag = headers['etag']?.trim();
    if (etag != null &&
        etag.isNotEmpty &&
        !etag.startsWith('W/') &&
        !etag.startsWith('w/')) {
      return etag;
    }
    final lastModified = headers['last-modified']?.trim();
    if (lastModified != null && lastModified.isNotEmpty) {
      return lastModified;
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
    Duration connectTimeout = AppConstants.httpDownloadConnectTimeout,
    Duration idleTimeout = AppConstants.httpDownloadIdleTimeout,
    int maxRetries = AppConstants.httpDownloadMaxRetries,
    bool retryInitialConnection = true,
    Duration retryBaseDelay = AppConstants.httpBaseRetryDelay,
    Duration retryMaxDelay = AppConstants.httpMaxRetryDelay,
    DateTime Function()? clock,
    CancelToken? cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onVerifying,
    Future<void> Function(Duration duration)? delay,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const DownloadException(DownloadErrorKind.cancelled);
    }
    if (expectedSize > maxBytes) {
      throw const DownloadException(DownloadErrorKind.tooLarge);
    }

    final now = clock ?? DateTime.now;
    final sleep = delay ?? Future<void>.delayed;
    final effectiveMaxRetries = maxRetries < 0 ? 0 : maxRetries;
    final overallDeadline = now().add(timeout);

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

    final normalizedExpectedSha = expectedSha256?.trim().toLowerCase();
    final shouldVerifySha256 =
        normalizedExpectedSha != null && normalizedExpectedSha.isNotEmpty;

    var received = 0;
    var totalBytes = expectedSize;
    var didResume = false;
    var supportsRanges = true;
    String? rangeValidator;
    var completed = false;

    Future<void> waitForRetryOrThrow(
      int attempt, {
      required DownloadException Function() onExhausted,
    }) async {
      if (cancelToken?.isCancelled == true) {
        throw const DownloadException(DownloadErrorKind.cancelled);
      }
      if (attempt >= effectiveMaxRetries) {
        throw onExhausted();
      }
      final remaining = overallDeadline.difference(now());
      if (remaining <= Duration.zero) {
        throw const DownloadException(DownloadErrorKind.timeout);
      }
      final wait = _computeBackoff(
        attempt: attempt,
        baseDelay: retryBaseDelay,
        maxDelay: retryMaxDelay,
        remaining: remaining,
      );
      final slept = await _sleepCancellable(wait, sleep, cancelToken);
      if (!slept || cancelToken?.isCancelled == true) {
        throw const DownloadException(DownloadErrorKind.cancelled);
      }
      if (overallDeadline.difference(now()) <= Duration.zero) {
        throw const DownloadException(DownloadErrorKind.timeout);
      }
    }

    try {
      for (var attempt = 0; ; attempt++) {
        if (cancelToken?.isCancelled == true) {
          throw const DownloadException(DownloadErrorKind.cancelled);
        }
        final remainingBeforeOpen = overallDeadline.difference(now());
        if (remainingBeforeOpen <= Duration.zero) {
          throw const DownloadException(DownloadErrorKind.timeout);
        }

        final wantResume =
            received > 0 &&
            supportsRanges &&
            (rangeValidator != null || shouldVerifySha256);
        final attemptHeaders = Map<String, String>.of(headers);
        if (wantResume) {
          attemptHeaders['Range'] = 'bytes=$received-';
          if (rangeValidator != null) {
            attemptHeaders['If-Range'] = rangeValidator;
          }
        }

        final canRetryHere =
            (received > 0 || retryInitialConnection) &&
            attempt < effectiveMaxRetries;
        final openDeadline = connectTimeout > Duration.zero
            ? _earlierDeadline(overallDeadline, now().add(connectTimeout))
            : overallDeadline;

        final opened = await HttpSourceSupport.openBoundedHttpsStream(
          client,
          uri,
          timeout: timeout,
          deadline: openDeadline,
          clock: now,
          maxRedirects: maxRedirects,
          acceptedStatusCodes: wantResume ? const {200, 206} : const {200},
          headers: attemptHeaders,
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
        switch (opened) {
          case BoundedStreamHttpError(
            :final statusCode,
            :final retryAfterHeader,
            :final rateLimitRemainingHeader,
          ):
            if (statusCode == 416 && wantResume) {
              received = 0;
              didResume = false;
              supportsRanges = false;
              rangeValidator = null;
              await _tryDelete(partFile);
              await waitForRetryOrThrow(
                attempt,
                onExhausted: () => httpErrorToException(
                  statusCode,
                  retryAfterHeader: retryAfterHeader,
                  rateLimitRemainingHeader: rateLimitRemainingHeader,
                ),
              );
              continue;
            }
            final err = httpErrorToException(
              statusCode,
              retryAfterHeader: retryAfterHeader,
              rateLimitRemainingHeader: rateLimitRemainingHeader,
            );
            if ((statusCode == 408 || statusCode >= 500) && canRetryHere) {
              await waitForRetryOrThrow(attempt, onExhausted: () => err);
              continue;
            }
            throw err;
          case BoundedStreamRejected(:final reason):
            final err = rejectedFailureToException(reason);
            if (reason == BoundedFetchFailure.streamError && canRetryHere) {
              await waitForRetryOrThrow(attempt, onExhausted: () => err);
              continue;
            }
            if (reason == BoundedFetchFailure.timeout &&
                overallDeadline.difference(now()) > Duration.zero &&
                canRetryHere) {
              await waitForRetryOrThrow(attempt, onExhausted: () => err);
              continue;
            }
            throw err;
          case BoundedStreamSuccess(response: final res):
            response = res;
        }

        final FileMode fileMode;
        if (response.statusCode == 206) {
          final range = parseContentRange(response.headers['content-range']);
          final rangeValid =
              range != null &&
              range.start == received &&
              range.total <= maxBytes &&
              (expectedSize <= 0 || range.total == expectedSize) &&
              (totalBytes <= 0 || range.total == totalBytes);
          if (!rangeValid) {
            await HttpSourceSupport.cancelStream(response.stream);
            received = 0;
            didResume = false;
            supportsRanges = false;
            rangeValidator = null;
            await _tryDelete(partFile);
            await waitForRetryOrThrow(
              attempt,
              onExhausted: () => const DownloadException(
                DownloadErrorKind.network,
                'Invalid Content-Range',
              ),
            );
            continue;
          }
          didResume = true;
          totalBytes = range.total;
          fileMode = FileMode.append;
        } else {
          final responseTotal =
              response.contentLength != null && response.contentLength! > 0
              ? response.contentLength!
              : expectedSize;
          if (responseTotal > maxBytes) {
            await HttpSourceSupport.cancelStream(response.stream);
            throw const DownloadException(DownloadErrorKind.tooLarge);
          }
          if (received > 0) {
            received = 0;
            didResume = false;
            onProgress?.call(0, responseTotal);
          }
          totalBytes = responseTotal;
          fileMode = FileMode.write;
          if (response.headers['accept-ranges']?.toLowerCase().trim() ==
              'none') {
            supportsRanges = false;
          }
          rangeValidator = extractRangeValidator(response.headers);
        }

        final remaining = overallDeadline.difference(now());
        if (remaining <= Duration.zero) {
          await HttpSourceSupport.cancelStream(response.stream);
          throw const DownloadException(DownloadErrorKind.timeout);
        }

        IOSink? sink;
        final useIncrementalHasher = !didResume && shouldVerifySha256;
        final digestSink = useIncrementalHasher ? _DigestSink() : null;
        final hasher = useIncrementalHasher
            ? sha256.startChunkedConversion(digestSink!)
            : null;
        var streamSubscribed = false;
        StreamSubscription<List<int>>? sub;
        Timer? deadlineTimer;
        Timer? idleTimer;
        void Function()? detachCancel;
        var shouldRetry = false;
        DownloadException? exhaustedError;

        try {
          sink = partFile.openWrite(mode: fileMode);
          final completer = Completer<void>();

          void cancelTimers() {
            deadlineTimer?.cancel();
            idleTimer?.cancel();
          }

          void finishError(Object error, [StackTrace? stack]) {
            if (completer.isCompleted) return;
            cancelTimers();
            if (sub != null) {
              unawaited(sub.cancel().catchError((Object _) {}));
            }
            completer.completeError(error, stack ?? StackTrace.current);
          }

          void finishOk() {
            if (completer.isCompleted) return;
            cancelTimers();
            completer.complete();
          }

          void resetIdleTimer() {
            idleTimer?.cancel();
            final timeLeft = overallDeadline.difference(now());
            if (idleTimeout <= Duration.zero || idleTimeout >= timeLeft) {
              return;
            }
            idleTimer = Timer(idleTimeout, () {
              finishError(const _IdleStallException());
            });
          }

          deadlineTimer = Timer(remaining, () {
            finishError(const DownloadException(DownloadErrorKind.timeout));
          });
          resetIdleTimer();

          if (cancelToken != null) {
            detachCancel = cancelToken.onCancel(() {
              finishError(const DownloadException(DownloadErrorKind.cancelled));
            });
          }

          unawaited(
            sink.done.catchError((Object error, StackTrace stack) {
              finishError(
                error is FileSystemException
                    ? DownloadException(
                        DownloadErrorKind.fileSystem,
                        error.message,
                      )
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
                  finishError(
                    const DownloadException(DownloadErrorKind.cancelled),
                  );
                  return;
                }
                if (now().isAfter(overallDeadline)) {
                  finishError(
                    const DownloadException(DownloadErrorKind.timeout),
                  );
                  return;
                }
                resetIdleTimer();
                received += chunk.length;
                if (received > maxBytes) {
                  finishError(
                    const DownloadException(DownloadErrorKind.tooLarge),
                  );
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
                    DownloadException(
                      DownloadErrorKind.network,
                      error.toString(),
                    ),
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
          await sink.flush();
          await sink.close();
          sink = null;
          if (cancelToken?.isCancelled == true) {
            throw const DownloadException(DownloadErrorKind.cancelled);
          }

          if ((expectedSize > 0 && received != expectedSize) ||
              (totalBytes > 0 && received < totalBytes)) {
            final expected = expectedSize > 0 ? expectedSize : totalBytes;
            final incomplete = DownloadException(
              DownloadErrorKind.network,
              'Incomplete download ($received / $expected)',
            );
            received = await _safeFileLength(partFile);
            if ((received > 0 || retryInitialConnection) &&
                attempt < effectiveMaxRetries) {
              shouldRetry = true;
              exhaustedError = incomplete;
            } else {
              throw incomplete;
            }
          } else {
            if (shouldVerifySha256) {
              onVerifying?.call();
              final String actualHex;
              if (useIncrementalHasher && hasher != null) {
                hasher.close();
                actualHex = digestSink!.value!.toString().toLowerCase();
              } else {
                final digest = await sha256.bind(partFile.openRead()).first;
                actualHex = digest.toString().toLowerCase();
              }
              if (actualHex != normalizedExpectedSha) {
                throw const DownloadException(
                  DownloadErrorKind.checksumMismatch,
                );
              }
              if (cancelToken?.isCancelled == true) {
                throw const DownloadException(DownloadErrorKind.cancelled);
              }
            }

            await FileService.replaceFileAtomically(partFile.path, targetPath);
            completed = true;
            return targetPath;
          }
        } on _IdleStallException {
          if ((received > 0 || retryInitialConnection) &&
              attempt < effectiveMaxRetries &&
              cancelToken?.isCancelled != true) {
            shouldRetry = true;
            exhaustedError = const DownloadException(DownloadErrorKind.timeout);
          } else {
            throw const DownloadException(DownloadErrorKind.timeout);
          }
        } on DownloadException catch (e) {
          if (e.kind == DownloadErrorKind.network &&
              (received > 0 || retryInitialConnection) &&
              attempt < effectiveMaxRetries &&
              cancelToken?.isCancelled != true) {
            shouldRetry = true;
            exhaustedError = e;
          } else {
            rethrow;
          }
        } on FileSystemException catch (e) {
          throw DownloadException(DownloadErrorKind.fileSystem, e.message);
        } on Object catch (e) {
          final wrapped = DownloadException(
            DownloadErrorKind.network,
            e.toString(),
          );
          if ((received > 0 || retryInitialConnection) &&
              attempt < effectiveMaxRetries &&
              cancelToken?.isCancelled != true) {
            shouldRetry = true;
            exhaustedError = wrapped;
          } else {
            throw wrapped;
          }
        } finally {
          deadlineTimer?.cancel();
          idleTimer?.cancel();
          detachCancel?.call();
          if (sub != null) {
            unawaited(sub.cancel().catchError((Object _) {}));
          } else if (!streamSubscribed) {
            unawaited(HttpSourceSupport.cancelStream(response.stream));
          }
          if (sink != null) {
            try {
              await sink.flush();
            } on Object {
              // Best-effort flush before closing partial file.
            }
            try {
              await sink.close();
            } on Object {
              // Best-effort close.
            }
          }
        }

        if (shouldRetry) {
          received = await _safeFileLength(partFile);
          await waitForRetryOrThrow(
            attempt,
            onExhausted: () =>
                exhaustedError ??
                const DownloadException(DownloadErrorKind.network),
          );
          continue;
        }
      }
    } finally {
      if (!completed) {
        await _tryDelete(partFile);
      }
    }
  }

  static DateTime _earlierDeadline(DateTime a, DateTime b) =>
      a.isBefore(b) ? a : b;

  static Duration _computeBackoff({
    required int attempt,
    required Duration baseDelay,
    required Duration maxDelay,
    required Duration remaining,
  }) {
    final shift = attempt < 0 ? 0 : (attempt > 10 ? 10 : attempt);
    final rawMs = baseDelay.inMilliseconds * (1 << shift);
    final cappedMs = rawMs > maxDelay.inMilliseconds
        ? maxDelay.inMilliseconds
        : rawMs;
    final clampedMs = cappedMs > remaining.inMilliseconds
        ? remaining.inMilliseconds
        : cappedMs;
    return Duration(milliseconds: clampedMs < 0 ? 0 : clampedMs);
  }

  static Future<bool> _sleepCancellable(
    Duration duration,
    Future<void> Function(Duration duration) sleep,
    CancelToken? cancelToken,
  ) async {
    if (cancelToken?.isCancelled == true) return false;
    if (duration <= Duration.zero) return true;
    if (cancelToken == null) {
      await sleep(duration);
      return true;
    }
    final winner = await Future.any<bool>([
      sleep(duration).then((_) => true),
      cancelToken.cancelled.then((_) => false),
    ]);
    return winner && !cancelToken.isCancelled;
  }

  static Future<int> _safeFileLength(File file) async {
    try {
      if (!await file.exists()) return 0;
      return await file.length();
    } on FileSystemException {
      return 0;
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
