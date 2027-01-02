import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show immutable, listEquals, mapEquals, protected;
import 'package:http/http.dart' as http;
import 'package:bragimint/constants.dart';
import 'package:bragimint/models/lyric_document.dart';
import 'package:bragimint/services/http_source_support.dart';
import 'package:bragimint/services/retry_policy.dart';

/// Metadata used to search for lyrics.
@immutable
class LyricSearchQuery {
  const LyricSearchQuery({
    required this.title,
    this.artists = const [],
    this.album = '',
    this.durationMs,
  });

  final String title;
  final List<String> artists;
  final String album;
  final int? durationMs;

  /// Includes at most two non-empty artists to keep searches focused.
  String get keyword {
    final trimmedTitle = title.trim();
    final parts = <String>[
      if (trimmedTitle.isNotEmpty) trimmedTitle,
      ...artists
          .map((artist) => artist.trim())
          .where((artist) => artist.isNotEmpty)
          .take(2),
    ];
    return parts.join(' ');
  }

  LyricSearchQuery copyWith({
    String? title,
    List<String>? artists,
    String? album,
    int? durationMs,
  }) {
    return LyricSearchQuery(
      title: title ?? this.title,
      artists: artists ?? this.artists,
      album: album ?? this.album,
      durationMs: durationMs ?? this.durationMs,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LyricSearchQuery &&
            other.title == title &&
            listEquals(other.artists, artists) &&
            other.album == album &&
            other.durationMs == durationMs;
  }

  @override
  int get hashCode =>
      Object.hash(title, Object.hashAll(artists), album, durationMs);

  @override
  String toString() =>
      'LyricSearchQuery(title: $title, artists: $artists, album: $album, '
      'durationMs: $durationMs)';
}

/// A provider-independent lyric search result.
@immutable
class LyricCandidate {
  const LyricCandidate({
    required this.sourceId,
    required this.id,
    required this.title,
    this.artists = const [],
    this.album = '',
    this.durationMs,
    this.hasVerbatimHint = false,
    this.extra = const {},
  });

  final LyricSourceId sourceId;
  final String id;
  final String title;
  final List<String> artists;
  final String album;
  final int? durationMs;
  final bool hasVerbatimHint;

  /// Source-specific, JSON-safe metadata (for example a provider song hash).
  final Map<String, String> extra;

  LyricCandidate copyWith({
    LyricSourceId? sourceId,
    String? id,
    String? title,
    List<String>? artists,
    String? album,
    int? durationMs,
    bool? hasVerbatimHint,
    Map<String, String>? extra,
  }) {
    return LyricCandidate(
      sourceId: sourceId ?? this.sourceId,
      id: id ?? this.id,
      title: title ?? this.title,
      artists: artists ?? this.artists,
      album: album ?? this.album,
      durationMs: durationMs ?? this.durationMs,
      hasVerbatimHint: hasVerbatimHint ?? this.hasVerbatimHint,
      extra: extra ?? this.extra,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LyricCandidate &&
            other.sourceId == sourceId &&
            other.id == id &&
            other.title == title &&
            listEquals(other.artists, artists) &&
            other.album == album &&
            other.durationMs == durationMs &&
            other.hasVerbatimHint == hasVerbatimHint &&
            mapEquals(other.extra, extra);
  }

  @override
  int get hashCode => Object.hash(
    sourceId,
    id,
    title,
    Object.hashAll(artists),
    album,
    durationMs,
    hasVerbatimHint,
    Object.hashAllUnordered(
      extra.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );

  @override
  String toString() =>
      'LyricCandidate(sourceId: $sourceId, id: $id, title: $title, '
      'artists: $artists, album: $album, durationMs: $durationMs, '
      'hasVerbatimHint: $hasVerbatimHint, extra: $extra)';
}

/// A candidate together with its match confidence and optional loaded lyrics.
@immutable
class LyricMatchResult {
  const LyricMatchResult({
    required this.candidate,
    required this.score,
    this.document,
  });

  final LyricCandidate candidate;
  final double score;
  final LyricDocument? document;

  LyricMatchResult copyWith({
    LyricCandidate? candidate,
    double? score,
    LyricDocument? document,
  }) {
    return LyricMatchResult(
      candidate: candidate ?? this.candidate,
      score: score ?? this.score,
      document: document ?? this.document,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LyricMatchResult &&
            other.candidate == candidate &&
            other.score == score &&
            other.document == document;
  }

  @override
  int get hashCode => Object.hash(candidate, score, document);

  @override
  String toString() =>
      'LyricMatchResult(candidate: $candidate, score: $score, document: $document)';
}

enum LyricSourceHealthState {
  unknown,
  ok,
  empty,
  httpError,
  apiError,
  timeout,
  networkError,
  parseError,
}

@immutable
class LyricSourceIssue {
  const LyricSourceIssue({
    required this.state,
    this.statusCode,
    this.apiCode,
    this.message,
    this.retryAfterHeader,
    this.uri,
    this.retryable = true,
  });

  final LyricSourceHealthState state;
  final int? statusCode;
  final String? apiCode;
  final String? message;
  final String? retryAfterHeader;
  final Uri? uri;
  final bool retryable;
}

@immutable
class LyricSourceDiagnostic {
  const LyricSourceDiagnostic({
    required this.sourceId,
    required this.state,
    required this.statusCode,
    this.apiCode,
    required this.latencyMs,
    required this.candidateCount,
    required this.errorMessage,
    required this.checkedAt,
  });

  final LyricSourceId sourceId;
  final LyricSourceHealthState state;
  final int? statusCode;
  final String? apiCode;
  final int latencyMs;
  final int candidateCount;
  final String? errorMessage;
  final DateTime checkedAt;
}

/// Outcome of searching one registered online lyric source.
@immutable
class LyricSourceSearchOutcome {
  const LyricSourceSearchOutcome({
    required this.sourceId,
    required this.candidates,
    required this.diagnostic,
  });

  final LyricSourceId sourceId;
  final List<LyricCandidate> candidates;
  final LyricSourceDiagnostic diagnostic;

  /// Whether the source failed to return a usable response rather than
  /// succeeding with zero candidates.
  bool get failed => switch (diagnostic.state) {
    LyricSourceHealthState.ok || LyricSourceHealthState.empty => false,
    _ => true,
  };
}

/// Online lyric provider interface.
abstract class LyricsSource {
  LyricSourceId get id;

  /// Searches for matching lyric candidates and returns a per-call diagnostic
  /// [issue] without sharing mutable error state across concurrent searches.
  Future<({List<LyricCandidate> candidates, LyricSourceIssue? issue})>
  searchWithDiagnostics(
    LyricSearchQuery query, {
    int limit = AppConstants.lyricSearchLimit,
  });

  Future<List<LyricCandidate>> search(
    LyricSearchQuery query, {
    int limit = AppConstants.lyricSearchLimit,
  }) async {
    final result = await searchWithDiagnostics(query, limit: limit);
    if (result.candidates.isEmpty) {
      LyricSourceHelpers.throwSearchIssue(
        result.issue,
        includeNetworkError: true,
        includeUnknown: true,
      );
    }
    return result.candidates;
  }

  Future<LyricDocument?> fetchLyrics(LyricCandidate candidate);

  void close() {}
}

/// Base class for HTTP-backed [LyricsSource] implementations.
abstract class HttpLyricsSource extends LyricsSource {
  HttpLyricsSource({
    http.Client? client,
    Duration timeout = AppConstants.lyricRequestTimeout,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _timeout = timeout;

  final http.Client _client;
  final bool _ownsClient;
  final Duration _timeout;

  @protected
  http.Client get client => _client;

  @protected
  Duration get timeout => _timeout;

  @override
  void close() {
    if (_ownsClient) _client.close();
  }
}

/// Shared parsing and URL utilities for online lyric providers.
class LyricSourceHelpers {
  LyricSourceHelpers._();

  static final RegExp _mmSsDuration = RegExp(
    r'^(\d+):(\d{1,2})(?:\.(\d{1,3}))?$',
  );
  static final RegExp _whitespace = RegExp(r'\s+');

  static LyricSourceIssue parseError(String message) => LyricSourceIssue(
    state: LyricSourceHealthState.parseError,
    message: message,
    retryable: false,
  );

  static bool isApiErrorCode(Object? code) =>
      code is num || (code is String && code.trim().isNotEmpty);

  static LyricSourceIssue apiError(
    String message, {
    Object? code,
    String? retryAfterHeader,
    Uri? uri,
    bool retryable = false,
  }) {
    final normalized = code == null
        ? null
        : '$code'.trim().replaceAll(_whitespace, ' ');
    return LyricSourceIssue(
      state: LyricSourceHealthState.apiError,
      apiCode: (normalized == null || normalized.isEmpty) ? null : normalized,
      message: message,
      retryAfterHeader: retryAfterHeader,
      uri: uri,
      retryable: retryable,
    );
  }

  static bool isZeroCount(Object? value) {
    if (value is num) return value == 0;
    if (value is String) return num.tryParse(value.trim()) == 0;
    return false;
  }

  static void throwSearchIssue(
    LyricSourceIssue? issue, {
    bool includeParseError = false,
    bool includeApiError = true,
    bool includeNetworkError = false,
    bool includeUnknown = false,
  }) {
    if (issue == null) return;
    switch (issue.state) {
      case LyricSourceHealthState.ok:
      case LyricSourceHealthState.empty:
        return;
      case LyricSourceHealthState.httpError:
        if (issue.statusCode != null) {
          throw SourceHttpException(
            issue.statusCode!,
            issue.message ?? 'HTTP ${issue.statusCode}',
            issue.uri,
            issue.retryAfterHeader,
          );
        }
        if (includeUnknown) {
          throw StateError(issue.message ?? 'Search failed');
        }
        return;
      case LyricSourceHealthState.apiError:
        if (includeApiError) {
          throw SourceApiException(
            issue.message ??
                (issue.apiCode != null
                    ? 'API error ${issue.apiCode}'
                    : 'API error'),
            code: issue.apiCode,
            uri: issue.uri,
            retryAfterHeader: issue.retryAfterHeader,
            retryable: issue.retryable,
          );
        }
        return;
      case LyricSourceHealthState.timeout:
        throw TimeoutException(issue.message ?? 'Search timed out');
      case LyricSourceHealthState.parseError:
        if (includeParseError) {
          throw FormatException(issue.message ?? 'Invalid response');
        }
        return;
      case LyricSourceHealthState.networkError:
        if (issue.retryable) {
          if (includeNetworkError) {
            throw http.ClientException(
              issue.message ?? 'Search failed',
              issue.uri,
            );
          }
          return;
        }
        if (includeUnknown) {
          throw StateError(issue.message ?? 'Search failed');
        }
        return;
      case LyricSourceHealthState.unknown:
        if (includeUnknown) {
          throw StateError(issue.message ?? 'Search failed');
        }
        return;
    }
  }

  static LyricSourceIssue issueFromError(Object error) {
    if (error is SourceHttpException) {
      return LyricSourceIssue(
        state: LyricSourceHealthState.httpError,
        statusCode: error.statusCode,
        message: error.message,
        retryAfterHeader: error.retryAfterHeader,
        uri: error.uri,
        retryable: AppConstants.httpRetryStatusCodes.contains(error.statusCode),
      );
    }
    if (error is SourceApiException) {
      return apiError(
        error.message,
        code: error.code,
        retryAfterHeader: error.retryAfterHeader,
        uri: error.uri,
        retryable: error.retryable,
      );
    }
    if (error is TimeoutException) {
      return LyricSourceIssue(
        state: LyricSourceHealthState.timeout,
        message: error.toString(),
        retryable: false,
      );
    }
    if (error is IOException) {
      return LyricSourceIssue(
        state: LyricSourceHealthState.networkError,
        message: error.toString(),
      );
    }
    if (error is http.ClientException) {
      return LyricSourceIssue(
        state: LyricSourceHealthState.networkError,
        message: error.toString(),
        uri: error.uri,
        retryable: error is! http.RequestAbortedException,
      );
    }
    if (error is FormatException) {
      return parseError(error.toString());
    }
    return LyricSourceIssue(
      state: LyricSourceHealthState.unknown,
      message: error.toString(),
      retryable: false,
    );
  }

  static bool isRetryableIssue(
    LyricSourceIssue? issue, {
    RetryPolicy retryPolicy = const RetryPolicy(),
  }) {
    if (issue == null || !issue.retryable) return false;
    return switch (issue.state) {
      LyricSourceHealthState.httpError =>
        issue.statusCode != null &&
            retryPolicy.isRetryableStatusCode(issue.statusCode!),
      LyricSourceHealthState.apiError => retryPolicy.isRetryableApiCode(
        issue.apiCode,
      ),
      LyricSourceHealthState.networkError => true,
      _ => false,
    };
  }

  static ({List<LyricCandidate> candidates, LyricSourceIssue? issue})
  selectFallbackSearchResult({
    required ({List<LyricCandidate> candidates, LyricSourceIssue? issue})
    fallback,
    required LyricSourceIssue? primaryIssue,
  }) {
    if (fallback.candidates.isNotEmpty) {
      return fallback;
    }
    if (fallback.issue != null) {
      if (isRetryableIssue(primaryIssue) && !isRetryableIssue(fallback.issue)) {
        return (candidates: const <LyricCandidate>[], issue: primaryIssue);
      }
      return fallback;
    }
    return (candidates: const <LyricCandidate>[], issue: primaryIssue);
  }

  static LyricSourceIssue _httpErrorIssue(
    http.Response response, {
    required String sourceLabel,
    Uri? requestUri,
  }) => LyricSourceIssue(
    state: LyricSourceHealthState.httpError,
    statusCode: response.statusCode,
    message: '$sourceLabel search HTTP ${response.statusCode}',
    retryAfterHeader: response.headers['retry-after'],
    uri: response.request?.url ?? requestUri,
    retryable: AppConstants.httpRetryStatusCodes.contains(response.statusCode),
  );

  static ({Map<String, dynamic>? json, LyricSourceIssue? issue})
  decodeSearchJsonResponse(
    http.Response response, {
    required String sourceLabel,
    Uri? requestUri,
  }) {
    if (response.statusCode != 200) {
      return (
        json: null,
        issue: _httpErrorIssue(
          response,
          sourceLabel: sourceLabel,
          requestUri: requestUri,
        ),
      );
    }
    final Map<String, dynamic>? decoded;
    try {
      decoded = HttpSourceSupport.decodeJsonObject(response.bodyBytes);
    } on FormatException {
      return (
        json: null,
        issue: parseError('$sourceLabel search returned invalid JSON'),
      );
    }
    if (decoded == null) {
      return (
        json: null,
        issue: parseError('$sourceLabel search returned non-object JSON'),
      );
    }
    return (json: decoded, issue: null);
  }

  static ({List<dynamic>? json, LyricSourceIssue? issue})
  decodeSearchJsonListResponse(
    http.Response response, {
    required String sourceLabel,
    Uri? requestUri,
  }) {
    if (response.statusCode != 200) {
      return (
        json: null,
        issue: _httpErrorIssue(
          response,
          sourceLabel: sourceLabel,
          requestUri: requestUri,
        ),
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
    } on FormatException {
      return (
        json: null,
        issue: parseError('$sourceLabel search returned invalid JSON'),
      );
    }
    if (decoded is! List) {
      return (
        json: null,
        issue: parseError('$sourceLabel search returned non-list JSON'),
      );
    }
    return (json: decoded, issue: null);
  }

  static Uri? trustedHttpUri(
    String raw, {
    required Iterable<String> allowedHostSuffixes,
  }) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      return null;
    }
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return null;
    for (final suffix in allowedHostSuffixes) {
      final normalized = suffix.trim().toLowerCase();
      if (normalized.isEmpty) continue;
      if (host == normalized || host.endsWith('.$normalized')) return uri;
    }
    return null;
  }

  /// Fetches UTF-8 text from [initialUri] using manual bounded redirects,
  /// re-validating every redirect target against [allowedHostSuffixes].
  static Future<String?> fetchTrustedText(
    http.Client client,
    Uri initialUri, {
    required Iterable<String> allowedHostSuffixes,
    required Map<String, String> headers,
    required Duration timeout,
    required String sourceLabel,
    int maxRedirects = AppConstants.metadataCoverMaxRedirects,
    int maxBytes = AppConstants.lyricTextMaxBytes,
  }) async {
    final result = await HttpSourceSupport.fetchBoundedHttps(
      client,
      initialUri,
      maxBytes: maxBytes,
      timeout: timeout,
      headers: headers,
      maxRedirects: maxRedirects,
      validateUri: (uri, _, _) =>
          trustedHttpUri(
            uri.toString(),
            allowedHostSuffixes: allowedHostSuffixes,
          ) !=
          null,
    );
    return switch (result) {
      BoundedFetchSuccess(:final bytes) => utf8.decode(
        bytes,
        allowMalformed: true,
      ),
      BoundedFetchHttpError(
        :final statusCode,
        :final uri,
        :final retryAfterHeader,
      ) =>
        statusCode == 404 || statusCode == 410
            ? null
            : throw SourceHttpException(
                statusCode,
                '$sourceLabel lyric fetch failed with status $statusCode',
                uri,
                retryAfterHeader,
              ),
      BoundedFetchRejected(:final reason) =>
        reason == BoundedFetchFailure.timeout
            ? throw TimeoutException(
                '$sourceLabel lyric fetch timed out',
                timeout,
              )
            : null,
    };
  }

  static String resolveHttpsUrl(String raw, {Uri? baseUri}) {
    final value = raw.trim();
    if (value.isEmpty) return '';
    final normalized = value.startsWith('//') && baseUri == null
        ? 'https:$value'
        : value;
    final parsed = Uri.tryParse(normalized);
    if (parsed == null) return '';
    final Uri resolved;
    try {
      resolved = baseUri != null && !parsed.hasScheme
          ? baseUri.resolve(normalized)
          : parsed;
    } on FormatException {
      return '';
    }
    if (!const {'http', 'https'}.contains(resolved.scheme.toLowerCase()) ||
        resolved.host.isEmpty ||
        resolved.userInfo.isNotEmpty ||
        (resolved.hasPort && (resolved.port < 1 || resolved.port > 65535))) {
      return '';
    }
    return (resolved.scheme.toLowerCase() == 'http'
            ? resolved.replace(scheme: 'https')
            : resolved)
        .toString();
  }

  static LyricDocument enrichDocumentMetadata(
    LyricDocument document,
    LyricCandidate candidate, {
    String? source,
  }) => document.copyWith(
    metadata: document.metadata.copyWith(
      title: document.metadata.title ?? candidate.title,
      artist:
          document.metadata.artist ??
          (candidate.artists.isEmpty ? null : candidate.artists.join(' / ')),
      album:
          document.metadata.album ??
          (candidate.album.isEmpty ? null : candidate.album),
      source: source,
    ),
  );

  static String nonEmptyString(Object? value) =>
      value is String ? value.trim() : '';

  static String firstNonEmptyString(Object? a, Object? b) {
    final first = nonEmptyString(a);
    return first.isNotEmpty ? first : nonEmptyString(b);
  }

  static List<String> extractArtistNames(
    Object? raw, {
    Iterable<String> keys = const ['name'],
  }) {
    final names = <String>[];
    final seen = <String>{};
    void addMap(Map<dynamic, dynamic> value) {
      for (final key in keys) {
        final name = nonEmptyString(value[key]);
        if (name.isNotEmpty && seen.add(name)) {
          names.add(name);
          break;
        }
      }
    }

    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map) addMap(entry);
      }
    } else if (raw is Map) {
      addMap(raw);
    }
    return List<String>.unmodifiable(names);
  }

  static int? parseDurationMs(Object? value) {
    final num? seconds;
    if (value is num) {
      seconds = value;
    } else if (value is String) {
      final text = value.trim();
      seconds = num.tryParse(text);
      if (seconds == null) {
        final match = _mmSsDuration.firstMatch(text);
        if (match == null) return null;
        final minutes = int.tryParse(match.group(1)!);
        final secs = int.tryParse(match.group(2)!);
        final millis = int.tryParse((match.group(3) ?? '').padRight(3, '0'));
        if (minutes == null || secs == null || millis == null || secs >= 60) {
          return null;
        }
        // Guard against 64-bit overflow when converting minutes to milliseconds.
        if (minutes > 100000000) return null;
        return minutes * 60000 + secs * 1000 + millis;
      }
    } else {
      return null;
    }
    if (!seconds.isFinite || seconds <= 0) return null;
    final ms = seconds * 1000;
    if (!ms.isFinite || ms > 9007199254740991) return null;
    return ms.round();
  }
}
