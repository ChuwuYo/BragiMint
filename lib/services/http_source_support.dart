import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:bragimint/constants.dart';

class _SendCancelledException implements Exception {
  const _SendCancelledException();
}

/// Shared HTTP error thrown by online lyrics and metadata sources.
class SourceHttpException extends http.ClientException {
  SourceHttpException(
    this.statusCode,
    super.message, [
    super.uri,
    this.retryAfterHeader,
  ]);

  final int statusCode;
  final String? retryAfterHeader;
}

/// Shared API-level business error thrown when an HTTP 200 payload explicitly
/// reports an upstream error code.
class SourceApiException implements Exception {
  const SourceApiException(
    this.message, {
    this.code,
    this.uri,
    this.retryAfterHeader,
    this.retryable = false,
  });

  final String message;
  final String? code;
  final Uri? uri;
  final String? retryAfterHeader;
  final bool retryable;

  @override
  String toString() => code == null
      ? 'SourceApiException: $message'
      : 'SourceApiException($code): $message';
}

/// Failure reasons returned by [HttpSourceSupport.fetchBoundedHttps].
enum BoundedFetchFailure {
  unsafeUri,
  redirectFailed,
  tooManyRedirects,
  tooLarge,
  timeout,
  streamError,
  cancelled,
}

/// Outcome of a bounded manual-redirect HTTPS GET request.
sealed class BoundedFetchResult {
  const BoundedFetchResult();
}

final class BoundedFetchSuccess extends BoundedFetchResult {
  const BoundedFetchSuccess(this.bytes, {this.retryAfterHeader});

  final Uint8List bytes;
  final String? retryAfterHeader;
}

final class BoundedFetchHttpError extends BoundedFetchResult {
  const BoundedFetchHttpError({
    required this.statusCode,
    required this.uri,
    this.retryAfterHeader,
    this.rateLimitRemainingHeader,
  });

  final int statusCode;
  final Uri uri;
  final String? retryAfterHeader;
  final String? rateLimitRemainingHeader;
}

final class BoundedFetchRejected extends BoundedFetchResult {
  const BoundedFetchRejected(this.reason);

  final BoundedFetchFailure reason;
}

/// Outcome of opening a bounded manual-redirect HTTPS response stream.
sealed class BoundedStreamResult {
  const BoundedStreamResult();
}

final class BoundedStreamSuccess extends BoundedStreamResult {
  const BoundedStreamSuccess(
    this.response, {
    required this.deadline,
    this.retryAfterHeader,
  });

  final http.StreamedResponse response;
  final DateTime deadline;
  final String? retryAfterHeader;
}

final class BoundedStreamHttpError extends BoundedStreamResult {
  const BoundedStreamHttpError({
    required this.statusCode,
    required this.uri,
    this.retryAfterHeader,
    this.rateLimitRemainingHeader,
  });

  final int statusCode;
  final Uri uri;
  final String? retryAfterHeader;
  final String? rateLimitRemainingHeader;
}

final class BoundedStreamRejected extends BoundedStreamResult {
  const BoundedStreamRejected(this.reason);

  final BoundedFetchFailure reason;
}

/// Shared HTTP status, JSON decoding, and bounded-redirect fetch helpers.
abstract final class HttpSourceSupport {
  static const Set<int> defaultRedirectStatusCodes = {301, 302, 303, 307, 308};

  /// Returns whether a non-200 status should surface as [SourceHttpException]
  /// in sources with fallback attempts (intentionally wider than
  /// [AppConstants.httpRetryStatusCodes], which governs actual retries).
  static bool isRetryableHttpStatus(int statusCode) =>
      statusCode == 408 || statusCode == 429 || statusCode >= 500;

  static void ensureOk(http.Response response, String message, Uri uri) {
    if (response.statusCode != 200) {
      throw SourceHttpException(
        response.statusCode,
        message,
        uri,
        response.headers['retry-after'],
      );
    }
  }

  /// Decodes UTF-8 JSON bytes into an object map, allowing [FormatException]
  /// to propagate to callers that distinguish parse failures.
  static Map<String, dynamic>? decodeJsonObject(List<int> bodyBytes) {
    final decoded = jsonDecode(utf8.decode(bodyBytes, allowMalformed: true));
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  /// Best-effort variant of [decodeJsonObject] returning `null` on invalid JSON.
  static Map<String, dynamic>? tryDecodeJsonObject(List<int> bodyBytes) {
    try {
      return decodeJsonObject(bodyBytes);
    } on FormatException {
      return null;
    }
  }

  /// Opens an HTTPS GET stream with manual bounded redirects, per-hop
  /// [validateUri] checks, a single shared deadline, and late-response cleanup.
  static Future<BoundedStreamResult> openBoundedHttpsStream(
    http.Client client,
    Uri initialUri, {
    required Duration timeout,
    DateTime? deadline,
    DateTime Function()? clock,
    Map<String, String> headers = const {},
    int maxRedirects = AppConstants.httpMaxRedirects,
    Set<int> redirectStatusCodes = defaultRedirectStatusCodes,
    Set<int> acceptedStatusCodes = const {200},
    bool returnRedirectWithoutLocationAsHttpError = false,
    bool swallowSendErrors = false,
    bool Function()? isCancelled,
    Future<void>? cancelFuture,
    FutureOr<bool> Function(
      Uri uri,
      DateTime deadline,
      DateTime Function() clock,
    )?
    validateUri,
  }) async {
    final now = clock ?? DateTime.now;
    final effectiveDeadline = deadline ?? now().add(timeout);
    var currentUri = initialUri;

    for (var redirects = 0; redirects <= maxRedirects; redirects++) {
      if (isCancelled?.call() == true) {
        return const BoundedStreamRejected(BoundedFetchFailure.cancelled);
      }
      final preCheckRemaining = effectiveDeadline.difference(now());
      if (preCheckRemaining <= Duration.zero) {
        return const BoundedStreamRejected(BoundedFetchFailure.timeout);
      }
      if (currentUri.scheme.toLowerCase() != 'https') {
        return const BoundedStreamRejected(BoundedFetchFailure.unsafeUri);
      }
      if (validateUri != null &&
          !await validateUri(currentUri, effectiveDeadline, now)) {
        return const BoundedStreamRejected(BoundedFetchFailure.unsafeUri);
      }
      if (isCancelled?.call() == true) {
        return const BoundedStreamRejected(BoundedFetchFailure.cancelled);
      }
      final sendRemaining = effectiveDeadline.difference(now());
      if (sendRemaining <= Duration.zero) {
        return const BoundedStreamRejected(BoundedFetchFailure.timeout);
      }
      final abortCompleter = Completer<void>();
      final request =
          http.AbortableRequest(
              'GET',
              currentUri,
              abortTrigger: abortCompleter.future,
            )
            ..followRedirects = false
            ..headers.addAll(headers);
      final sendFuture = client.send(request);
      final http.StreamedResponse response;
      try {
        response = await _awaitSendWithCancel(
          sendFuture,
          timeout: sendRemaining,
          cancelFuture: cancelFuture,
          isCancelled: isCancelled,
        );
      } on _SendCancelledException {
        if (!abortCompleter.isCompleted) {
          abortCompleter.complete();
        }
        unawaited(
          sendFuture.then(
            (lateResponse) => cancelStream(lateResponse.stream),
            onError: (Object _, StackTrace _) {},
          ),
        );
        return const BoundedStreamRejected(BoundedFetchFailure.cancelled);
      } on TimeoutException {
        if (!abortCompleter.isCompleted) {
          abortCompleter.complete();
        }
        unawaited(
          sendFuture.then(
            (lateResponse) => cancelStream(lateResponse.stream),
            onError: (Object _, StackTrace _) {},
          ),
        );
        return const BoundedStreamRejected(BoundedFetchFailure.timeout);
      } on Object {
        if (swallowSendErrors) {
          return const BoundedStreamRejected(BoundedFetchFailure.streamError);
        }
        rethrow;
      }
      if (redirectStatusCodes.contains(response.statusCode)) {
        final location = response.headers['location']?.trim();
        final retryAfter = response.headers['retry-after'];
        final rateLimitRemaining = response.headers['x-ratelimit-remaining'];
        await cancelStream(response.stream);
        if (location == null || location.isEmpty) {
          if (returnRedirectWithoutLocationAsHttpError) {
            return BoundedStreamHttpError(
              statusCode: response.statusCode,
              uri: currentUri,
              retryAfterHeader: retryAfter,
              rateLimitRemainingHeader: rateLimitRemaining,
            );
          }
          return const BoundedStreamRejected(
            BoundedFetchFailure.redirectFailed,
          );
        }
        if (redirects == maxRedirects) {
          return const BoundedStreamRejected(
            BoundedFetchFailure.tooManyRedirects,
          );
        }
        final Uri nextUri;
        try {
          nextUri = currentUri.resolve(location);
        } on FormatException {
          return const BoundedStreamRejected(
            BoundedFetchFailure.redirectFailed,
          );
        }
        currentUri = nextUri;
        continue;
      }
      final retryAfter = response.headers['retry-after'];
      final rateLimitRemaining = response.headers['x-ratelimit-remaining'];
      if (!acceptedStatusCodes.contains(response.statusCode)) {
        await cancelStream(response.stream);
        return BoundedStreamHttpError(
          statusCode: response.statusCode,
          uri: currentUri,
          retryAfterHeader: retryAfter,
          rateLimitRemainingHeader: rateLimitRemaining,
        );
      }
      return BoundedStreamSuccess(
        response,
        deadline: effectiveDeadline,
        retryAfterHeader: retryAfter,
      );
    }
    return const BoundedStreamRejected(BoundedFetchFailure.tooManyRedirects);
  }

  /// Executes an HTTPS GET with manual bounded redirects, per-hop [validateUri]
  /// checks (for allowlists/SSRF/DNS validation), byte caps, and a single deadline.
  static Future<BoundedFetchResult> fetchBoundedHttps(
    http.Client client,
    Uri initialUri, {
    required int maxBytes,
    required Duration timeout,
    DateTime? deadline,
    DateTime Function()? clock,
    Map<String, String> headers = const {},
    int maxRedirects = AppConstants.httpMaxRedirects,
    Set<int> redirectStatusCodes = defaultRedirectStatusCodes,
    bool returnRedirectWithoutLocationAsHttpError = false,
    bool swallowStreamErrors = false,
    bool swallowSendErrors = false,
    bool Function()? isCancelled,
    Future<void>? cancelFuture,
    FutureOr<bool> Function(
      Uri uri,
      DateTime deadline,
      DateTime Function() clock,
    )?
    validateUri,
  }) async {
    final now = clock ?? DateTime.now;
    final opened = await openBoundedHttpsStream(
      client,
      initialUri,
      timeout: timeout,
      deadline: deadline,
      clock: clock,
      headers: headers,
      maxRedirects: maxRedirects,
      redirectStatusCodes: redirectStatusCodes,
      returnRedirectWithoutLocationAsHttpError:
          returnRedirectWithoutLocationAsHttpError,
      swallowSendErrors: swallowSendErrors,
      isCancelled: isCancelled,
      cancelFuture: cancelFuture,
      validateUri: validateUri,
    );
    switch (opened) {
      case BoundedStreamHttpError(
        :final statusCode,
        :final uri,
        :final retryAfterHeader,
        :final rateLimitRemainingHeader,
      ):
        return BoundedFetchHttpError(
          statusCode: statusCode,
          uri: uri,
          retryAfterHeader: retryAfterHeader,
          rateLimitRemainingHeader: rateLimitRemainingHeader,
        );
      case BoundedStreamRejected(:final reason):
        return BoundedFetchRejected(reason);
      case BoundedStreamSuccess(
        :final response,
        :final deadline,
        :final retryAfterHeader,
      ):
        if (isCancelled?.call() == true) {
          await cancelStream(response.stream);
          return const BoundedFetchRejected(BoundedFetchFailure.cancelled);
        }
        if (response.contentLength != null &&
            response.contentLength! > maxBytes) {
          await cancelStream(response.stream);
          return const BoundedFetchRejected(BoundedFetchFailure.tooLarge);
        }
        final bodyRemaining = deadline.difference(now());
        if (bodyRemaining <= Duration.zero) {
          await cancelStream(response.stream);
          return const BoundedFetchRejected(BoundedFetchFailure.timeout);
        }
        try {
          final bytes = await _collectBytes(
            response.stream,
            maxBytes: maxBytes,
            timeout: bodyRemaining,
            deadline: deadline,
            clock: clock,
            isCancelled: isCancelled,
            cancelFuture: cancelFuture,
          );
          if (bytes == null) {
            return const BoundedFetchRejected(BoundedFetchFailure.tooLarge);
          }
          return BoundedFetchSuccess(bytes, retryAfterHeader: retryAfterHeader);
        } on _SendCancelledException {
          return const BoundedFetchRejected(BoundedFetchFailure.cancelled);
        } on TimeoutException {
          return const BoundedFetchRejected(BoundedFetchFailure.timeout);
        } on Object {
          if (swallowStreamErrors) {
            return const BoundedFetchRejected(BoundedFetchFailure.streamError);
          }
          rethrow;
        }
    }
  }

  /// Best-effort cancellation of an aborted or rejected HTTP response stream.
  static Future<void> cancelStream(http.ByteStream stream) async {
    try {
      await stream
          .listen(
            null,
            onError: (Object _, StackTrace _) {},
            cancelOnError: true,
          )
          .cancel();
    } on Object {
      // The stream may already be closed after a timeout or cancellation.
    }
  }

  static Future<http.StreamedResponse> _awaitSendWithCancel(
    Future<http.StreamedResponse> sendFuture, {
    required Duration timeout,
    Future<void>? cancelFuture,
    bool Function()? isCancelled,
  }) {
    if (cancelFuture == null) {
      if (isCancelled?.call() == true) {
        return Future.error(const _SendCancelledException());
      }
      return sendFuture.timeout(timeout);
    }
    final completer = Completer<http.StreamedResponse>();
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('HTTP send timed out', timeout),
        );
      }
    });
    if (isCancelled?.call() == true) {
      timer.cancel();
      return Future.error(const _SendCancelledException());
    }
    cancelFuture.then(
      (_) {
        if (!completer.isCompleted) {
          timer.cancel();
          completer.completeError(const _SendCancelledException());
        }
      },
      onError: (Object _, StackTrace _) {
        if (!completer.isCompleted) {
          timer.cancel();
          completer.completeError(const _SendCancelledException());
        }
      },
    );
    sendFuture.then(
      (response) {
        if (!completer.isCompleted) {
          timer.cancel();
          completer.complete(response);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!completer.isCompleted) {
          timer.cancel();
          completer.completeError(error, stack);
        }
      },
    );
    return completer.future;
  }

  static void _cancelSubscription(StreamSubscription<List<int>>? sub) {
    if (sub == null) return;
    unawaited(sub.cancel().catchError((Object _) {}));
  }

  static Future<Uint8List?> _collectBytes(
    http.ByteStream stream, {
    required int maxBytes,
    required Duration timeout,
    required DateTime deadline,
    DateTime Function()? clock,
    bool Function()? isCancelled,
    Future<void>? cancelFuture,
  }) async {
    if (isCancelled?.call() == true) {
      await cancelStream(stream);
      throw const _SendCancelledException();
    }
    final completer = Completer<Uint8List?>();
    final builder = BytesBuilder(copy: false);
    var total = 0;
    StreamSubscription<List<int>>? sub;
    Timer? timer;

    void finishValue(Uint8List? value) {
      if (completer.isCompleted) return;
      timer?.cancel();
      completer.complete(value);
    }

    void finishError(Object error, StackTrace stack) {
      if (completer.isCompleted) return;
      timer?.cancel();
      completer.completeError(error, stack);
    }

    timer = Timer(timeout, () {
      _cancelSubscription(sub);
      finishError(
        TimeoutException('HTTP response read timed out', timeout),
        StackTrace.current,
      );
    });

    if (cancelFuture != null) {
      cancelFuture.then(
        (_) {
          if (!completer.isCompleted) {
            _cancelSubscription(sub);
            finishError(const _SendCancelledException(), StackTrace.current);
          }
        },
        onError: (Object _, StackTrace _) {
          if (!completer.isCompleted) {
            _cancelSubscription(sub);
            finishError(const _SendCancelledException(), StackTrace.current);
          }
        },
      );
    }

    try {
      sub = stream.listen(
        (chunk) {
          if (isCancelled?.call() == true) {
            _cancelSubscription(sub);
            finishError(const _SendCancelledException(), StackTrace.current);
            return;
          }
          total += chunk.length;
          if (total > maxBytes) {
            _cancelSubscription(sub);
            finishValue(null);
            return;
          }
          if (clock != null && clock().isAfter(deadline)) {
            _cancelSubscription(sub);
            finishError(
              TimeoutException('HTTP response read timed out', timeout),
              StackTrace.current,
            );
            return;
          }
          builder.add(chunk);
        },
        onError: finishError,
        onDone: () => finishValue(builder.takeBytes()),
        cancelOnError: true,
      );
    } on Object {
      timer.cancel();
      rethrow;
    }
    if (completer.isCompleted) {
      _cancelSubscription(sub);
    }

    return completer.future;
  }
}
