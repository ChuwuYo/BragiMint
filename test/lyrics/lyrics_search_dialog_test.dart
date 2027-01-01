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

Future<void> _pumpDialog(
  WidgetTester tester,
  LyricsProvider provider, {
  SaveLyricTextFileCallback? saveTextFile,
}) async {
  await tester.binding.setSurfaceSize(const Size(1280, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: LyricsSearchDialog(item: _item, saveTextFile: saveTextFile),
        ),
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

class _FailingSearchProvider extends LyricsProvider {
  _FailingSearchProvider()
    : super(
        repository: LyricsRepository(sources: const []),
        ioService: FakeLyricsIoService(),
      );

  final Completer<void> failGate = Completer<void>();

  @override
  Future<void> searchCandidatesForItem(
    LyricTaskItem item, {
    String? customKeyword,
    required LyricSearchSnapshotCallback onSnapshot,
  }) async {
    onSnapshot(
      const LyricSearchSnapshot(
        candidates: [
          LyricMatchResult(
            candidate: LyricCandidate(
              sourceId: LyricSourceId.netease,
              id: 'flaky',
              title: '异常前候选',
              artists: ['Artist'],
            ),
            score: 1.0,
          ),
        ],
        activeSources: [LyricSourceId.netease],
        loadingSources: <LyricSourceId>{},
        fetchedSources: {LyricSourceId.netease},
        failedSources: <LyricSourceId>{},
      ),
    );
    await failGate.future;
    throw StateError('search failed');
  }

  @override
  Future<LyricDocument?> fetchCandidateDocument(
    LyricCandidate candidate,
  ) async {
    return const LyricDocument(
      lines: [LyricLine(startMs: 1000, originalText: '异常前临时歌词')],
    );
  }
}

List<LyricMatchResult> _matchesForIds(List<String> ids) => [
  for (final id in ids)
    LyricMatchResult(
      candidate: LyricCandidate(
        sourceId: LyricSourceId.netease,
        id: id,
        title: '候选 $id',
        artists: const ['Artist'],
      ),
      score: 1.0,
    ),
];

bool _tileSelected(WidgetTester tester, String title) {
  final tile = tester.widget<ListTile>(
    find.ancestor(of: find.text(title), matching: find.byType(ListTile)).first,
  );
  return tile.selected;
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

  testWidgets(
    'upgrades auto-selection after saving when a slower source ranked higher',
    (tester) async {
      final slowGate = Completer<void>();
      final saveGate = Completer<String?>();
      var saveStarted = false;
      final fastSource = StubLyricsSource(
        id: LyricSourceId.netease,
        candidates: const [
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'save-fast',
            title: '晴天',
            artists: ['周杰伦'],
            album: '快源保存专辑',
            durationMs: 269000,
          ),
        ],
        documents: const {
          'save-fast': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '快源保存歌词')],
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
              id: 'save-slow',
              title: '晴天',
              artists: ['周杰伦'],
              album: '慢源保存专辑',
              durationMs: 269000,
              hasVerbatimHint: true,
            ),
          ];
        },
        documents: const {
          'save-slow': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '慢源保存歌词')],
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

      await _pumpDialog(
        tester,
        provider,
        saveTextFile:
            ({
              required String fileName,
              required String content,
              String? dialogTitle,
              String? initialDirectory,
              List<String>? allowedExtensions,
            }) {
              saveStarted = true;
              return saveGate.future;
            },
      );
      expect(find.textContaining('快源保存歌词'), findsOneWidget);

      await tester.tap(find.text('下载文件'));
      await tester.pump();
      expect(saveStarted, isTrue);

      slowGate.complete();
      await _pumpFrames(tester);

      saveGate.complete('/tmp/sunny.lrc');
      await _pumpFrames(tester);

      expect(find.textContaining('慢源保存歌词'), findsOneWidget);
      expect(find.textContaining('快源保存歌词'), findsNothing);
      final slowTile = tester.widget<ListTile>(
        find.ancestor(
          of: find.textContaining('慢源保存专辑'),
          matching: find.byType(ListTile),
        ),
      );
      expect(slowTile.selected, isTrue);
      final fastTile = tester.widget<ListTile>(
        find.ancestor(
          of: find.textContaining('快源保存专辑'),
          matching: find.byType(ListTile),
        ),
      );
      expect(fastTile.selected, isFalse);
    },
  );

  testWidgets(
    'selects the pressed candidate when a re-ranked snapshot arrives before pointer up',
    (tester) async {
      final provider = _ManualSearchProvider();
      addTearDown(provider.dispose);

      await _pumpDialog(tester, provider);
      provider.requests[0].onSnapshot(
        LyricSearchSnapshot(
          candidates: _matchesForIds(const ['a', 'b']),
          activeSources: const [LyricSourceId.netease, LyricSourceId.qq],
          loadingSources: const {LyricSourceId.qq},
          fetchedSources: const {LyricSourceId.netease},
          failedSources: const <LyricSourceId>{},
        ),
      );
      await _pumpFrames(tester);
      expect(_tileSelected(tester, '候选 a'), isTrue);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('候选 b')),
      );
      await tester.pump(const Duration(milliseconds: 10));

      provider.requests[0].onSnapshot(
        LyricSearchSnapshot(
          candidates: _matchesForIds(const ['x', 'c', 'a', 'b']),
          activeSources: const [LyricSourceId.netease, LyricSourceId.qq],
          loadingSources: const {LyricSourceId.qq},
          fetchedSources: const {LyricSourceId.netease},
          failedSources: const <LyricSourceId>{},
        ),
      );
      await tester.pump(const Duration(milliseconds: 10));
      await gesture.up();
      await _pumpFrames(tester);

      expect(_tileSelected(tester, '候选 b'), isTrue);
      expect(_tileSelected(tester, '候选 c'), isFalse);
      expect(_tileSelected(tester, '候选 x'), isFalse);
    },
  );

  testWidgets(
    'ignores a pre-save row tap callback that runs after saving has started',
    (tester) async {
      final slowGate = Completer<void>();
      final saveGate = Completer<String?>();
      final netease = StubLyricsSource(
        id: LyricSourceId.netease,
        candidates: const [
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'keep-fast',
            title: '晴天',
            artists: ['周杰伦'],
            album: '保存前首选专辑',
            durationMs: 269000,
          ),
        ],
        documents: const {
          'keep-fast': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '保存前首选歌词')],
          ),
        },
      );
      final qq = StubLyricsSource(
        id: LyricSourceId.qq,
        onSearch: (_, _) async {
          await slowGate.future;
          return const [
            LyricCandidate(
              sourceId: LyricSourceId.qq,
              id: 'keep-slow',
              title: '晴天',
              artists: ['周杰伦'],
              album: '保存期间慢源专辑',
              durationMs: 269000,
              hasVerbatimHint: true,
            ),
          ];
        },
        documents: const {
          'keep-slow': LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: '保存期间慢源歌词')],
          ),
        },
      );
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: [netease, qq]),
        ioService: FakeLyricsIoService(),
      );
      addTearDown(provider.dispose);
      provider.setEnabledSources(const [
        LyricSourceId.netease,
        LyricSourceId.qq,
      ]);

      await _pumpDialog(
        tester,
        provider,
        saveTextFile:
            ({
              required String fileName,
              required String content,
              String? dialogTitle,
              String? initialDirectory,
              List<String>? allowedExtensions,
            }) {
              return saveGate.future;
            },
      );
      expect(find.textContaining('保存前首选歌词'), findsOneWidget);

      final staleOnTap = tester
          .widget<ListTile>(
            find.ancestor(
              of: find.textContaining('保存前首选专辑'),
              matching: find.byType(ListTile),
            ),
          )
          .onTap!;

      await tester.tap(find.text('下载文件'));
      await tester.pump();
      slowGate.complete();
      await _pumpFrames(tester);
      expect(find.textContaining('保存期间慢源歌词'), findsNothing);

      staleOnTap();
      await tester.pump();
      saveGate.complete('/tmp/sunny.lrc');
      await _pumpFrames(tester);

      expect(find.textContaining('保存期间慢源歌词'), findsOneWidget);
      expect(find.textContaining('保存前首选歌词'), findsNothing);
    },
  );

  testWidgets(
    'locks auto-selection when tapping the already selected candidate',
    (tester) async {
      final provider = _ManualSearchProvider();
      addTearDown(provider.dispose);

      await _pumpDialog(tester, provider);
      provider.requests[0].onSnapshot(
        LyricSearchSnapshot(
          candidates: _matchesForIds(const ['a', 'b']),
          activeSources: const [LyricSourceId.netease, LyricSourceId.qq],
          loadingSources: const {LyricSourceId.qq},
          fetchedSources: const {LyricSourceId.netease},
          failedSources: const <LyricSourceId>{},
        ),
      );
      await _pumpFrames(tester);
      expect(_tileSelected(tester, '候选 a'), isTrue);

      await tester.tap(find.text('候选 a'));
      await _pumpFrames(tester);

      provider.requests[0].onSnapshot(
        LyricSearchSnapshot(
          candidates: _matchesForIds(const ['c', 'a', 'b']),
          activeSources: const [LyricSourceId.netease, LyricSourceId.qq],
          loadingSources: const {LyricSourceId.qq},
          fetchedSources: const {LyricSourceId.netease},
          failedSources: const <LyricSourceId>{},
        ),
      );
      await _pumpFrames(tester);

      expect(_tileSelected(tester, '候选 a'), isTrue);
      expect(_tileSelected(tester, '候选 c'), isFalse);
    },
  );

  testWidgets('preserves list scroll offset when the search finishes', (
    tester,
  ) async {
    final provider = _ManualSearchProvider();
    addTearDown(provider.dispose);

    await _pumpDialog(tester, provider);
    final ids = [for (var i = 0; i < 30; i++) 'item-$i'];
    provider.requests[0].onSnapshot(
      LyricSearchSnapshot(
        candidates: _matchesForIds(ids),
        activeSources: const [LyricSourceId.netease, LyricSourceId.qq],
        loadingSources: const {LyricSourceId.qq},
        fetchedSources: const {LyricSourceId.netease},
        failedSources: const <LyricSourceId>{},
      ),
    );
    await _pumpFrames(tester);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    final listFinder = find.byType(ListView).first;
    await tester.drag(listFinder, const Offset(0, -240));
    await _pumpFrames(tester);
    final scrollableFinder = find
        .descendant(of: listFinder, matching: find.byType(Scrollable))
        .first;
    final offsetBefore = tester
        .state<ScrollableState>(scrollableFinder)
        .position
        .pixels;
    expect(offsetBefore, greaterThan(0));

    provider.requests[0].onSnapshot(
      LyricSearchSnapshot(
        candidates: _matchesForIds(ids),
        activeSources: const [LyricSourceId.netease, LyricSourceId.qq],
        loadingSources: const <LyricSourceId>{},
        fetchedSources: const {LyricSourceId.netease, LyricSourceId.qq},
        failedSources: const <LyricSourceId>{},
      ),
    );
    await _pumpFrames(tester);

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      tester.state<ScrollableState>(scrollableFinder).position.pixels,
      moreOrLessEquals(offsetBefore),
    );
  });

  testWidgets(
    'keeps search disabled on the initial loading-only snapshot until a source settles',
    (tester) async {
      final provider = _ManualSearchProvider();
      addTearDown(provider.dispose);

      await _pumpDialog(tester, provider);
      expect(provider.requests, hasLength(1));

      final searchButton = find.widgetWithText(FilledButton, '搜索');
      provider.requests[0].onSnapshot(
        const LyricSearchSnapshot(
          candidates: [],
          activeSources: [LyricSourceId.netease, LyricSourceId.qq],
          loadingSources: {LyricSourceId.netease, LyricSourceId.qq},
          fetchedSources: <LyricSourceId>{},
          failedSources: <LyricSourceId>{},
        ),
      );
      await _pumpFrames(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<FilledButton>(searchButton).onPressed, isNull);

      await tester.enterText(find.byType(TextField).first, '提前重搜');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpFrames(tester);
      expect(provider.requests, hasLength(1));

      provider.requests[0].onSnapshot(
        const LyricSearchSnapshot(
          candidates: [],
          activeSources: [LyricSourceId.netease, LyricSourceId.qq],
          loadingSources: {LyricSourceId.qq},
          fetchedSources: <LyricSourceId>{},
          failedSources: {LyricSourceId.netease},
        ),
      );
      await _pumpFrames(tester);
      expect(tester.widget<FilledButton>(searchButton).onPressed, isNotNull);
    },
  );

  testWidgets('allows a new search while slower sources are still loading', (
    tester,
  ) async {
    final firstSlowGate = Completer<void>();
    var neteaseCalls = 0;
    var qqCalls = 0;
    final netease = StubLyricsSource(
      id: LyricSourceId.netease,
      onSearch: (_, _) async {
        neteaseCalls++;
        if (neteaseCalls == 1) {
          return const [
            LyricCandidate(
              sourceId: LyricSourceId.netease,
              id: 'old-fast',
              title: '晴天',
              artists: ['周杰伦'],
              album: '首搜快源专辑',
              durationMs: 269000,
            ),
          ];
        }
        return const [
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'new-fast',
            title: '新关键词',
            album: '重搜快源专辑',
            durationMs: 269000,
          ),
        ];
      },
      documents: const {
        'old-fast': LyricDocument(
          lines: [LyricLine(startMs: 1000, originalText: '首搜快源歌词')],
        ),
        'new-fast': LyricDocument(
          lines: [LyricLine(startMs: 1000, originalText: '重搜快源歌词')],
        ),
      },
    );
    final qq = StubLyricsSource(
      id: LyricSourceId.qq,
      onSearch: (_, _) async {
        qqCalls++;
        if (qqCalls == 1) {
          await firstSlowGate.future;
          return const [
            LyricCandidate(
              sourceId: LyricSourceId.qq,
              id: 'old-slow',
              title: '晴天',
              artists: ['周杰伦'],
              album: '首搜慢源专辑',
              durationMs: 269000,
              hasVerbatimHint: true,
            ),
          ];
        }
        return const [];
      },
    );
    final provider = LyricsProvider(
      repository: LyricsRepository(sources: [netease, qq]),
      ioService: FakeLyricsIoService(),
    );
    addTearDown(provider.dispose);
    provider.setEnabledSources(const [LyricSourceId.netease, LyricSourceId.qq]);

    await _pumpDialog(tester, provider);
    expect(find.textContaining('首搜快源专辑'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    final searchButton = find.widgetWithText(FilledButton, '搜索');
    expect(tester.widget<FilledButton>(searchButton).onPressed, isNotNull);

    await tester.enterText(find.byType(TextField).first, '新关键词');
    await tester.pump();
    await tester.tap(searchButton);
    await _pumpFrames(tester);

    expect(find.textContaining('重搜快源专辑'), findsOneWidget);
    expect(find.textContaining('重搜快源歌词'), findsOneWidget);
    expect(find.textContaining('首搜快源专辑'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    firstSlowGate.complete();
    await _pumpFrames(tester);
    expect(find.textContaining('首搜慢源专辑'), findsNothing);
    expect(find.textContaining('重搜快源专辑'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets(
    'shows the empty result state without a failure notice when sources succeed empty',
    (tester) async {
      final provider = LyricsProvider(
        repository: LyricsRepository(
          retryPolicy: RetryPolicy.none,
          sources: [
            StubLyricsSource(id: LyricSourceId.netease),
            StubLyricsSource(id: LyricSourceId.qq),
          ],
        ),
        ioService: FakeLyricsIoService(),
      );
      addTearDown(provider.dispose);
      provider.setEnabledSources(const [
        LyricSourceId.netease,
        LyricSourceId.qq,
      ]);

      await _pumpDialog(tester, provider);

      expect(find.text('未找到匹配的歌词候选'), findsOneWidget);
      expect(find.textContaining('部分来源请求失败'), findsNothing);
      expect(find.text('所有已选来源均请求失败，请检查网络后重试'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    'ignores late search and preview completions after the dialog is disposed',
    (tester) async {
      final slowGate = Completer<void>();
      final previewGate = Completer<LyricDocument?>();
      final fastSource = StubLyricsSource(
        id: LyricSourceId.netease,
        candidates: const [
          LyricCandidate(
            sourceId: LyricSourceId.netease,
            id: 'unmount-fast',
            title: '晴天',
            artists: ['周杰伦'],
            album: '卸载快源专辑',
            durationMs: 269000,
          ),
        ],
        onFetch: (candidate, _) => candidate.id == 'unmount-fast'
            ? previewGate.future
            : Future.value(null),
      );
      final slowSource = StubLyricsSource(
        id: LyricSourceId.qq,
        onSearch: (_, _) async {
          await slowGate.future;
          return const [
            LyricCandidate(
              sourceId: LyricSourceId.qq,
              id: 'unmount-slow',
              title: '晴天',
              artists: ['周杰伦'],
              album: '卸载慢源专辑',
              durationMs: 269000,
              hasVerbatimHint: true,
            ),
          ];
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
      expect(find.textContaining('卸载快源专辑'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      slowGate.complete();
      previewGate.complete(
        const LyricDocument(
          lines: [LyricLine(startMs: 1000, originalText: '已卸载预览')],
        ),
      );
      await _pumpFrames(tester);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'clears selection and preview when a search fails after emitting a snapshot',
    (tester) async {
      final provider = _FailingSearchProvider();
      addTearDown(provider.dispose);

      await _pumpDialog(tester, provider);
      expect(find.textContaining('异常前候选'), findsOneWidget);
      expect(find.textContaining('异常前临时歌词'), findsOneWidget);

      provider.failGate.complete();
      await _pumpFrames(tester);

      expect(find.textContaining('异常前候选'), findsNothing);
      expect(find.textContaining('异常前临时歌词'), findsNothing);
      expect(find.text('选择左侧候选以预览格式化后的歌词'), findsOneWidget);
      final download = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, '下载文件'),
      );
      expect(download.onPressed, isNull);
      final apply = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '应用并保存'),
      );
      expect(apply.onPressed, isNull);
    },
  );
}
