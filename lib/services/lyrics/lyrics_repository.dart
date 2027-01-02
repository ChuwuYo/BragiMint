import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:bragimint/constants.dart';
import 'package:bragimint/models/lyric_document.dart';
import 'package:bragimint/services/http_source_support.dart';
import 'package:bragimint/services/lyrics/lyric_source_registry.dart';
import 'package:bragimint/services/lyrics/lyrics_matcher.dart';
import 'package:bragimint/services/lyrics/lyrics_source.dart';
import 'package:bragimint/services/retry_policy.dart';

/// 多源歌词聚合仓储：并发搜索、容错隔离、相似度排序与择优拉取。
class LyricsRepository {
  LyricsRepository({
    List<LyricsSource>? sources,
    http.Client? client,
    Duration timeout = AppConstants.lyricRequestTimeout,
    RetryPolicy retryPolicy = const RetryPolicy(),
  }) : _timeout = timeout,
       _retryPolicy = retryPolicy,
       _ownedClient = sources == null && client == null ? http.Client() : null {
    final sharedClient = client ?? _ownedClient;
    final resolvedSources =
        sources ??
        LyricSourceRegistry.createAll(client: sharedClient, timeout: timeout);
    _sourcesById = {for (final source in resolvedSources) source.id: source};
  }

  final Duration _timeout;
  final RetryPolicy _retryPolicy;
  final http.Client? _ownedClient;
  bool _closed = false;
  late final Map<LyricSourceId, LyricsSource> _sourcesById;
  final Map<LyricSourceId, LyricSourceDiagnostic> _lastDiagnostics = {};

  List<LyricSourceId> get registeredSourceIds =>
      List<LyricSourceId>.unmodifiable(_sourcesById.keys);

  Map<LyricSourceId, LyricSourceDiagnostic> get lastDiagnostics =>
      Map.unmodifiable(_lastDiagnostics);

  /// Resolves enabled source ids to registered sources in priority order.
  List<LyricSourceId> resolveActiveSourceIds(
    Iterable<LyricSourceId>? enabledSources,
  ) {
    final priority = enabledSources ?? AppConstants.defaultLyricSourceOrder;
    return [
      for (final id in priority)
        if (_sourcesById.containsKey(id)) id,
    ];
  }

  /// Searches one registered source, isolating failures and recording its
  /// diagnostic in [lastDiagnostics]. Returns `null` when [sourceId] is not
  /// registered.
  Future<LyricSourceSearchOutcome?> searchSource(
    LyricSourceId sourceId,
    LyricSearchQuery query, {
    int limitPerSource = AppConstants.lyricSearchLimit,
  }) async {
    final source = _sourcesById[sourceId];
    if (source == null) return null;
    final result = await _searchWithDiagnostics(
      source,
      query,
      limit: limitPerSource,
    );
    return LyricSourceSearchOutcome(
      sourceId: source.id,
      candidates: result.candidates,
      diagnostic: result.diagnostic,
    );
  }

  /// Searches each registered source in [sourceIds] concurrently and invokes
  /// [onOutcome] as soon as that source settles. Unregistered ids are ignored,
  /// and an empty query keyword performs no requests.
  Future<void> searchSources(
    LyricSearchQuery query,
    Iterable<LyricSourceId> sourceIds, {
    required void Function(LyricSourceSearchOutcome outcome) onOutcome,
    int limitPerSource = AppConstants.lyricSearchLimit,
  }) async {
    if (query.keyword.isEmpty) return;
    final activeSourceIds = resolveActiveSourceIds(sourceIds);
    if (activeSourceIds.isEmpty) return;
    await Future.wait([
      for (final sourceId in activeSourceIds)
        () async {
          final outcome = await searchSource(
            sourceId,
            query,
            limitPerSource: limitPerSource,
          );
          if (outcome != null) onOutcome(outcome);
        }(),
    ]);
  }

  /// 并发搜索所有启用的在线歌词源并按匹配档位、逐字偏好、来源优先级与匹配度排序。
  /// 单个源发生网络异常或超时会被局部吞掉，不影响其他源正常返回。
  Future<List<LyricMatchResult>> searchAll(
    LyricSearchQuery query, {
    List<LyricSourceId>? enabledSources,
    bool preferVerbatim = true,
    double minScore = AppConstants.lyricMinAutoMatchScore,
    double highConfidenceScore = AppConstants.lyricHighConfidenceMatchScore,
    int limitPerSource = AppConstants.lyricSearchLimit,
  }) async {
    final priority = enabledSources ?? AppConstants.defaultLyricSourceOrder;
    final activeSourceIds = resolveActiveSourceIds(priority);
    if (activeSourceIds.isEmpty || query.keyword.isEmpty) return const [];

    final resultsBySource = <LyricSourceId, List<LyricCandidate>>{};
    await searchSources(
      query,
      activeSourceIds,
      limitPerSource: limitPerSource,
      onOutcome: (outcome) {
        resultsBySource[outcome.sourceId] = outcome.candidates;
      },
    );
    final allCandidates = <LyricCandidate>[
      for (final sourceId in activeSourceIds) ...?resultsBySource[sourceId],
    ];
    return LyricsMatcher.rankCandidates(
      query,
      allCandidates,
      sourcePriority: priority,
      preferVerbatim: preferVerbatim,
      minScore: minScore,
      highConfidenceScore: highConfidenceScore,
    );
  }

  Future<({List<LyricCandidate> candidates, LyricSourceDiagnostic diagnostic})>
  _searchWithDiagnostics(
    LyricsSource source,
    LyricSearchQuery query, {
    required int limit,
    bool allowRetry = true,
  }) async {
    final stopwatch = Stopwatch()..start();
    List<LyricCandidate> results = const [];
    LyricSourceHealthState state;
    int? statusCode;
    String? apiCode;
    String? errorMessage;
    try {
      final result = allowRetry
          ? await _retryPolicy.run(
              () => source.searchWithDiagnostics(query, limit: limit),
              totalTimeout: _timeout,
              isCancelled: () => _closed,
              shouldRetryResult: (res) =>
                  res.candidates.isEmpty && _isRetryableIssue(res.issue),
              retryAfterHeaderOfResult: (res) => res.issue?.retryAfterHeader,
            )
          : await source.searchWithDiagnostics(query, limit: limit);
      results = result.candidates;
      final issue = result.issue;
      if (results.isNotEmpty) {
        state = LyricSourceHealthState.ok;
        statusCode = null;
        apiCode = null;
        errorMessage = null;
      } else {
        state = issue?.state ?? LyricSourceHealthState.empty;
        statusCode = issue?.statusCode;
        apiCode = issue?.apiCode;
        errorMessage = issue?.message;
      }
    } on Object catch (error) {
      results = const [];
      final (
        resolvedState,
        resolvedStatusCode,
        resolvedApiCode,
        resolvedMessage,
      ) = switch (error) {
        SourceHttpException e => (
          LyricSourceHealthState.httpError,
          e.statusCode,
          null,
          e.message,
        ),
        SourceApiException e => (
          LyricSourceHealthState.apiError,
          null,
          e.code,
          e.message,
        ),
        TimeoutException _ => (
          LyricSourceHealthState.timeout,
          null,
          null,
          error.toString(),
        ),
        SocketException _ ||
        TlsException _ ||
        HttpException _ ||
        http.ClientException _ => (
          LyricSourceHealthState.networkError,
          null,
          null,
          error.toString(),
        ),
        FormatException _ => (
          LyricSourceHealthState.parseError,
          null,
          null,
          error.toString(),
        ),
        _ => (LyricSourceHealthState.unknown, null, null, error.toString()),
      };
      state = resolvedState;
      statusCode = resolvedStatusCode;
      apiCode = resolvedApiCode;
      errorMessage = resolvedMessage;
    }
    stopwatch.stop();
    final diagnostic = LyricSourceDiagnostic(
      sourceId: source.id,
      state: state,
      statusCode: statusCode,
      apiCode: apiCode,
      latencyMs: stopwatch.elapsedMilliseconds,
      candidateCount: results.length,
      errorMessage: errorMessage,
      checkedAt: DateTime.now(),
    );
    _lastDiagnostics[source.id] = diagnostic;
    return (candidates: results, diagnostic: diagnostic);
  }

  /// Concurrently probes registered sources and updates the latest diagnostics.
  Future<Map<LyricSourceId, LyricSourceDiagnostic>> checkSourcesHealth({
    List<LyricSourceId>? sourceIds,
  }) async {
    final requested = sourceIds ?? registeredSourceIds;
    final sources = <LyricsSource>[
      for (final id in requested) ?_sourcesById[id],
    ];
    await Future.wait(
      sources.map((source) async {
        final query = LyricSourceRegistry.descriptorOf(
          source.id,
        ).healthCheckQuery;
        await _searchWithDiagnostics(
          source,
          query,
          limit: 1,
          allowRetry: false,
        );
      }),
    );
    return Map.unmodifiable({
      for (final id in requested) id: ?_lastDiagnostics[id],
    });
  }

  /// 按候选所属源拉取并解析完整歌词文档。
  Future<LyricDocument?> fetchLyrics(LyricCandidate candidate) async {
    if (_closed) return null;
    final source = _sourcesById[candidate.sourceId];
    if (source == null) return null;
    return _retryPolicy.run(
      () => source.fetchLyrics(candidate),
      totalTimeout: _timeout,
      isCancelled: () => _closed,
    );
  }

  bool _isRetryableIssue(LyricSourceIssue? issue) {
    if (issue == null || !issue.retryable) return false;
    if (issue.statusCode != null) {
      return _retryPolicy.isRetryableStatusCode(issue.statusCode!);
    }
    if (issue.state == LyricSourceHealthState.apiError) {
      final parsedCode = int.tryParse(issue.apiCode ?? '');
      return parsedCode != null &&
          _retryPolicy.isRetryableStatusCode(parsedCode);
    }
    return issue.state == LyricSourceHealthState.networkError;
  }

  /// 自动并发搜索并拉取最佳匹配歌词。
  /// 先在「精准匹配档」（`>= highConfidenceScore`）内严格遵循逐字偏好与来源顺序完成择优；
  /// 无有效歌词时回退至「模糊候选档」，以匹配度优先，避免低分翻唱或弱匹配覆盖更接近的歌词。
  Future<LyricMatchResult?> fetchBestMatch(
    LyricSearchQuery query, {
    List<LyricSourceId>? enabledSources,
    bool preferVerbatim = true,
    double minScore = AppConstants.lyricMinAutoMatchScore,
    double highConfidenceScore = AppConstants.lyricHighConfidenceMatchScore,
    int maxFetchAttempts = AppConstants.lyricMaxAutoFetchAttempts,
  }) async {
    final priority = enabledSources ?? AppConstants.defaultLyricSourceOrder;
    final ranked = await searchAll(
      query,
      enabledSources: priority,
      preferVerbatim: preferVerbatim,
      minScore: minScore,
      highConfidenceScore: highConfidenceScore,
    );
    final eligible = ranked
        .where((result) => result.score >= minScore)
        .toList();
    if (eligible.isEmpty || maxFetchAttempts <= 0) return null;

    final highTier = eligible
        .where((result) => result.score >= highConfidenceScore)
        .toList();
    final fuzzyTier = eligible
        .where((result) => result.score < highConfidenceScore)
        .toList();

    var remainingAttempts = maxFetchAttempts;
    for (final tier in [
      (items: highTier, strictPriority: true),
      (items: fuzzyTier, strictPriority: false),
    ]) {
      if (tier.items.isEmpty || remainingAttempts <= 0) continue;
      final outcome = await _fetchFromTier(
        tier.items,
        priority: priority,
        preferVerbatim: preferVerbatim,
        strictPriority: tier.strictPriority,
        maxAttempts: remainingAttempts,
      );
      remainingAttempts -= outcome.attemptsUsed;
      if (outcome.match != null) return outcome.match;
    }

    return null;
  }

  Future<({LyricMatchResult? match, int attemptsUsed})> _fetchFromTier(
    List<LyricMatchResult> tierItems, {
    required List<LyricSourceId> priority,
    required bool preferVerbatim,
    required bool strictPriority,
    required int maxAttempts,
  }) async {
    int priorityIndex(LyricSourceId source) {
      final index = priority.indexOf(source);
      return index < 0 ? priority.length : index;
    }

    bool outranksFallback(
      LyricMatchResult candidate,
      LyricMatchResult current,
    ) {
      final candSync = candidate.document!.syncType.index;
      final currSync = current.document!.syncType.index;
      if (strictPriority) {
        if (candSync != currSync) return candSync > currSync;
        return priorityIndex(candidate.candidate.sourceId) <
            priorityIndex(current.candidate.sourceId);
      }
      final candSynced = candSync >= LyricSyncType.line.index;
      final currSynced = currSync >= LyricSyncType.line.index;
      if (candSynced != currSynced) return candSynced;
      // In the fuzzy tier, prefer substantially closer metadata matches over
      // weak verbatim results; break near-ties (<= 0.05) by sync quality.
      final scoreDiff = candidate.score - current.score;
      if (scoreDiff.abs() > 0.05) return scoreDiff > 0;
      if (candSync != currSync) return candSync > currSync;
      if (scoreDiff != 0) return scoreDiff > 0;
      return priorityIndex(candidate.candidate.sourceId) <
          priorityIndex(current.candidate.sourceId);
    }

    LyricMatchResult? fallback;
    final perSourceAttempts = <LyricSourceId, int>{};
    var attempts = 0;

    Future<LyricMatchResult?> tryFetch(LyricMatchResult item) async {
      final used = perSourceAttempts[item.candidate.sourceId] ?? 0;
      if (attempts >= maxAttempts ||
          used >= AppConstants.lyricMaxAutoFetchPerSource) {
        return null;
      }
      attempts++;
      perSourceAttempts[item.candidate.sourceId] = used + 1;
      try {
        final doc = await fetchLyrics(item.candidate);
        if (doc == null || doc.isEmpty) return null;
        return item.copyWith(document: doc);
      } on Object {
        return null;
      }
    }

    bool isIdeal(LyricDocument doc) => preferVerbatim
        ? doc.syncType == LyricSyncType.verbatim
        : doc.syncType.index >= LyricSyncType.line.index;

    if (!strictPriority) {
      for (final item in tierItems) {
        if (attempts >= maxAttempts) break;
        if (fallback != null &&
            fallback.document!.syncType.index >= LyricSyncType.line.index &&
            fallback.score - item.score > 0.05) {
          break;
        }
        final populated = await tryFetch(item);
        if (populated == null) continue;
        if (isIdeal(populated.document!) &&
            (fallback == null || outranksFallback(populated, fallback))) {
          return (match: populated, attemptsUsed: attempts);
        }
        if (fallback == null || outranksFallback(populated, fallback)) {
          fallback = populated;
        }
      }
      return (match: fallback, attemptsUsed: attempts);
    }

    final bucketByKey = <(bool, LyricSourceId), List<LyricMatchResult>>{};
    for (final item in tierItems) {
      final key = (
        preferVerbatim ? item.candidate.hasVerbatimHint : false,
        item.candidate.sourceId,
      );
      bucketByKey.putIfAbsent(key, () => []).add(item);
    }

    for (final bucket in bucketByKey.values) {
      if (attempts >= maxAttempts) break;
      final bucketSource = bucket.first.candidate.sourceId;
      final bucketHasVerbatimHint = bucket.first.candidate.hasVerbatimHint;
      if (fallback != null &&
          fallback.document!.syncType.index >= LyricSyncType.line.index &&
          preferVerbatim &&
          !bucketHasVerbatimHint &&
          priorityIndex(bucketSource) >=
              priorityIndex(fallback.candidate.sourceId)) {
        continue;
      }
      for (final item in bucket) {
        if (attempts >= maxAttempts ||
            (perSourceAttempts[bucketSource] ?? 0) >=
                AppConstants.lyricMaxAutoFetchPerSource) {
          break;
        }
        final populated = await tryFetch(item);
        if (populated == null) continue;
        if (isIdeal(populated.document!)) {
          return (match: populated, attemptsUsed: attempts);
        }
        if (fallback == null || outranksFallback(populated, fallback)) {
          fallback = populated;
        }
        if (populated.document!.syncType.index >= LyricSyncType.line.index &&
            (!preferVerbatim || !bucketHasVerbatimHint)) {
          break;
        }
      }
    }

    return (match: fallback, attemptsUsed: attempts);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final source in _sourcesById.values) {
      source.close();
    }
    _ownedClient?.close();
  }
}
