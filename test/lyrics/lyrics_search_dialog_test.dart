import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/models/lyric_document.dart';
import 'package:bragimint/models/lyric_task_item.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/services/lyrics/lyrics_repository.dart';
import 'package:bragimint/services/lyrics/lyrics_source.dart';
import 'package:bragimint/services/retry_policy.dart';
import 'package:bragimint/widgets/lyrics/lyrics_search_dialog.dart';

import '../support/lyrics_fakes.dart';

const _item = LyricTaskItem(
  filePath: '/music/sunny.flac',
  fileName: 'sunny.flac',
  title: '晴天',
  artists: ['周杰伦'],
  album: '叶惠美',
  durationMs: 269000,
);

Future<void> _pumpFrames(WidgetTester tester, [int count = 6]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _pumpDialog(WidgetTester tester, LyricsProvider provider) async {
  await tester.binding.setSurfaceSize(const Size(1280, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: provider,
      child: const MaterialApp(
        locale: Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: LyricsSearchDialog(item: _item)),
      ),
    ),
  );
  await _pumpFrames(tester);
}

class _ManualSearchProvider extends LyricsProvider {
  _ManualSearchProvider()
    : super(
        repository: LyricsRepository(sources: const []),
        ioService: FakeLyricsIoService(),
      );

  final List<({String? customKeyword, LyricSearchSnapshotCallback onSnapshot})>
  requests = [];

  @override
  Future<void> searchCandidatesForItem(
    LyricTaskItem item, {
    String? customKeyword,
    required LyricSearchSnapshotCallback onSnapshot,
  }) async {
    requests.add((customKeyword: customKeyword, onSnapshot: onSnapshot));
  }
}

LyricSearchSnapshot _snapshotFor(
  String title, {
  Set<LyricSourceId> loadingSources = const <LyricSourceId>{},
}) {
  return LyricSearchSnapshot(
    candidates: [
      LyricMatchResult(
        candidate: LyricCandidate(
          sourceId: LyricSourceId.netease,
          id: title,
          title: title,
          artists: const ['Artist'],
        ),
        score: 1.0,
      ),
    ],
    activeSources: const [LyricSourceId.netease, LyricSourceId.qq],
    loadingSources: loadingSources,
    fetchedSources: const {LyricSourceId.netease},
    failedSources: const <LyricSourceId>{},
  );
}

void main() {
  testWidgets(
    'renders fast source results and upgrades selection when a slower source ranks higher',
    (tester) async {
      final slowGate = Completer<void>();
      final fastSource = StubLyricsSource(
        id: LyricSourceId.netease,
        candidates: const [
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'fast-1',
            title: '晴天',
            artists: ['周杰伦'],
            album: '快源专辑',
            durationMs: 240000,
          ),
        ],
        documents: const {
          'fast-1': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '快源歌词')],
          ),
        },
      );
      final slowSource = StubLyricsSource(
        id: LyricSourceId.qq,
        onSearch: (_, _) async {
          await slowGate.future;
          return const [
            LyricCandidate(
              sourceId: LyricSourceId.qq,
              id: 'slow-1',
              title: '晴天',
              artists: ['周杰伦'],
              album: '慢源专辑',
              durationMs: 269000,
              hasVerbatimHint: true,
            ),
          ];
        },
        documents: const {
          'slow-1': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '慢源歌词')],
          ),
        },
      );
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: [fastSource, slowSource]),
        ioService: FakeLyricsIoService(),
      );
      addTearDown(provider.dispose);
      provider.setEnabledSources(const [
        LyricSourceId.netease,
        LyricSourceId.qq,
      ]);

      await _pumpDialog(tester, provider);

      expect(find.textContaining('快源专辑'), findsOneWidget);
      expect(find.textContaining('慢源专辑'), findsNothing);
      expect(find.textContaining('快源歌词'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      slowGate.complete();
      await _pumpFrames(tester);

      expect(find.textContaining('慢源专辑'), findsOneWidget);
      expect(find.textContaining('快源专辑'), findsOneWidget);
      expect(find.textContaining('慢源歌词'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester.getTopLeft(find.textContaining('慢源专辑')).dy,
        lessThan(tester.getTopLeft(find.textContaining('快源专辑')).dy),
      );
    },
  );

  testWidgets(
    'does not override a manually selected candidate when a slower source returns',
    (tester) async {
      final slowGate = Completer<void>();
      final fastSource = StubLyricsSource(
        id: LyricSourceId.netease,
        candidates: const [
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'fast-top',
            title: '晴天',
            artists: ['周杰伦'],
            album: '快源首选专辑',
            durationMs: 269000,
          ),
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'fast-picked',
            title: '晴天',
            artists: ['周杰伦'],
            album: '用户选择专辑',
            durationMs: 255000,
          ),
        ],
        documents: const {
          'fast-top': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '快源首选歌词')],
          ),
          'fast-picked': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '用户选择歌词')],
          ),
        },
      );
      final slowSource = StubLyricsSource(
        id: LyricSourceId.qq,
        onSearch: (_, _) async {
          await slowGate.future;
          return const [
            LyricCandidate(
              sourceId: LyricSourceId.qq,
              id: 'slow-top',
              title: '晴天',
              artists: ['周杰伦'],
              album: '慢源插队专辑',
              durationMs: 269000,
              hasVerbatimHint: true,
            ),
          ];
        },
        documents: const {
          'slow-top': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '慢源插队歌词')],
          ),
        },
      );
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: [fastSource, slowSource]),
        ioService: FakeLyricsIoService(),
      );
      addTearDown(provider.dispose);
      provider.setEnabledSources(const [
        LyricSourceId.netease,
        LyricSourceId.qq,
      ]);

      await _pumpDialog(tester, provider);

      expect(find.textContaining('快源首选歌词'), findsOneWidget);
      await tester.tap(
        find.ancestor(
          of: find.textContaining('用户选择专辑'),
          matching: find.byType(ListTile),
        ),
      );
      await _pumpFrames(tester);
      expect(find.textContaining('用户选择歌词'), findsOneWidget);

      slowGate.complete();
      await _pumpFrames(tester);

      expect(find.textContaining('慢源插队专辑'), findsOneWidget);
      expect(find.textContaining('用户选择歌词'), findsOneWidget);
      expect(find.textContaining('慢源插队歌词'), findsNothing);
      final pickedTile = tester.widget<ListTile>(
        find.ancestor(
          of: find.textContaining('用户选择专辑'),
          matching: find.byType(ListTile),
        ),
      );
      expect(pickedTile.selected, isTrue);
      final slowTile = tester.widget<ListTile>(
        find.ancestor(
          of: find.textContaining('慢源插队专辑'),
          matching: find.byType(ListTile),
        ),
      );
      expect(slowTile.selected, isFalse);
    },
  );

  testWidgets(
    'isolates a failing source while showing results and partial failure info',
    (tester) async {
      final okSource = StubLyricsSource(
        id: LyricSourceId.netease,
        candidates: const [
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'ok-1',
            title: '晴天',
            artists: ['周杰伦'],
            album: '可用源专辑',
            durationMs: 269000,
          ),
        ],
        documents: const {
          'ok-1': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '可用源歌词')],
          ),
        },
      );
      final failingSource = StubLyricsSource(
        id: LyricSourceId.qq,
        onSearch: (_, _) async => throw const SocketException('offline'),
      );
      final provider = LyricsProvider(
        repository: LyricsRepository(
          retryPolicy: RetryPolicy.none,
          sources: [okSource, failingSource],
        ),
        ioService: FakeLyricsIoService(),
      );
      addTearDown(provider.dispose);
      provider.setEnabledSources(const [
        LyricSourceId.netease,
        LyricSourceId.qq,
      ]);

      await _pumpDialog(tester, provider);

      expect(find.textContaining('可用源专辑'), findsOneWidget);
      expect(find.textContaining('可用源歌词'), findsOneWidget);
      expect(find.text('部分来源请求失败（1/2）'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        provider.sourceDiagnostics[LyricSourceId.qq]?.state,
        LyricSourceHealthState.networkError,
      );
      expect(
        provider.sourceDiagnostics[LyricSourceId.netease]?.state,
        LyricSourceHealthState.ok,
      );
    },
  );

  testWidgets('shows all-failed state when every enabled source fails', (
    tester,
  ) async {
    final provider = LyricsProvider(
      repository: LyricsRepository(
        retryPolicy: RetryPolicy.none,
        sources: [
          StubLyricsSource(
            id: LyricSourceId.netease,
            onSearch: (_, _) async => throw const SocketException('offline'),
          ),
          StubLyricsSource(
            id: LyricSourceId.qq,
            onSearch: (_, _) async => throw const SocketException('offline'),
          ),
        ],
      ),
      ioService: FakeLyricsIoService(),
    );
    addTearDown(provider.dispose);
    provider.setEnabledSources(const [LyricSourceId.netease, LyricSourceId.qq]);

    await _pumpDialog(tester, provider);

    expect(find.text('所有已选来源均请求失败，请检查网络后重试'), findsOneWidget);
    expect(find.text('部分来源请求失败（2/2）'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('ignores stale snapshots from a superseded search request', (
    tester,
  ) async {
    final provider = _ManualSearchProvider();
    addTearDown(provider.dispose);

    await _pumpDialog(tester, provider);
    expect(provider.requests, hasLength(1));
    final firstRequest = provider.requests[0];
    expect(firstRequest.customKeyword, isNull);

    firstRequest.onSnapshot(_snapshotFor('Old First Search'));
    await _pumpFrames(tester);
    expect(find.text('Old First Search'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'New Keyword');
    await tester.pump();
    await tester.tap(find.text('搜索'));
    await _pumpFrames(tester);
    expect(provider.requests, hasLength(2));
    final secondRequest = provider.requests[1];
    expect(secondRequest.customKeyword, 'New Keyword');

    secondRequest.onSnapshot(_snapshotFor('Fresh Second Search'));
    await _pumpFrames(tester);
    expect(find.text('Fresh Second Search'), findsOneWidget);
    expect(find.text('Old First Search'), findsNothing);

    firstRequest.onSnapshot(
      _snapshotFor(
        'Stale First Search',
        loadingSources: const {LyricSourceId.qq},
      ),
    );
    await _pumpFrames(tester);
    expect(find.text('Stale First Search'), findsNothing);
    expect(find.text('Fresh Second Search'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets(
    'keeps the upgraded preview when an earlier slow preview finishes later',
    (tester) async {
      final fastPreviewGate = Completer<LyricDocument?>();
      final slowGate = Completer<void>();
      final fastSource = StubLyricsSource(
        id: LyricSourceId.netease,
        candidates: const [
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'fast-preview',
            title: '晴天',
            artists: ['周杰伦'],
            album: '快源预览专辑',
            durationMs: 269000,
          ),
        ],
        onFetch: (candidate, _) => candidate.id == 'fast-preview'
            ? fastPreviewGate.future
            : Future.value(null),
      );
      final slowSource = StubLyricsSource(
        id: LyricSourceId.qq,
        onSearch: (_, _) async {
          await slowGate.future;
          return const [
            LyricCandidate(
              sourceId: LyricSourceId.qq,
              id: 'slow-preview',
              title: '晴天',
              artists: ['周杰伦'],
              album: '慢源预览专辑',
              durationMs: 269000,
              hasVerbatimHint: true,
            ),
          ];
        },
        documents: const {
          'slow-preview': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '慢源预览歌词')],
          ),
        },
      );
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: [fastSource, slowSource]),
        ioService: FakeLyricsIoService(),
      );
      addTearDown(provider.dispose);
      provider.setEnabledSources(const [
        LyricSourceId.netease,
        LyricSourceId.qq,
      ]);

      await _pumpDialog(tester, provider);
      expect(find.textContaining('快源预览专辑'), findsOneWidget);
      expect(find.textContaining('快源预览歌词'), findsNothing);

      slowGate.complete();
      await _pumpFrames(tester);
      expect(find.textContaining('慢源预览歌词'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      fastPreviewGate.complete(
        const LyricDocument(
          lines: [LyricLine(startMs: 1000, originalText: '快源迟到预览歌词')],
        ),
      );
      await _pumpFrames(tester);
      expect(find.textContaining('慢源预览歌词'), findsOneWidget);
      expect(find.textContaining('快源迟到预览歌词'), findsNothing);
      final slowTile = tester.widget<ListTile>(
        find.ancestor(
          of: find.textContaining('慢源预览专辑'),
          matching: find.byType(ListTile),
        ),
      );
      expect(slowTile.selected, isTrue);
    },
  );
}
