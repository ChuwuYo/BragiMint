import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:bragimint/constants.dart';
import 'package:bragimint/models/lyric_document.dart';
import 'package:bragimint/models/lyric_task_item.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/services/http_source_support.dart';
import 'package:bragimint/services/lyrics/kuwo_lyrics_source.dart';
import 'package:bragimint/services/lyrics/lyrics_io_service.dart';
import 'package:bragimint/services/lyrics/lyrics_matcher.dart';
import 'package:bragimint/services/lyrics/lyrics_repository.dart';
import 'package:bragimint/services/lyrics/lyrics_source.dart';
import 'package:bragimint/services/lyrics/migu_lyrics_source.dart';
import 'package:bragimint/services/lyrics/netease_lyrics_source.dart';
import 'package:bragimint/services/lyrics/qq_music_lyrics_source.dart';
import 'package:bragimint/services/retry_policy.dart';

import '../support/http_fixtures.dart';
import '../support/lyrics_fakes.dart';

void main() {
  group('LyricsProvider incremental candidate search', () {
    test(
      'emits snapshots per settled source, re-ranks with LyricsMatcher, and isolates failures',
      () async {
        final neteaseGate = Completer<List<LyricCandidate>>();
        final qqGate = Completer<List<LyricCandidate>>();
        final kugouGate = Completer<List<LyricCandidate>>();
        const fast = LyricCandidate(
          sourceId: LyricSourceId.netease,
          id: 'fast',
          title: '晴天',
          artists: ['周杰伦'],
          album: '叶惠美',
          durationMs: 269000,
        );
        const slow = LyricCandidate(
          sourceId: LyricSourceId.qq,
          id: 'slow',
          title: '晴天',
          artists: ['周杰伦'],
          album: '叶惠美',
          durationMs: 269000,
          hasVerbatimHint: true,
        );
        final repository = LyricsRepository(
          retryPolicy: RetryPolicy.none,
          sources: [
            StubLyricsSource(
              id: LyricSourceId.netease,
              onSearch: (_, _) => neteaseGate.future,
            ),
            StubLyricsSource(
              id: LyricSourceId.qq,
              onSearch: (_, _) => qqGate.future,
            ),
            StubLyricsSource(
              id: LyricSourceId.kugou,
              onSearch: (_, _) async {
                await kugouGate.future;
                throw const SocketException('offline');
              },
            ),
          ],
        );
        final provider = LyricsProvider(
          repository: repository,
          ioService: FakeLyricsIoService(),
        );
        addTearDown(provider.dispose);
        provider.setEnabledSources(const [
          LyricSourceId.netease,
          LyricSourceId.qq,
          LyricSourceId.kugou,
        ]);
        const item = LyricTaskItem(
          filePath: '/music/sunny.flac',
          fileName: 'sunny.flac',
          title: '晴天',
          artists: ['周杰伦'],
          album: '叶惠美',
          durationMs: 269000,
        );

        final snapshots = <LyricSearchSnapshot>[];
        final searchFuture = provider.searchCandidatesForItem(
          item,
          onSnapshot: snapshots.add,
        );
        await Future<void>.delayed(Duration.zero);
        expect(snapshots, hasLength(1));
        expect(snapshots.single.candidates, isEmpty);
        expect(snapshots.single.activeSources, const [
          LyricSourceId.netease,
          LyricSourceId.qq,
          LyricSourceId.kugou,
        ]);
        expect(snapshots.single.loadingSources, {
          LyricSourceId.netease,
          LyricSourceId.qq,
          LyricSourceId.kugou,
        });
        expect(snapshots.single.isSearching, isTrue);

        neteaseGate.complete(const [fast]);
        await Future<void>.delayed(Duration.zero);
        expect(snapshots, hasLength(2));
        expect(snapshots.last.candidates.single.candidate.id, 'fast');
        expect(snapshots.last.candidates.single.score, 1.0);
        expect(snapshots.last.loadingSources, {
          LyricSourceId.qq,
          LyricSourceId.kugou,
        });
        expect(snapshots.last.fetchedSources, {LyricSourceId.netease});

        qqGate.complete(const [slow]);
        await Future<void>.delayed(Duration.zero);
        expect(snapshots, hasLength(3));
        expect(snapshots.last.candidates.map((m) => m.candidate.id), [
          'slow',
          'fast',
        ]);
        expect(snapshots.last.loadingSources, {LyricSourceId.kugou});
        expect(snapshots.last.fetchedSources, {
          LyricSourceId.netease,
          LyricSourceId.qq,
        });

        kugouGate.complete(const []);
        await searchFuture;
        expect(snapshots, hasLength(4));
        final finalSnapshot = snapshots.last;
        expect(finalSnapshot.isSearching, isFalse);
        expect(finalSnapshot.loadingSources, isEmpty);
        expect(finalSnapshot.failedSources, {LyricSourceId.kugou});
        expect(finalSnapshot.fetchedSources, {
          LyricSourceId.netease,
          LyricSourceId.qq,
        });
        expect(finalSnapshot.candidates.map((m) => m.candidate.id), [
          'slow',
          'fast',
        ]);
        final expected = LyricsMatcher.rankCandidates(
          const LyricSearchQuery(
            title: '晴天',
            artists: ['周杰伦'],
            album: '叶惠美',
            durationMs: 269000,
          ),
          const [fast, slow],
          sourcePriority: const [
            LyricSourceId.netease,
            LyricSourceId.qq,
            LyricSourceId.kugou,
          ],
        );
        expect(
          finalSnapshot.candidates.map((m) => m.score),
          expected.map((m) => m.score),
        );
        expect(
          provider.sourceDiagnostics[LyricSourceId.kugou]?.state,
          LyricSourceHealthState.networkError,
        );
        expect(
          provider.sourceDiagnostics[LyricSourceId.netease]?.state,
          LyricSourceHealthState.ok,
        );
        expect(
          provider.sourceDiagnostics[LyricSourceId.qq]?.state,
          LyricSourceHealthState.ok,
        );
      },
    );

    test(
      'emits a terminal empty snapshot when no source is active or keyword is empty',
      () async {
        const item = LyricTaskItem(
          filePath: '/music/sunny.flac',
          fileName: 'sunny.flac',
          title: '晴天',
          artists: ['周杰伦'],
        );
        final noSources = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: FakeLyricsIoService(),
        );
        addTearDown(noSources.dispose);

        final noSourceSnapshots = <LyricSearchSnapshot>[];
        await noSources.searchCandidatesForItem(
          item,
          onSnapshot: noSourceSnapshots.add,
        );
        expect(noSourceSnapshots, hasLength(1));
        expect(noSourceSnapshots.single.candidates, isEmpty);
        expect(noSourceSnapshots.single.activeSources, isEmpty);
        expect(noSourceSnapshots.single.isSearching, isFalse);
        expect(noSourceSnapshots.single.allSourcesFailed, isFalse);

        final stubSource = StubLyricsSource(id: LyricSourceId.netease);
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: [stubSource]),
          ioService: FakeLyricsIoService(),
        );
        addTearDown(provider.dispose);
        const blankItem = LyricTaskItem(
          filePath: '/music/blank.flac',
          fileName: '',
          title: '',
          artists: [],
        );

        final snapshots = <LyricSearchSnapshot>[];
        await provider.searchCandidatesForItem(
          blankItem,
          onSnapshot: snapshots.add,
        );
        expect(snapshots, hasLength(1));
        expect(snapshots.single.candidates, isEmpty);
        expect(snapshots.single.activeSources, const [LyricSourceId.netease]);
        expect(snapshots.single.loadingSources, isEmpty);
        expect(snapshots.single.fetchedSources, isEmpty);
        expect(snapshots.single.failedSources, isEmpty);
        expect(snapshots.single.isSearching, isFalse);
        expect(snapshots.single.allSourcesFailed, isFalse);
        expect(stubSource.searchAttempts, 0);
      },
    );

    test(
      'treats empty successful sources as fetched while isolating failures',
      () async {
        final repository = LyricsRepository(
          retryPolicy: RetryPolicy.none,
          sources: [
            StubLyricsSource(id: LyricSourceId.netease),
            StubLyricsSource(
              id: LyricSourceId.qq,
              onSearch: (_, _) async => throw const SocketException('offline'),
            ),
          ],
        );
        final provider = LyricsProvider(
          repository: repository,
          ioService: FakeLyricsIoService(),
        );
        addTearDown(provider.dispose);
        provider.setEnabledSources(const [
          LyricSourceId.netease,
          LyricSourceId.qq,
        ]);
        const item = LyricTaskItem(
          filePath: '/music/sunny.flac',
          fileName: 'sunny.flac',
          title: '晴天',
          artists: ['周杰伦'],
        );

        final snapshots = <LyricSearchSnapshot>[];
        await provider.searchCandidatesForItem(item, onSnapshot: snapshots.add);
        final last = snapshots.last;
        expect(last.candidates, isEmpty);
        expect(last.isSearching, isFalse);
        expect(last.fetchedSources, {LyricSourceId.netease});
        expect(last.failedSources, {LyricSourceId.qq});
        expect(last.allSourcesFailed, isFalse);
        expect(
          provider.sourceDiagnostics[LyricSourceId.netease]?.state,
          LyricSourceHealthState.empty,
        );
        expect(
          provider.sourceDiagnostics[LyricSourceId.qq]?.state,
          LyricSourceHealthState.networkError,
        );
      },
    );

    test(
      'honors custom enabled source priority in incremental ranking',
      () async {
        final provider = LyricsProvider(
          repository: LyricsRepository(
            sources: [
              StubLyricsSource(
                id: LyricSourceId.netease,
                candidates: const [
                  LyricCandidate(
                    sourceId: LyricSourceId.netease,
                    id: 'netease',
                    title: '晴天',
                    artists: ['周杰伦'],
                  ),
                ],
              ),
              StubLyricsSource(
                id: LyricSourceId.qq,
                candidates: const [
                  LyricCandidate(
                    sourceId: LyricSourceId.qq,
                    id: 'qq',
                    title: '晴天',
                    artists: ['周杰伦'],
                  ),
                ],
              ),
            ],
          ),
          ioService: FakeLyricsIoService(),
        );
        addTearDown(provider.dispose);
        const item = LyricTaskItem(
          filePath: '/music/sunny.flac',
          fileName: 'sunny.flac',
          title: '晴天',
          artists: ['周杰伦'],
        );

        Future<List<String>> searchIds() async {
          final snapshots = <LyricSearchSnapshot>[];
          await provider.searchCandidatesForItem(
            item,
            onSnapshot: snapshots.add,
          );
          return [
            for (final match in snapshots.last.candidates) match.candidate.id,
          ];
        }

        provider.setEnabledSources(const [
          LyricSourceId.netease,
          LyricSourceId.qq,
        ]);
        expect(await searchIds(), ['netease', 'qq']);

        provider.setEnabledSources(const [
          LyricSourceId.qq,
          LyricSourceId.netease,
        ]);
        expect(await searchIds(), ['qq', 'netease']);
      },
    );

    test('ignores verbatim hint when output format is lineLrc', () async {
      final provider = LyricsProvider(
        repository: LyricsRepository(
          sources: [
            StubLyricsSource(
              id: LyricSourceId.netease,
              candidates: const [
                LyricCandidate(
                  sourceId: LyricSourceId.netease,
                  id: 'netease',
                  title: '晴天',
                  artists: ['周杰伦'],
                ),
              ],
            ),
            StubLyricsSource(
              id: LyricSourceId.qq,
              candidates: const [
                LyricCandidate(
                  sourceId: LyricSourceId.qq,
                  id: 'qq',
                  title: '晴天',
                  artists: ['周杰伦'],
                  hasVerbatimHint: true,
                ),
              ],
            ),
          ],
        ),
        ioService: FakeLyricsIoService(),
      );
      addTearDown(provider.dispose);
      provider.setEnabledSources(const [
        LyricSourceId.netease,
        LyricSourceId.qq,
      ]);
      const item = LyricTaskItem(
        filePath: '/music/sunny.flac',
        fileName: 'sunny.flac',
        title: '晴天',
        artists: ['周杰伦'],
      );

      Future<List<String>> searchIds() async {
        final snapshots = <LyricSearchSnapshot>[];
        await provider.searchCandidatesForItem(item, onSnapshot: snapshots.add);
        return [
          for (final match in snapshots.last.candidates) match.candidate.id,
        ];
      }

      expect(await searchIds(), ['qq', 'netease']);

      provider.setOutputFormat(LyricOutputFormat.lineLrc);
      expect(await searchIds(), ['netease', 'qq']);

      provider.setOutputFormat(LyricOutputFormat.verbatimLrc);
      expect(await searchIds(), ['qq', 'netease']);
    });

    test(
      'counts HTTP 200 API errors and malformed payloads as failedSources in incremental search',
      () async {
        const item = LyricTaskItem(
          filePath: '/music/sunny.flac',
          fileName: 'sunny.flac',
          title: '晴天',
          artists: ['周杰伦'],
        );

        final allFailedClient = MockClient((request) async {
          switch (request.url.host) {
            case 'music.163.com':
              return jsonHttpResponse({
                'code': 200,
                'result': {'songs': 'broken'},
              });
            case 'u.y.qq.com':
              return jsonHttpResponse({
                'code': 0,
                'req_1': {'code': 2001, 'data': <String, dynamic>{}},
              });
            case 'c.y.qq.com':
              return jsonHttpResponse({
                'code': 0,
                'data': {
                  'song': {'itemlist': <Object?>[]},
                },
              });
            case 'search.kuwo.cn':
              return jsonHttpResponse({'abslist': 'broken'});
            case 'c.musicapp.migu.cn':
              return jsonHttpResponse({
                'code': '000000',
                'songResultData': {'result': 'broken'},
              });
            default:
              throw StateError('Unexpected host ${request.url.host}');
          }
        });
        final allFailedProvider = LyricsProvider(
          repository: LyricsRepository(
            retryPolicy: RetryPolicy.none,
            sources: [
              NeteaseLyricsSource(client: allFailedClient),
              QqMusicLyricsSource(client: allFailedClient),
              KuwoLyricsSource(client: allFailedClient),
              MiguLyricsSource(client: allFailedClient),
            ],
          ),
          ioService: FakeLyricsIoService(),
        );
        addTearDown(allFailedProvider.dispose);
        allFailedProvider.setEnabledSources(const [
          LyricSourceId.netease,
          LyricSourceId.qq,
          LyricSourceId.kuwo,
          LyricSourceId.migu,
        ]);

        final allFailedSnapshots = <LyricSearchSnapshot>[];
        await allFailedProvider.searchCandidatesForItem(
          item,
          onSnapshot: allFailedSnapshots.add,
        );
        final allFailedFinal = allFailedSnapshots.last;
        expect(allFailedFinal.candidates, isEmpty);
        expect(allFailedFinal.fetchedSources, isEmpty);
        expect(allFailedFinal.failedSources, {
          LyricSourceId.netease,
          LyricSourceId.qq,
          LyricSourceId.kuwo,
          LyricSourceId.migu,
        });
        expect(allFailedFinal.allSourcesFailed, isTrue);
        for (final id in const [
          LyricSourceId.netease,
          LyricSourceId.kuwo,
          LyricSourceId.migu,
        ]) {
          expect(
            allFailedProvider.sourceDiagnostics[id]?.state,
            LyricSourceHealthState.parseError,
          );
        }
        expect(
          allFailedProvider.sourceDiagnostics[LyricSourceId.qq]?.state,
          LyricSourceHealthState.apiError,
        );
        expect(
          allFailedProvider.sourceDiagnostics[LyricSourceId.qq]?.apiCode,
          '2001',
        );

        final partialClient = MockClient((request) async {
          switch (request.url.host) {
            case 'music.163.com':
              return jsonHttpResponse({
                'code': 200,
                'result': {
                  'songs': [
                    {
                      'id': 1,
                      'name': '晴天',
                      'ar': [
                        {'name': '周杰伦'},
                      ],
                    },
                  ],
                },
              });
            case 'u.y.qq.com':
              return jsonHttpResponse({
                'code': 0,
                'req_1': {'code': 2001, 'data': <String, dynamic>{}},
              });
            case 'c.y.qq.com':
              return jsonHttpResponse({
                'code': 0,
                'data': {
                  'song': {'itemlist': <Object?>[]},
                },
              });
            case 'search.kuwo.cn':
              return jsonHttpResponse({'abslist': <Object?>[]});
            case 'c.musicapp.migu.cn':
              return jsonHttpResponse({
                'code': '100001',
                'info': 'rate limited',
              });
            default:
              throw StateError('Unexpected host ${request.url.host}');
          }
        });
        final partialProvider = LyricsProvider(
          repository: LyricsRepository(
            retryPolicy: RetryPolicy.none,
            sources: [
              NeteaseLyricsSource(client: partialClient),
              QqMusicLyricsSource(client: partialClient),
              KuwoLyricsSource(client: partialClient),
              MiguLyricsSource(client: partialClient),
            ],
          ),
          ioService: FakeLyricsIoService(),
        );
        addTearDown(partialProvider.dispose);
        partialProvider.setEnabledSources(const [
          LyricSourceId.netease,
          LyricSourceId.qq,
          LyricSourceId.kuwo,
          LyricSourceId.migu,
        ]);

        final partialSnapshots = <LyricSearchSnapshot>[];
        await partialProvider.searchCandidatesForItem(
          item,
          onSnapshot: partialSnapshots.add,
        );
        final partialFinal = partialSnapshots.last;
        expect(partialFinal.candidates, hasLength(1));
        expect(partialFinal.fetchedSources, {
          LyricSourceId.netease,
          LyricSourceId.kuwo,
        });
        expect(partialFinal.failedSources, {
          LyricSourceId.qq,
          LyricSourceId.migu,
        });
        expect(partialFinal.allSourcesFailed, isFalse);
        expect(
          partialProvider.sourceDiagnostics[LyricSourceId.netease]?.state,
          LyricSourceHealthState.ok,
        );
        expect(
          partialProvider.sourceDiagnostics[LyricSourceId.kuwo]?.state,
          LyricSourceHealthState.empty,
        );
        expect(
          partialProvider.sourceDiagnostics[LyricSourceId.qq]?.state,
          LyricSourceHealthState.apiError,
        );
        expect(
          partialProvider.sourceDiagnostics[LyricSourceId.qq]?.apiCode,
          '2001',
        );
        expect(
          partialProvider.sourceDiagnostics[LyricSourceId.migu]?.state,
          LyricSourceHealthState.apiError,
        );
        expect(
          partialProvider.sourceDiagnostics[LyricSourceId.migu]?.apiCode,
          '100001',
        );
      },
    );

    test(
      'LyricsRepository retries retryable apiError/httpError according to RetryPolicy and skips non-retryable apiError',
      () async {
        var miguRequests = 0;
        var neteaseBlockedRequests = 0;
        var neteaseTransientApiRequests = 0;
        final migu = MiguLyricsSource(
          client: MockClient((_) async {
            miguRequests++;
            return jsonHttpResponse({'code': '999999', 'info': 'quota'});
          }),
        );
        final neteaseBlocked = NeteaseLyricsSource(
          client: MockClient((_) async {
            neteaseBlockedRequests++;
            return jsonHttpResponse({'code': -460, 'msg': 'Cheating'});
          }),
        );
        final repo = LyricsRepository(
          sources: [migu, neteaseBlocked],
          retryPolicy: RetryPolicy(
            maxRetries: 2,
            baseDelay: Duration.zero,
            maxDelay: Duration.zero,
            delay: (_) async {},
          ),
        );
        addTearDown(repo.close);

        final outcomes = <LyricSourceSearchOutcome>[];
        await repo.searchSources(const LyricSearchQuery(title: '晴天'), const [
          LyricSourceId.migu,
          LyricSourceId.netease,
        ], onOutcome: outcomes.add);
        expect(miguRequests, 1);
        expect(neteaseBlockedRequests, 1);
        final miguDiag = outcomes
            .firstWhere((o) => o.sourceId == LyricSourceId.migu)
            .diagnostic;
        expect(miguDiag.state, LyricSourceHealthState.apiError);
        expect(miguDiag.statusCode, isNull);
        expect(miguDiag.apiCode, '999999');
        final neteaseBlockedDiag = outcomes
            .firstWhere((o) => o.sourceId == LyricSourceId.netease)
            .diagnostic;
        expect(neteaseBlockedDiag.state, LyricSourceHealthState.apiError);
        expect(neteaseBlockedDiag.statusCode, isNull);
        expect(neteaseBlockedDiag.apiCode, '-460');

        final neteaseTransientApi = NeteaseLyricsSource(
          client: MockClient((_) async {
            neteaseTransientApiRequests++;
            return jsonHttpResponse({'code': 503, 'msg': 'busy'});
          }),
        );
        final retryRepo = LyricsRepository(
          sources: [neteaseTransientApi],
          retryPolicy: RetryPolicy(
            maxRetries: 2,
            baseDelay: Duration.zero,
            maxDelay: Duration.zero,
            delay: (_) async {},
          ),
        );
        addTearDown(retryRepo.close);
        final retryOutcome = await retryRepo.searchSource(
          LyricSourceId.netease,
          const LyricSearchQuery(title: '晴天'),
        );
        expect(neteaseTransientApiRequests, 3);
        expect(retryOutcome?.diagnostic.state, LyricSourceHealthState.apiError);
        expect(retryOutcome?.diagnostic.statusCode, isNull);
        expect(retryOutcome?.diagnostic.apiCode, '503');

        var customPolicyRequests = 0;
        final neteaseCustom = NeteaseLyricsSource(
          client: MockClient((_) async {
            customPolicyRequests++;
            return jsonHttpResponse({'code': 503, 'msg': 'busy'});
          }),
        );
        final customPolicyRepo = LyricsRepository(
          sources: [neteaseCustom],
          retryPolicy: RetryPolicy(
            maxRetries: 2,
            baseDelay: Duration.zero,
            maxDelay: Duration.zero,
            retryStatusCodes: const {429},
            delay: (_) async {},
          ),
        );
        addTearDown(customPolicyRepo.close);
        await customPolicyRepo.searchSource(
          LyricSourceId.netease,
          const LyricSearchQuery(title: '晴天'),
        );
        expect(customPolicyRequests, 1);

        var http503Requests = 0;
        final neteaseHttp503 = NeteaseLyricsSource(
          client: MockClient((_) async {
            http503Requests++;
            return http.Response('busy', 503);
          }),
        );
        final http503Repo = LyricsRepository(
          sources: [neteaseHttp503],
          retryPolicy: RetryPolicy(
            maxRetries: 2,
            baseDelay: Duration.zero,
            maxDelay: Duration.zero,
            delay: (_) async {},
          ),
        );
        addTearDown(http503Repo.close);
        final http503Outcome = await http503Repo.searchSource(
          LyricSourceId.netease,
          const LyricSearchQuery(title: '晴天'),
        );
        expect(http503Requests, 3);
        expect(
          http503Outcome?.diagnostic.state,
          LyricSourceHealthState.httpError,
        );
        expect(http503Outcome?.diagnostic.statusCode, 503);
        expect(http503Outcome?.diagnostic.apiCode, isNull);

        var thrownNonRetryableAttempts = 0;
        var thrownRetryableAttempts = 0;
        final thrownRepo = LyricsRepository(
          sources: [
            StubLyricsSource(
              id: LyricSourceId.netease,
              onSearch: (_, _) async {
                thrownNonRetryableAttempts++;
                throw const SourceApiException('blocked', code: '-460');
              },
            ),
            StubLyricsSource(
              id: LyricSourceId.qq,
              onSearch: (_, _) async {
                thrownRetryableAttempts++;
                throw const SourceApiException(
                  'busy',
                  code: '503',
                  retryable: true,
                );
              },
            ),
          ],
          retryPolicy: RetryPolicy(
            maxRetries: 2,
            baseDelay: Duration.zero,
            maxDelay: Duration.zero,
            delay: (_) async {},
          ),
        );
        addTearDown(thrownRepo.close);
        final thrownNonRetryable = await thrownRepo.searchSource(
          LyricSourceId.netease,
          const LyricSearchQuery(title: '晴天'),
        );
        expect(thrownNonRetryableAttempts, 1);
        expect(
          thrownNonRetryable?.diagnostic.state,
          LyricSourceHealthState.apiError,
        );
        expect(thrownNonRetryable?.diagnostic.statusCode, isNull);
        expect(thrownNonRetryable?.diagnostic.apiCode, '-460');
        expect(thrownNonRetryable?.diagnostic.errorMessage, 'blocked');

        final thrownRetryable = await thrownRepo.searchSource(
          LyricSourceId.qq,
          const LyricSearchQuery(title: '晴天'),
        );
        expect(thrownRetryableAttempts, 3);
        expect(
          thrownRetryable?.diagnostic.state,
          LyricSourceHealthState.apiError,
        );
        expect(thrownRetryable?.diagnostic.statusCode, isNull);
        expect(thrownRetryable?.diagnostic.apiCode, '503');
        expect(thrownRetryable?.diagnostic.errorMessage, 'busy');
      },
    );
  });

  group('LyricsProvider settings and ordering', () {
    test('enforces original track and at least one enabled source', () {
      final provider = LyricsProvider();
      addTearDown(provider.dispose);

      expect(provider.trackOrder, [
        LyricTrackType.original,
        LyricTrackType.translation,
      ]);
      provider.toggleTrack(LyricTrackType.original);
      expect(provider.trackOrder, contains(LyricTrackType.original));

      provider.toggleTrack(LyricTrackType.romanization);
      expect(provider.trackOrder, [
        LyricTrackType.original,
        LyricTrackType.translation,
        LyricTrackType.romanization,
      ]);

      provider.setEnabledSources([LyricSourceId.qq]);
      provider.toggleSource(LyricSourceId.qq);
      expect(provider.enabledSources, [LyricSourceId.qq]);

      provider.toggleSource(LyricSourceId.netease);
      expect(provider.enabledSources, [
        LyricSourceId.qq,
        LyricSourceId.netease,
      ]);

      provider.moveSource(LyricSourceId.netease, -1);
      expect(provider.enabledSources, [
        LyricSourceId.netease,
        LyricSourceId.qq,
      ]);
    });
  });

  group('LyricsProvider batch fetch and manual apply', () {
    test('respects skipVerbatim policy and writes matched lyrics', () async {
      final io = FakeLyricsIoService({
        '/music/a.flac': const LyricTaskItem(
          filePath: '/music/a.flac',
          fileName: 'a.flac',
          title: '晴天',
          artists: ['周杰伦'],
          durationMs: 269000,
          localSyncType: LyricSyncType.line,
          hasEmbeddedLyric: true,
        ),
        '/music/b.flac': const LyricTaskItem(
          filePath: '/music/b.flac',
          fileName: 'b.flac',
          title: '已有逐字',
          artists: ['歌手'],
          localSyncType: LyricSyncType.verbatim,
          hasEmbeddedLyric: true,
        ),
      });

      final repo = LyricsRepository(
        sources: [
          StubLyricsSource(
            id: LyricSourceId.netease,
            candidates: const [
              LyricCandidate(
                sourceId: LyricSourceId.netease,
                id: 'song-1',
                title: '晴天',
                artists: ['周杰伦'],
                durationMs: 269000,
                hasVerbatimHint: true,
              ),
            ],
            documents: const {
              'song-1': LyricDocument(
                lines: [
                  LyricLine(
                    startMs: 1000,
                    endMs: 2000,
                    originalText: '故事的小黄花',
                    translationText: 'Little yellow flower',
                    syllables: [
                      LyricSyllable(startMs: 1000, endMs: 1500, text: '故事的'),
                      LyricSyllable(startMs: 1500, endMs: 2000, text: '小黄花'),
                    ],
                  ),
                ],
              ),
            },
          ),
        ],
      );

      final provider = LyricsProvider(repository: repo, ioService: io);
      addTearDown(provider.dispose);

      await provider.addFiles(['/music/a.flac', '/music/b.flac']);
      expect(provider.totalFilesCount, 2);

      provider.setFilter(LyricItemFilter.lineOnly);
      expect(provider.displayItems.map((e) => e.fileName), ['a.flac']);
      provider.setFilter(LyricItemFilter.all);

      final summary = await provider.startBatchFetch();
      expect(summary.saved, 1);
      expect(summary.skipped, 1);
      expect(summary.notFound, 0);
      expect(summary.failed, 0);

      expect(
        io.writtenTexts['/music/a.flac'],
        '[ti:晴天]\n[ar:周杰伦]\n[by:NetEase Cloud Music]\n'
        '[re:${AppConstants.appName}]\n[ve:${AppConstants.appVersion}]\n'
        '[00:01.00]故事的[00:01.50]小黄花[00:02.00]\n'
        '[00:01.00]Little yellow flower',
      );
      expect(io.writtenTexts.containsKey('/music/b.flac'), isFalse);

      final updatedA = provider.items.firstWhere(
        (e) => e.filePath == '/music/a.flac',
      );
      expect(updatedA.status, LyricItemStatus.saved);
      expect(updatedA.effectiveSyncType, LyricSyncType.verbatim);
      expect(updatedA.matchedSource, LyricSourceId.netease);
    });

    test(
      'manual apply writes formatted document and updates item status',
      () async {
        final io = FakeLyricsIoService({
          '/music/c.mp3': const LyricTaskItem(
            filePath: '/music/c.mp3',
            fileName: 'c.mp3',
            title: 'Yellow',
            artists: ['Coldplay'],
            localSyncType: LyricSyncType.none,
          ),
        });
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        addTearDown(provider.dispose);

        await provider.addFiles(['/music/c.mp3']);
        const doc = LyricDocument(
          lines: [LyricLine(startMs: 34000, originalText: 'Look at the stars')],
        );
        await provider.applyDocumentToItem(
          '/music/c.mp3',
          doc,
          sourceId: LyricSourceId.lrclib,
          score: 0.96,
        );

        expect(
          io.writtenTexts['/music/c.mp3'],
          '[ti:Yellow]\n[ar:Coldplay]\n[by:LRCLIB]\n'
          '[re:${AppConstants.appName}]\n[ve:${AppConstants.appVersion}]\n'
          '[00:34.00]Look at the stars',
        );
        expect(provider.items.single.status, LyricItemStatus.saved);
        expect(provider.items.single.effectiveSyncType, LyricSyncType.line);

        // Disabling metadata headers omits header tags cleanly.
        provider.setIncludeMetadataHeaders(false);
        await provider.applyDocumentToItem(
          '/music/c.mp3',
          doc,
          sourceId: LyricSourceId.lrclib,
          score: 0.96,
        );
        expect(io.writtenTexts['/music/c.mp3'], '[00:34.00]Look at the stars');
      },
    );

    test(
      'records persisted line syncType when lineLrc downgrades a verbatim document',
      () async {
        final io = FakeLyricsIoService({
          '/music/d.flac': const LyricTaskItem(
            filePath: '/music/d.flac',
            fileName: 'd.flac',
            title: '晴天',
            artists: ['周杰伦'],
            localSyncType: LyricSyncType.none,
          ),
        });
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        addTearDown(provider.dispose);

        await provider.addFiles(['/music/d.flac']);
        provider.setOutputFormat(LyricOutputFormat.lineLrc);
        const verbatimDoc = LyricDocument(
          lines: [
            LyricLine(
              startMs: 1000,
              endMs: 2000,
              originalText: '故事的小黄花',
              syllables: [
                LyricSyllable(startMs: 1000, endMs: 1500, text: '故事的'),
                LyricSyllable(startMs: 1500, endMs: 2000, text: '小黄花'),
              ],
            ),
          ],
        );
        await provider.applyDocumentToItem('/music/d.flac', verbatimDoc);
        expect(provider.items.single.localSyncType, LyricSyncType.line);
        expect(provider.items.single.effectiveSyncType, LyricSyncType.line);
      },
    );

    test(
      'dispose during in-flight async apply does not throw after completion',
      () async {
        final writeGate = Completer<void>();
        final io = FakeLyricsIoService()
          ..onWrite =
              ({
                required audioFilePath,
                required formattedText,
                required saveTarget,
                required outputFormat,
                sidecarDirectory,
              }) async {
                await writeGate.future;
                return null;
              };
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        await provider.addFiles(['/music/e.flac']);

        const doc = LyricDocument(
          lines: [LyricLine(startMs: 1000, originalText: 'Hello')],
        );
        final future = provider.applyDocumentToItem('/music/e.flac', doc);
        provider.dispose();
        writeGate.complete();
        await future;
      },
    );
  });

  group('Phase 5 Increment 1: offset, instrumental skip, cancel, transfer', () {
    test(
      'LyricDocument.shiftTimestamps shifts synced/verbatim lines and clamps at zero',
      () {
        const doc = LyricDocument(
          metadata: LyricMetadata(offsetMs: 250),
          lines: [
            LyricLine(
              startMs: 300,
              endMs: 1200,
              originalText: '你好',
              syllables: [
                LyricSyllable(startMs: 300, endMs: 700, text: '你'),
                LyricSyllable(startMs: 700, endMs: 1200, text: '好'),
              ],
            ),
            LyricLine(startMs: -1, originalText: 'Plain line'),
          ],
        );

        final delayed = doc.shiftTimestamps(500);
        expect(delayed.metadata.offsetMs, 250);
        expect(delayed.lines.first.startMs, 800);
        expect(delayed.lines.first.endMs, 1700);
        expect(delayed.lines.first.syllables.first.startMs, 800);
        expect(delayed.lines.first.syllables.last.endMs, 1700);
        expect(delayed.lines.last.startMs, -1);

        final clamped = doc.shiftTimestamps(-500);
        expect(clamped.metadata.offsetMs, 250);
        expect(clamped.lines.first.startMs, 0);
        expect(clamped.lines.first.syllables.first.startMs, 0);
        expect(clamped.lines.first.syllables.first.endMs, 200);
        expect(clamped.lines.first.syllables.last.startMs, 200);
        expect(clamped.lines.first.endMs, 700);
      },
    );

    test(
      'LyricSyllable, LyricLine, and LyricMetadata copyWith support clearing nullable fields',
      () {
        const syl = LyricSyllable(startMs: 100, endMs: 500, text: 'A');
        expect(syl.copyWith(clearEndMs: true).endMs, isNull);

        const line = LyricLine(
          startMs: 100,
          endMs: 500,
          originalText: 'A',
          translationText: 'T',
          romanizationText: 'R',
        );
        final clearedLine = line.copyWith(
          clearEndMs: true,
          clearTranslationText: true,
          clearRomanizationText: true,
        );
        expect(clearedLine.endMs, isNull);
        expect(clearedLine.translationText, isNull);
        expect(clearedLine.romanizationText, isNull);

        const meta = LyricMetadata(
          title: 'T',
          artist: 'A',
          album: 'Al',
          by: 'By',
          source: 'netease',
        );
        final clearedMeta = meta.copyWith(
          clearTitle: true,
          clearArtist: true,
          clearAlbum: true,
          clearBy: true,
          clearSource: true,
        );
        expect(clearedMeta.title, isNull);
        expect(clearedMeta.artist, isNull);
        expect(clearedMeta.album, isNull);
        expect(clearedMeta.by, isNull);
        expect(clearedMeta.source, isNull);
      },
    );

    test(
      'LyricTaskItem.effectiveSyncType reflects localSyncType even with stale fetchedDocument',
      () {
        const verbatimDoc = LyricDocument(
          lines: [
            LyricLine(
              startMs: 1000,
              endMs: 2000,
              originalText: 'Hi',
              syllables: [
                LyricSyllable(startMs: 1000, endMs: 2000, text: 'Hi'),
              ],
            ),
          ],
        );
        const item = LyricTaskItem(
          filePath: '/music/stale.flac',
          fileName: 'stale.flac',
          title: 'Stale',
          localSyncType: LyricSyncType.none,
          status: LyricItemStatus.skipped,
          fetchedDocument: verbatimDoc,
        );
        expect(item.effectiveSyncType, LyricSyncType.none);
      },
    );

    test(
      'LyricDocument.isInstrumentalPlaceholder detects placeholders without false positives',
      () {
        const placeholder = LyricDocument(
          lines: [
            LyricLine(startMs: 0, originalText: '晴天 - 周杰伦'),
            LyricLine(startMs: 1000, originalText: '纯音乐，请欣赏'),
          ],
        );
        const normalSong = LyricDocument(
          lines: [
            LyricLine(startMs: 1000, originalText: '纯音乐，请欣赏'),
            LyricLine(startMs: 5000, originalText: '故事的小黄花'),
          ],
        );
        const singleInstrumental = LyricDocument(
          lines: [LyricLine(startMs: 0, originalText: '[Instrumental]')],
        );

        expect(placeholder.isInstrumentalPlaceholder, isTrue);
        expect(singleInstrumental.isInstrumentalPlaceholder, isTrue);
        expect(normalSong.isInstrumentalPlaceholder, isFalse);
      },
    );

    test(
      'startBatchFetch skips instrumental titles and placeholder lyrics when enabled',
      () async {
        final io = FakeLyricsIoService({
          '/music/inst.flac': const LyricTaskItem(
            filePath: '/music/inst.flac',
            fileName: 'inst.flac',
            title: 'Lemon (Instrumental)',
            artists: ['米津玄师'],
          ),
          '/music/placeholder.flac': const LyricTaskItem(
            filePath: '/music/placeholder.flac',
            fileName: 'placeholder.flac',
            title: 'Interlude',
            artists: ['Artist'],
          ),
        });
        final source = StubLyricsSource(
          id: LyricSourceId.netease,
          candidates: const [
            LyricCandidate(
              sourceId: LyricSourceId.netease,
              id: 'p1',
              title: 'Interlude',
              artists: ['Artist'],
            ),
          ],
          documents: const {
            'p1': LyricDocument(
              lines: [LyricLine(startMs: 0, originalText: '纯音乐，请欣赏')],
            ),
          },
        );
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: [source]),
          ioService: io,
        );
        addTearDown(provider.dispose);

        await provider.addFiles([
          '/music/inst.flac',
          '/music/placeholder.flac',
        ]);
        final summary = await provider.startBatchFetch();
        expect(summary.saved, 0);
        expect(summary.skipped, 2);
        expect(io.writtenTexts, isEmpty);
      },
    );

    test(
      'cancelBatch stops pending slices and avoids writing cancelled in-flight items',
      () async {
        final gate = Completer<void>();
        final tracks = {
          for (var i = 1; i <= 4; i++)
            '/music/$i.flac': LyricTaskItem(
              filePath: '/music/$i.flac',
              fileName: '$i.flac',
              title: 'Song $i',
              artists: const ['Artist'],
            ),
        };
        final io = FakeLyricsIoService(tracks);
        final source = StubLyricsSource(
          onSearch: (query, _) async {
            await gate.future;
            return [
              LyricCandidate(
                sourceId: LyricSourceId.netease,
                id: '1',
                title: query.title,
                artists: query.artists,
              ),
            ];
          },
          onFetch: (_, _) async => const LyricDocument(
            lines: [LyricLine(startMs: 1000, originalText: 'Hello')],
          ),
        );
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: [source]),
          ioService: io,
        );
        addTearDown(provider.dispose);

        await provider.addFiles(tracks.keys.toList());
        final future = provider.startBatchFetch();
        await Future<void>.delayed(Duration.zero);
        provider.cancelBatch();
        expect(provider.isCancelling, isTrue);
        gate.complete();

        final summary = await future;
        expect(summary.cancelled, isTrue);
        expect(summary.saved, 0);
        expect(io.writtenTexts, isEmpty);
        expect(provider.isBusy, isFalse);
        expect(provider.isCancelling, isFalse);
      },
    );

    test(
      'shiftRawLyricsText and saveRawLyricsToItem work offline and update state',
      () async {
        final io = FakeLyricsIoService({
          '/music/local.flac': const LyricTaskItem(
            filePath: '/music/local.flac',
            fileName: 'local.flac',
            title: 'Local Song',
            hasEmbeddedLyric: true,
            localSyncType: LyricSyncType.line,
            existingLyricsText: '[00:01.00]Hello',
          ),
        });
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        addTearDown(provider.dispose);

        await provider.addFiles(['/music/local.flac']);
        final shifted = provider.shiftRawLyricsText(
          '[00:01.00]Hello',
          500,
          item: provider.items.single,
          outputFormat: LyricOutputFormat.lineLrc,
        );
        expect(shifted, contains('[00:01.50]Hello'));

        final ok = await provider.saveRawLyricsToItem(
          '/music/local.flac',
          shifted,
          saveTarget: LyricSaveTarget.sidecar,
        );
        expect(ok, isTrue);
        expect(io.writeLog.single.target, LyricSaveTarget.sidecar);
        expect(provider.items.single.sidecarPath, '/music/local.lrc');
        expect(provider.items.single.status, LyricItemStatus.saved);
      },
    );

    test(
      'batchTransferLyrics extracts embedded to sidecar and blocks garbled sidecar embed',
      () async {
        final io = FakeLyricsIoService(
          {
            '/music/a.flac': const LyricTaskItem(
              filePath: '/music/a.flac',
              fileName: 'a.flac',
              title: 'A',
              hasEmbeddedLyric: true,
              localSyncType: LyricSyncType.line,
            ),
            '/music/b.flac': const LyricTaskItem(
              filePath: '/music/b.flac',
              fileName: 'b.flac',
              title: 'B',
              sidecarPath: '/music/b.lrc',
              localSyncType: LyricSyncType.line,
              hasDecodingWarning: true,
            ),
            '/music/c.flac': const LyricTaskItem(
              filePath: '/music/c.flac',
              fileName: 'c.flac',
              title: 'C',
              sidecarPath: '/music/c.lrc',
              localSyncType: LyricSyncType.line,
            ),
          },
          {
            '/music/a.flac': const LocalLyricInspection(
              syncType: LyricSyncType.line,
              hasEmbeddedLyric: true,
              rawText: '[00:01.00]From tag',
              embeddedText: '[00:01.00]From tag',
            ),
            '/music/b.flac': const LocalLyricInspection(
              syncType: LyricSyncType.line,
              hasEmbeddedLyric: false,
              sidecarPath: '/music/b.lrc',
              rawText: '[00:01.00]\uFFFD\uFFFD',
              sidecarText: '[00:01.00]\uFFFD\uFFFD',
              hasDecodingWarning: true,
            ),
            '/music/c.flac': const LocalLyricInspection(
              syncType: LyricSyncType.line,
              hasEmbeddedLyric: false,
              sidecarPath: '/music/c.lrc',
              rawText: '[00:01.00]Clean sidecar',
              sidecarText: '[00:01.00]Clean sidecar',
            ),
          },
        );
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        addTearDown(provider.dispose);

        await provider.addFiles([
          '/music/a.flac',
          '/music/b.flac',
          '/music/c.flac',
        ]);

        final extractSummary = await provider.batchTransferLyrics(
          LyricTransferDirection.embeddedToSidecar,
        );
        expect(extractSummary.transferred, 1);
        expect(extractSummary.skipped, 2);
        expect(extractSummary.failed, 0);
        expect(io.writeLog.single.path, '/music/a.flac');
        expect(io.writeLog.single.target, LyricSaveTarget.sidecar);

        io.writeLog.clear();
        final embedSummary = await provider.batchTransferLyrics(
          LyricTransferDirection.sidecarToEmbedded,
        );
        expect(embedSummary.transferred, 1);
        expect(embedSummary.skipped, 1);
        expect(embedSummary.failed, 1);
        expect(io.writeLog.single.path, '/music/c.flac');
        expect(io.writeLog.single.target, LyricSaveTarget.embedded);
        final itemB = provider.items.firstWhere(
          (i) => i.filePath == '/music/b.flac',
        );
        expect(itemB.errorMessage, AppConstants.errorLyricDecodingWarning);
      },
    );

    test(
      'setSidecarDirectory during busy task defers rescan until task finishes',
      () async {
        final gate = Completer<void>();
        final track = const LyricTaskItem(
          filePath: '/music/song.flac',
          fileName: 'song.flac',
          title: 'Song',
          artists: ['Artist'],
          album: 'Album',
        );
        final io = _makeDeferredIo(
          tracks: {'/music/song.flac': track},
          writeGate: gate,
        );
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        addTearDown(provider.dispose);

        await provider.addFiles(const ['/music/song.flac']);
        final initialInspects = io.inspectCalls;
        final saveFuture = provider.saveRawLyricsToItem(
          '/music/song.flac',
          '[00:01.00]Busy',
        );
        await Future<void>.delayed(Duration.zero);
        expect(provider.isBusy, isTrue);

        provider.setSidecarDirectory('/custom/lrc');
        expect(io.inspectCalls, initialInspects);

        gate.complete();
        await saveFuture;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(io.inspectCalls, greaterThan(initialInspects));
        expect(provider.items.single.sidecarPath, '/custom/lrc/song.lrc');
      },
    );

    test(
      'saveRawLyricsToItem returns false when disposed during pending write',
      () async {
        final gate = Completer<void>();
        const track = LyricTaskItem(
          filePath: '/music/song.flac',
          fileName: 'song.flac',
          title: 'Song',
          artists: ['Artist'],
          album: 'Album',
        );
        final io = _makeDeferredIo(
          tracks: {'/music/song.flac': track},
          writeGate: gate,
        );
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );

        await provider.addFiles(const ['/music/song.flac']);
        final saveFuture = provider.saveRawLyricsToItem(
          '/music/song.flac',
          '[00:01.00]Disposed',
        );
        await Future<void>.delayed(Duration.zero);
        expect(provider.isBusy, isTrue);

        provider.dispose();
        gate.complete();

        expect(await saveFuture, isFalse);
      },
    );

    test(
      'batchTransferLyrics converts embedded YRC into standard LRC instead of writing raw YRC',
      () async {
        final track = const LyricTaskItem(
          filePath: '/music/yrc.flac',
          fileName: 'yrc.flac',
          title: 'YRC Song',
          artists: ['Artist'],
          album: 'Album',
          hasEmbeddedLyric: true,
          localSyncType: LyricSyncType.verbatim,
        );
        final io = FakeLyricsIoService(
          {'/music/yrc.flac': track},
          const {
            '/music/yrc.flac': LocalLyricInspection(
              syncType: LyricSyncType.verbatim,
              hasEmbeddedLyric: true,
              rawText: '[1000,2000](1000,1000,0)Hel(2000,1000,0)lo',
              embeddedText: '[1000,2000](1000,1000,0)Hel(2000,1000,0)lo',
            ),
          },
        );
        final provider = LyricsProvider(
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        addTearDown(provider.dispose);

        await provider.addFiles(const ['/music/yrc.flac']);
        final summary = await provider.batchTransferLyrics(
          LyricTransferDirection.embeddedToSidecar,
        );
        expect(summary.transferred, 1);
        final written = io.writtenTexts['/music/yrc.flac'];
        expect(written, isNotNull);
        expect(written, contains('[00:01.00]'));
        expect(written, isNot(contains('[1000,2000]')));
      },
    );
  });

  test(
    'LyricsProvider.setSidecarDirectory rescans local status including decoding warning and cancels stale rescan on save',
    () async {
      final slowInspect = Completer<LocalLyricInspection>();
      var inspectCalls = 0;
      final io =
          FakeLyricsIoService({
              '/music/a.flac': const LyricTaskItem(
                filePath: '/music/a.flac',
                fileName: 'a.flac',
                title: 'Song A',
                localSyncType: LyricSyncType.none,
              ),
            })
            ..onInspect = (_, sidecarDir) {
              inspectCalls++;
              if (sidecarDir == '/custom/dir') {
                return Future.value(
                  const LocalLyricInspection(
                    syncType: LyricSyncType.line,
                    hasEmbeddedLyric: false,
                    sidecarPath: '/custom/dir/a.lrc',
                    rawText: '[00:01.00]From custom dir',
                    hasDecodingWarning: true,
                  ),
                );
              }
              return slowInspect.future;
            };
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
      );
      addTearDown(provider.dispose);
      await provider.addFiles(['/music/a.flac']);

      provider.setSidecarDirectory('/custom/dir');
      await Future<void>.delayed(Duration.zero);
      expect(inspectCalls, 1);
      expect(provider.items.single.sidecarPath, '/custom/dir/a.lrc');
      expect(provider.items.single.hasDecodingWarning, isTrue);

      // Start a slow rescan, then save newer lyrics before it finishes.
      provider.setSidecarDirectory('/slow/dir');
      final saved = await provider.saveRawLyricsToItem(
        '/music/a.flac',
        '[00:01.00]Fresh saved lyrics',
        saveTarget: LyricSaveTarget.embedded,
      );
      expect(saved, isTrue);

      // Completing the stale rescan must NOT overwrite the freshly saved item.
      slowInspect.complete(
        const LocalLyricInspection(
          syncType: LyricSyncType.none,
          hasEmbeddedLyric: false,
          hasDecodingWarning: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(provider.items.single.hasEmbeddedLyric, isTrue);
      expect(provider.items.single.hasDecodingWarning, isFalse);
      expect(
        provider.items.single.existingLyricsText,
        '[00:01.00]Fresh saved lyrics',
      );
    },
  );

  test(
    'formatRawLyricsText and shiftRawLyricsText preserve local translation/romanization regardless of global settings',
    () {
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: FakeLyricsIoService(const {}),
      );
      addTearDown(provider.dispose);

      // Turn off all global auxiliary tracks and set global layout to none & format to TTML.
      provider.setOutputFormat(LyricOutputFormat.ttml);
      provider.setTranslationLayout(LyricTranslationLayout.none);
      provider.setTrackOrder(const [LyricTrackType.original]);
      provider.setIncludeMetadataHeaders(true);

      const raw = '[00:01.00]明日\n[00:01.00]明天\n[00:01.00]ashita';

      expect(
        provider.detectPreferredOutputFormat(raw),
        LyricOutputFormat.lineLrc,
      );
      expect(
        provider.detectPreferredTranslationLayout(raw),
        LyricTranslationLayout.sameTimestamp,
      );

      final shifted = provider.shiftRawLyricsText(raw, 500);
      expect(shifted, '[00:01.50]明日\n[00:01.50]明天\n[00:01.50]ashita');

      final slashConverted = provider.formatRawLyricsText(
        raw,
        outputFormat: LyricOutputFormat.lineLrc,
        translationLayout: LyricTranslationLayout.slashInline,
      );
      expect(slashConverted, '[00:01.00]明日 / 明天 / ashita');

      final ttmlConverted = provider.formatRawLyricsText(
        raw,
        outputFormat: LyricOutputFormat.ttml,
        translationLayout: LyricTranslationLayout.none,
      );
      expect(
        ttmlConverted,
        contains('<span ttm:role="x-translation">明天</span>'),
      );
      expect(ttmlConverted, contains('<span ttm:role="x-roman">ashita</span>'));
    },
  );

  test(
    'shiftLocalLyricsText and formatLocalLyricsText keep existing partial metadata headers without injecting extra tags',
    () {
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: FakeLyricsIoService(const {}),
      );
      addTearDown(provider.dispose);

      const raw = '[ti:Only Title]\n[00:01.00]Hello\n[00:01.00]你好';

      final shifted = provider.shiftLocalLyricsText(
        raw,
        200,
        outputFormat: LyricOutputFormat.lineLrc,
        translationLayout: LyricTranslationLayout.none,
      );
      expect(shifted.translationLayout, LyricTranslationLayout.sameTimestamp);
      expect(shifted.text, '[ti:Only Title]\n[00:01.20]Hello\n[00:01.20]你好');

      final formatted = provider.formatLocalLyricsText(
        raw,
        outputFormat: LyricOutputFormat.lineLrc,
        translationLayout: LyricTranslationLayout.slashInline,
      );
      expect(formatted.translationLayout, LyricTranslationLayout.slashInline);
      expect(formatted.text, '[ti:Only Title]\n[00:01.00]Hello / 你好');

      final ttml = provider.formatLocalLyricsText(
        raw,
        outputFormat: LyricOutputFormat.ttml,
        translationLayout: LyricTranslationLayout.sameTimestamp,
      );
      expect(ttml.text, contains('<ttm:title>Only Title</ttm:title>'));
      expect(ttml.text, isNot(contains('Generated by')));
      expect(ttml.text, isNot(contains('<ttm:desc>')));
    },
  );

  test(
    'local conversion preserves slashes in sameTimestamp, // romanization slot, offset, and TTML desc metadata',
    () {
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: FakeLyricsIoService(const {}),
      );
      addTearDown(provider.dispose);

      // 1. sameTimestamp auxiliary lines containing ` / ` must not be truncated.
      const sameTsWithSlashes =
          '[00:01.00]Hello\n[00:01.00]Say / hi\n[00:01.00]A / B';
      expect(
        provider.shiftLocalLyricsText(sameTsWithSlashes, 100).text,
        '[00:01.10]Hello\n[00:01.10]Say / hi\n[00:01.10]A / B',
      );
      final sameTsToTtml = provider.formatLocalLyricsText(
        sameTsWithSlashes,
        outputFormat: LyricOutputFormat.ttml,
        translationLayout: LyricTranslationLayout.sameTimestamp,
      );
      expect(
        sameTsToTtml.text,
        contains('<span ttm:role="x-translation">Say / hi</span>'),
      );
      expect(
        sameTsToTtml.text,
        contains('<span ttm:role="x-roman">A / B</span>'),
      );

      // 2. 3-track slashInline with `//` empty translation preserves romanization across offset & TTML.
      const romOnlySlash = '[00:01.00]明日 / // / ashita';
      expect(
        provider.shiftLocalLyricsText(romOnlySlash, 100).text,
        '[00:01.10]明日 / // / ashita',
      );
      final romTtml = provider.formatLocalLyricsText(
        romOnlySlash,
        outputFormat: LyricOutputFormat.ttml,
        translationLayout: LyricTranslationLayout.slashInline,
      );
      expect(romTtml.text, contains('<span ttm:role="x-roman">ashita</span>'));
      expect(romTtml.text, isNot(contains('x-translation')));
      expect(
        provider
            .formatLocalLyricsText(
              romTtml.text,
              outputFormat: LyricOutputFormat.lineLrc,
              translationLayout: LyricTranslationLayout.slashInline,
            )
            .text,
        romOnlySlash,
      );

      // 3. [offset:] and [ar:]/[al:]/[by:] survive LRC -> TTML -> LRC round-trip.
      const withMetaAndOffset =
          '[ar:Singer]\n[al:Record]\n[by:Maker]\n[offset:300]\n[00:01.00]Hello';
      final metaTtml = provider.formatLocalLyricsText(
        withMetaAndOffset,
        outputFormat: LyricOutputFormat.ttml,
        translationLayout: LyricTranslationLayout.none,
      );
      expect(
        metaTtml.text,
        contains(
          '<ttm:desc>Artist: Singer | Album: Record | Source: Maker | Offset: 300</ttm:desc>',
        ),
      );
      expect(metaTtml.text, contains('ttm:agent="v1"'));
      expect(metaTtml.text, isNot(contains('Generated by')));
      final metaBackToLrc = provider.formatLocalLyricsText(
        metaTtml.text,
        outputFormat: LyricOutputFormat.lineLrc,
        translationLayout: LyricTranslationLayout.none,
      );
      expect(metaBackToLrc.text, withMetaAndOffset);
    },
  );
}

FakeLyricsIoService _makeDeferredIo({
  required Map<String, LyricTaskItem> tracks,
  required Completer<void> writeGate,
}) {
  final io = FakeLyricsIoService(tracks);
  io.onInspect = (_, sidecarDirectory) async {
    if (sidecarDirectory == '/custom/lrc') {
      return const LocalLyricInspection(
        syncType: LyricSyncType.line,
        hasEmbeddedLyric: false,
        sidecarPath: '/custom/lrc/song.lrc',
        rawText: '[00:01.00]Deferred',
        sidecarText: '[00:01.00]Deferred',
      );
    }
    return const LocalLyricInspection(
      syncType: LyricSyncType.none,
      hasEmbeddedLyric: false,
    );
  };
  io.onWrite =
      ({
        required audioFilePath,
        required formattedText,
        required saveTarget,
        required outputFormat,
        sidecarDirectory,
      }) async {
        await writeGate.future;
        return saveTarget == LyricSaveTarget.embedded
            ? null
            : io.resolveSidecarPath(
                audioFilePath,
                outputFormat,
                sidecarDirectory: sidecarDirectory,
              );
      };
  return io;
}
