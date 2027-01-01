import 'package:bragimint/widgets/lyrics/lyrics_bottom_panel.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/models/lyric_document.dart';
import 'package:bragimint/models/lyric_task_item.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/screens/lyrics_page.dart';
import 'package:bragimint/services/lyrics/lyrics_io_service.dart';
import 'package:bragimint/services/lyrics/lyrics_repository.dart';
import 'package:bragimint/services/lyrics/lyrics_source.dart';
import 'package:bragimint/widgets/common/app_menu_selector.dart';
import 'package:bragimint/widgets/common/smart_menu_anchor.dart';
import 'package:bragimint/widgets/lyrics/lyrics_editor_dialog.dart';
import 'package:bragimint/widgets/lyrics/lyrics_search_dialog.dart';

import '../support/lyrics_fakes.dart';

StubLyricsSource _defaultTestLyricsSource() => StubLyricsSource(
  candidates: const [
    LyricCandidate(
      sourceId: LyricSourceId.netease,
      id: '186016',
      title: '晴天',
      artists: ['周杰伦'],
      durationMs: 269000,
      hasVerbatimHint: true,
    ),
  ],
  documents: const {
    '186016': LyricDocument(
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
    ),
  },
);

void main() {
  testWidgets(
    'LyricsPage renders empty state, track badges, and manual search dialog',
    (tester) async {
      final io = FakeLyricsIoService({
        '/music/sunny.flac': const LyricTaskItem(
          filePath: '/music/sunny.flac',
          fileName: 'sunny.flac',
          title: '晴天',
          artists: ['周杰伦'],
          album: '叶惠美',
          durationMs: 269000,
          localSyncType: LyricSyncType.line,
          hasEmbeddedLyric: true,
        ),
      });
      final source = _defaultTestLyricsSource();
      final lyricsProvider = LyricsProvider(
        repository: LyricsRepository(sources: [source]),
        ioService: io,
      );
      addTearDown(lyricsProvider.dispose);
      final audioProvider = AudioProvider();
      addTearDown(audioProvider.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: audioProvider),
            ChangeNotifierProvider.value(value: lyricsProvider),
          ],
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: LyricsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Empty state shown initially.
      expect(find.text('拖入或添加音频文件以检查或获取歌词'), findsOneWidget);

      // Add a track and verify status badges.
      await lyricsProvider.addFiles(['/music/sunny.flac']);
      await tester.pumpAndSettle();

      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('行级'), findsOneWidget);
      expect(find.text('内嵌'), findsOneWidget);
      expect(find.text('共 1 首曲目'), findsOneWidget);

      // Open manual search dialog, preview formatted verbatim lyrics, and apply.
      await tester.tap(find.byTooltip('手动搜词'));
      await tester.pumpAndSettle();

      const expectedOutput =
          '[ti:晴天]\n[ar:周杰伦]\n[al:叶惠美]\n[by:NetEase Cloud Music]\n'
          '[re:${AppConstants.appName}]\n[ve:${AppConstants.appVersion}]\n'
          '[00:01.00]故事的[00:01.50]小黄花[00:02.00]';
      expect(find.text('手动匹配歌词'), findsOneWidget);
      expect(find.text(expectedOutput), findsOneWidget);
      expect(source.capturedQueries, hasLength(1));
      expect(source.capturedQueries.single.title, '晴天');
      expect(source.capturedQueries.single.artists, ['周杰伦']);
      expect(source.capturedQueries.single.album, '叶惠美');

      await tester.tap(find.text('应用并保存'));
      await tester.pumpAndSettle();

      expect(io.writtenTexts['/music/sunny.flac'], expectedOutput);
      expect(find.text('逐字'), findsOneWidget);
      expect(find.text('已保存'), findsOneWidget);
      expect(find.text('已保存歌词：晴天'), findsOneWidget);
    },
  );

  testWidgets(
    'LyricsEditorDialog preserves TTML on offset and keeps drafts across source switches',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const ttmlText =
          '<tt xmlns="http://www.w3.org/ns/ttml"><body><div>'
          '<p begin="00:01.000" end="00:02.000">'
          '<span begin="00:01.000" end="00:02.000">Hello</span>'
          '</p></div></body></tt>';
      final io = FakeLyricsIoService(
        {
          '/music/dual.flac': const LyricTaskItem(
            filePath: '/music/dual.flac',
            fileName: 'dual.flac',
            title: 'Dual',
            artists: ['Artist'],
            localSyncType: LyricSyncType.verbatim,
            hasEmbeddedLyric: true,
            sidecarPath: '/music/dual.ttml',
            existingLyricsText: ttmlText,
          ),
        },
        {
          '/music/dual.flac': const LocalLyricInspection(
            syncType: LyricSyncType.verbatim,
            hasEmbeddedLyric: true,
            sidecarPath: '/music/dual.ttml',
            rawText: ttmlText,
            embeddedText: '[00:01.00]Embedded line',
            sidecarText: ttmlText,
          ),
        },
      );
      final audioProvider = AudioProvider();
      final lyricsProvider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
      );
      addTearDown(audioProvider.dispose);
      addTearDown(lyricsProvider.dispose);

      await lyricsProvider.addFiles(['/music/dual.flac']);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: audioProvider),
            ChangeNotifierProvider.value(value: lyricsProvider),
          ],
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: LyricsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('查看 / 编辑本地歌词'));
      await tester.pumpAndSettle();

      // Sidecar TTML is selected initially because verbatim > line.
      await tester.tap(find.text('+100 ms'));
      await tester.pumpAndSettle();

      // Switch to embedded, edit, then switch back to sidecar: draft preserved!
      final dialogFinder = find.byType(Dialog);
      final sidecarSegment = find
          .descendant(of: dialogFinder, matching: find.text('外挂文件'))
          .first;
      await tester.tap(
        find.descendant(of: dialogFinder, matching: find.text('内嵌歌词')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find
            .descendant(of: dialogFinder, matching: find.byType(TextField))
            .last,
        '[00:01.00]Edited embedded',
      );
      await tester.tap(sidecarSegment);
      await tester.pumpAndSettle();
      // Shifted TTML draft should still be in place (00:01.100, TTML preserved).
      expect(
        (tester
                .widget<TextField>(
                  find
                      .descendant(
                        of: dialogFinder,
                        matching: find.byType(TextField),
                      )
                      .last,
                )
                .controller!
                .text)
            .contains('begin="00:01.100"'),
        isTrue,
      );

      // Switch back to embedded and verify edited embedded draft wasn't lost.
      await tester.tap(
        find.descendant(of: dialogFinder, matching: find.text('内嵌歌词')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find
                  .descendant(
                    of: dialogFinder,
                    matching: find.byType(TextField),
                  )
                  .last,
            )
            .controller!
            .text,
        '[00:01.00]Edited embedded',
      );

      // Switch back to TTML sidecar and save: format stays TTML and target is sidecar.
      await tester.tap(sidecarSegment);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存（外挂文件）'));
      await tester.pumpAndSettle();

      expect(io.writtenTexts['/music/dual.flac'], contains('<tt'));
      expect(
        io.writtenTexts['/music/dual.flac'],
        contains('begin="00:01.100"'),
      );
      expect(io.writeLog.single.format, LyricOutputFormat.ttml);
      expect(io.writeLog.single.target, LyricSaveTarget.sidecar);
      expect(find.text('已保存歌词：Dual'), findsOneWidget);
    },
  );

  testWidgets(
    'Lyrics UI uses M3 MenuAnchor selectors, defers search past dialog open frame, and constrains offset input',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final source = _defaultTestLyricsSource();
      final io = FakeLyricsIoService(
        {
          '/music/track.flac': const LyricTaskItem(
            filePath: '/music/track.flac',
            fileName: 'track.flac',
            title: 'Track',
            artists: ['Artist'],
            localSyncType: LyricSyncType.line,
            hasEmbeddedLyric: true,
            existingLyricsText: '[00:01.00]Line',
          ),
        },
        {
          '/music/track.flac': const LocalLyricInspection(
            syncType: LyricSyncType.line,
            hasEmbeddedLyric: true,
            rawText: '[00:01.00]Line',
            embeddedText: '[00:01.00]Line',
          ),
        },
      );
      final audioProvider = AudioProvider();
      final lyricsProvider = LyricsProvider(
        repository: LyricsRepository(sources: [source]),
        ioService: io,
      );
      addTearDown(audioProvider.dispose);
      addTearDown(lyricsProvider.dispose);

      await lyricsProvider.addFiles(['/music/track.flac']);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: audioProvider),
            ChangeNotifierProvider.value(value: lyricsProvider),
          ],
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: LyricsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Transfer menu uses SmartMenuAnchor.
      final transferMenuFinder = find.ancestor(
        of: find.byIcon(Icons.swap_horiz),
        matching: find.byType(SmartMenuAnchor),
      );
      expect(transferMenuFinder, findsOneWidget);

      // Opening manual search shows loading immediately and does not execute
      // search synchronously on the opening transition's first frame.
      await tester.tap(find.byTooltip('手动搜词'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(source.capturedQueries, isEmpty);

      await tester.pumpAndSettle();
      expect(source.capturedQueries, hasLength(1));

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // Open local lyrics editor: M3 AppMenuSelector present.
      await tester.tap(find.byTooltip('查看 / 编辑本地歌词'));
      await tester.pumpAndSettle();
      final dialogFinder = find.byType(Dialog);
      expect(
        find.descendant(
          of: dialogFinder,
          matching: find.byType(AppMenuSelector<LyricOutputFormat>),
        ),
        findsOneWidget,
      );

      // Custom offset field enforces signed bounded integer + persistent ms suffix.
      final offsetFieldFinder = find
          .descendant(of: dialogFinder, matching: find.byType(TextField))
          .first;
      final offsetWidget = tester.widget<TextField>(offsetFieldFinder);
      expect(offsetWidget.decoration?.suffixText, 'ms');

      await tester.enterText(offsetFieldFinder, 'abc');
      expect(offsetWidget.controller!.text, '');

      await tester.enterText(offsetFieldFinder, '600001');
      expect(offsetWidget.controller!.text, '');

      await tester.enterText(offsetFieldFinder, '-9223372036854775808');
      expect(offsetWidget.controller!.text, '');

      await tester.enterText(offsetFieldFinder, '0000000100');
      expect(offsetWidget.controller!.text, '');

      await tester.enterText(offsetFieldFinder, '-250');
      expect(offsetWidget.controller!.text, '-250');

      // Even when global outputFormat is TTML, shifting LRC must preserve LRC.
      lyricsProvider.setOutputFormat(LyricOutputFormat.ttml);
      await tester.tap(find.text('应用偏移'));
      await tester.pumpAndSettle();
      final bodyField = tester.widget<TextField>(
        find
            .descendant(of: dialogFinder, matching: find.byType(TextField))
            .last,
      );
      expect(bodyField.controller!.text, contains('[00:00.75]Line'));
      expect(bodyField.controller!.text, isNot(contains('<tt')));
    },
  );

  testWidgets(
    'LyricsSearchDialog downloads formatted lyric file via Save As callback without closing dialog',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const item = LyricTaskItem(
        filePath: '/music/Jay/sunny.flac',
        fileName: 'sunny.flac',
        title: '晴天',
        artists: ['周杰伦'],
        album: '叶惠美',
      );
      final source = _defaultTestLyricsSource();
      final lyricsProvider = LyricsProvider(
        repository: LyricsRepository(sources: [source]),
        ioService: FakeLyricsIoService({item.filePath: item}),
      );
      addTearDown(lyricsProvider.dispose);
      lyricsProvider.setSidecarDirectory('/custom/lyrics');

      String? capturedFileName;
      String? capturedDir;
      String? capturedContent;
      List<String>? capturedExts;

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: lyricsProvider,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LyricsSearchDialog(
                item: item,
                saveTextFile:
                    ({
                      required String fileName,
                      required String content,
                      String? dialogTitle,
                      String? initialDirectory,
                      List<String>? allowedExtensions,
                    }) async {
                      capturedFileName = fileName;
                      capturedDir = initialDirectory;
                      capturedContent = content;
                      capturedExts = allowedExtensions;
                      return '/custom/lyrics/$fileName';
                    },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Duration is shown on its own detail line to tell candidates apart.
      expect(find.text('4:29'), findsOneWidget);

      await tester.tap(find.text('下载文件'));
      await tester.pumpAndSettle();

      expect(capturedFileName, 'sunny.lrc');
      expect(capturedDir, '/custom/lyrics');
      expect(capturedExts, ['lrc']);
      expect(capturedContent, contains('[00:01.00]故事的[00:01.50]小黄花[00:02.00]'));
      expect(find.text('已保存歌词文件：sunny.lrc'), findsOneWidget);
      expect(find.byType(LyricsSearchDialog), findsOneWidget);
    },
  );

  testWidgets(
    'LyricsEditorDialog keeps dialog open and switches to remaining dirty carrier when both carriers were edited',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final io = FakeLyricsIoService(
        {
          '/music/dual2.flac': const LyricTaskItem(
            filePath: '/music/dual2.flac',
            fileName: 'dual2.flac',
            title: 'Dual2',
            artists: ['Artist'],
            localSyncType: LyricSyncType.line,
            hasEmbeddedLyric: true,
            sidecarPath: '/music/dual2.lrc',
            existingLyricsText: '[00:01.00]Embedded orig',
          ),
        },
        {
          '/music/dual2.flac': const LocalLyricInspection(
            syncType: LyricSyncType.line,
            hasEmbeddedLyric: true,
            sidecarPath: '/music/dual2.lrc',
            rawText: '[00:01.00]Embedded orig',
            embeddedText: '[00:01.00]Embedded orig',
            sidecarText: '[00:01.00]Sidecar orig',
          ),
        },
      );
      final lyricsProvider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
      );
      addTearDown(lyricsProvider.dispose);
      await lyricsProvider.addFiles(['/music/dual2.flac']);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: lyricsProvider,
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: LyricsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('查看 / 编辑本地歌词'));
      await tester.pumpAndSettle();

      final dialogFinder = find.byType(Dialog);
      final editorField = find
          .descendant(of: dialogFinder, matching: find.byType(TextField))
          .last;

      // Edit embedded carrier.
      await tester.enterText(editorField, '[00:01.00]Embedded edited');
      await tester.pump();

      // Switch to sidecar and edit it too.
      await tester.tap(
        find.descendant(of: dialogFinder, matching: find.text('外挂文件')).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(editorField, '[00:02.00]Sidecar edited');
      await tester.pump();

      // Save sidecar: dialog must NOT close and must switch to dirty embedded tab.
      await tester.tap(find.text('保存（外挂文件）'));
      await tester.pumpAndSettle();

      expect(io.writeLog, hasLength(1));
      expect(io.writeLog.first.target, LyricSaveTarget.sidecar);
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        tester.widget<TextField>(editorField).controller!.text,
        '[00:01.00]Embedded edited',
      );
      expect(find.text('保存（内嵌标签）'), findsOneWidget);

      // Save embedded carrier: now both carriers are clean and dialog closes.
      await tester.tap(find.text('保存（内嵌标签）'));
      await tester.pumpAndSettle();

      expect(io.writeLog, hasLength(2));
      expect(io.writeLog.last.target, LyricSaveTarget.embedded);
      expect(io.writtenTexts['/music/dual2.flac'], '[00:01.00]Embedded edited');
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets(
    'LyricsEditorDialog stays read-only on inspect failure and recovers on Retry',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var failInspect = true;
      final io = _FlakyInspectLyricsIoService(
        shouldFail: () => failInspect,
        inspection: const LocalLyricInspection(
          syncType: LyricSyncType.line,
          hasEmbeddedLyric: true,
          rawText: '[00:01.00]Recovered',
          embeddedText: '[00:01.00]Recovered',
        ),
      );
      final lyricsProvider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
      );
      addTearDown(lyricsProvider.dispose);
      await lyricsProvider.addFiles(['/music/flaky.flac']);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: lyricsProvider,
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: LyricsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('View / edit local lyrics'));
      await tester.pumpAndSettle();

      // Failed load: shows Retry button, no editable TextField, Save disabled.
      expect(find.text('Retry'), findsOneWidget);
      final saveButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save (Embedded tag)'),
      );
      expect(saveButton.onPressed, isNull);

      // Retry succeeds and populates the editor.
      failInspect = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
      expect(find.text('[00:01.00]Recovered'), findsOneWidget);
    },
  );

  testWidgets(
    'LyricsEditorDialog guards import re-entrancy while file picker is pending',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var pickCalls = 0;
      final pickCompleter = Completer<List<String>>();
      final io = FakeLyricsIoService(const {}, const {
        '/music/import_guard.flac': LocalLyricInspection(
          syncType: LyricSyncType.line,
          hasEmbeddedLyric: true,
          rawText: '[00:01.00]Hello',
          embeddedText: '[00:01.00]Hello',
        ),
      });
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
        pickFiles: ({List<String>? allowedExtensions}) {
          pickCalls++;
          return pickCompleter.future;
        },
      );
      addTearDown(provider.dispose);
      await provider.addFiles(['/music/import_guard.flac']);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LyricsEditorDialog(item: provider.items.first),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Import file'));
      await tester.pump();
      expect(pickCalls, 1);

      final importButton = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('Import file'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(importButton.onPressed, isNull);

      pickCompleter.complete(const []);
      await tester.pumpAndSettle();

      final restoredButton = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('Import file'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(restoredButton.onPressed, isNotNull);
    },
  );

  testWidgets(
    'LyricsEditorDialog shows error snackbar when saveRawLyricsToItem returns false',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final io = FakeLyricsIoService(const {}, const {
        '/music/orphan_editor.flac': LocalLyricInspection(
          syncType: LyricSyncType.line,
          hasEmbeddedLyric: true,
          rawText: '[00:01.00]Hello',
          embeddedText: '[00:01.00]Hello',
        ),
      });
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
      );
      addTearDown(provider.dispose);
      const orphanItem = LyricTaskItem(
        filePath: '/music/orphan_editor.flac',
        fileName: 'orphan_editor.flac',
        title: 'Orphan',
        artists: ['Artist'],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: LyricsEditorDialog(item: orphanItem)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.widgetWithText(FilledButton, 'Save (Embedded tag)'),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LyricsEditorDialog), findsOneWidget);
      expect(
        find.text('Operation failed. Check logs for details.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'LyricsEditorDialog guards unsaved edits on Esc, allows revert-to-clean, and honors Keep vs Discard',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final io =
          FakeLyricsIoService({
              '/music/a.flac': const LyricTaskItem(
                filePath: '/music/a.flac',
                fileName: 'a.flac',
                title: 'Song A',
                artists: ['Artist A'],
                localSyncType: LyricSyncType.line,
                hasEmbeddedLyric: true,
              ),
            })
            ..onInspect = (_, _) async => const LocalLyricInspection(
              syncType: LyricSyncType.line,
              hasEmbeddedLyric: true,
              rawText: '[00:01.00]Initial line',
              embeddedText: '[00:01.00]Initial line',
            );
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
      );
      addTearDown(provider.dispose);
      await provider.addFiles(['/music/a.flac']);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) =>
                          LyricsEditorDialog(item: provider.items.single),
                    );
                  },
                  child: const Text('Open Editor'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Editor'));
      await tester.pumpAndSettle();

      // Edit existing line (sync type & hasContent stay unchanged).
      final editorField = find
          .descendant(of: find.byType(Dialog), matching: find.byType(TextField))
          .last;
      await tester.enterText(editorField, '[00:01.00]Modified line');
      await tester.pump();

      // Pressing Esc must open discard confirmation instead of closing directly.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);

      // Keep editing returns to the editor with edits intact.
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(find.byType(LyricsEditorDialog), findsOneWidget);

      // Reverting text back to initial value allows clean close without prompt.
      await tester.enterText(editorField, '[00:01.00]Initial line');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsNothing);
      expect(find.byType(LyricsEditorDialog), findsNothing);
    },
  );

  testWidgets(
    'LyricsSearchDialog prompts on Esc after keyword edit and closes on Discard',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final provider = LyricsProvider(
        repository: LyricsRepository(
          sources: [
            StubLyricsSource(
              candidates: const [
                LyricCandidate(
                  sourceId: LyricSourceId.netease,
                  id: '1',
                  title: 'Song A',
                  artists: ['Artist A'],
                ),
              ],
              documents: const {
                '1': LyricDocument(
                  lines: [LyricLine(startMs: 1000, originalText: 'Hello')],
                ),
              },
            ),
          ],
        ),
        ioService:
            FakeLyricsIoService({
                '/music/a.flac': const LyricTaskItem(
                  filePath: '/music/a.flac',
                  fileName: 'a.flac',
                  title: 'Song A',
                  artists: ['Artist A'],
                ),
              })
              ..onInspect = (_, _) async => const LocalLyricInspection(
                syncType: LyricSyncType.none,
                hasEmbeddedLyric: false,
              ),
      );
      addTearDown(provider.dispose);
      await provider.addFiles(['/music/a.flac']);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) =>
                          LyricsSearchDialog(item: provider.items.single),
                    );
                  },
                  child: const Text('Open Search'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Custom Query');
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);

      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(find.byType(LyricsSearchDialog), findsNothing);
    },
  );

  testWidgets(
    'LyricsProvider preserves list on empty replace and LyricsBottomPanel shows filtered count summary',
    (WidgetTester tester) async {
      final provider = LyricsProvider(
        ioService: FakeLyricsIoService(),
        repository: LyricsRepository(sources: const []),
      );
      await provider.addFiles(const ['C:/music/song1.flac']);
      expect(provider.totalFilesCount, 1);

      // Empty replace must NOT wipe existing tracks.
      await provider.addFiles(const [], replace: true);
      expect(provider.totalFilesCount, 1);

      provider.setFilter(LyricItemFilter.saved);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: _wrapLyricsApp(const LyricsBottomPanel()),
        ),
      );
      expect(find.text('Showing 0 / 1 tracks (matches all)'), findsOneWidget);
    },
  );

  testWidgets(
    'LyricsSearchDialog blocks empty manual search instead of silently falling back',
    (WidgetTester tester) async {
      final spySource = StubLyricsSource();
      final provider = LyricsProvider(
        ioService: FakeLyricsIoService(),
        repository: LyricsRepository(sources: [spySource]),
      );
      const item = LyricTaskItem(
        filePath: 'C:/music/track.flac',
        fileName: 'track.flac',
        title: 'Initial Song',
        artists: ['Artist A'],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: _wrapLyricsApp(const LyricsSearchDialog(item: item)),
        ),
      );
      await tester.pumpAndSettle();
      final callsAfterOpen = spySource.searchAttempts;
      expect(callsAfterOpen, greaterThanOrEqualTo(1));

      // Clear keyword: search button disables, Enter shows validation hint and does not search.
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();

      final searchButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Search'),
      );
      expect(searchButton.onPressed, isNull);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('Enter a search keyword'), findsOneWidget);
      expect(spySource.searchAttempts, callsAfterOpen);
    },
  );

  testWidgets(
    'LyricsSearchDialog shows error snackbar when applyDocumentToItem returns false',
    (WidgetTester tester) async {
      const candidate = LyricCandidate(
        sourceId: LyricSourceId.netease,
        id: 'c1',
        title: 'Initial Song',
        artists: ['Artist A'],
      );
      const doc = LyricDocument(
        lines: [LyricLine(startMs: 1000, originalText: 'Line 1')],
      );
      final spySource = StubLyricsSource(
        candidates: const [candidate],
        documents: const {'c1': doc},
      );
      final provider = LyricsProvider(
        ioService: FakeLyricsIoService(),
        repository: LyricsRepository(sources: [spySource]),
      );
      addTearDown(provider.dispose);
      // Item is NOT in provider.items, so applyDocumentToItem returns false.
      const item = LyricTaskItem(
        filePath: 'C:/music/orphan.flac',
        fileName: 'orphan.flac',
        title: 'Initial Song',
        artists: ['Artist A'],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: _wrapLyricsApp(const LyricsSearchDialog(item: item)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Apply & Save'));
      await tester.pumpAndSettle();

      expect(find.byType(LyricsSearchDialog), findsOneWidget);
      expect(
        find.text('Operation failed. Check logs for details.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'LyricsEditorDialog auto-detects format/layout, converts immediately, disables layout under TTML, and preserves tracks regardless of global settings',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const bilingualVerbatim =
          '[00:01.00]明[00:01.50]日[00:02.00]\n'
          '[00:01.00]明天\n'
          '[00:01.00]ashita';

      final io = FakeLyricsIoService(
        {
          '/music/bilingual.flac': const LyricTaskItem(
            filePath: '/music/bilingual.flac',
            fileName: 'bilingual.flac',
            title: 'Ashita',
            artists: ['Aimer'],
            localSyncType: LyricSyncType.verbatim,
            hasEmbeddedLyric: true,
            existingLyricsText: bilingualVerbatim,
          ),
        },
        {
          '/music/bilingual.flac': const LocalLyricInspection(
            syncType: LyricSyncType.verbatim,
            hasEmbeddedLyric: true,
            rawText: bilingualVerbatim,
            embeddedText: bilingualVerbatim,
          ),
        },
      );
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
      );
      addTearDown(provider.dispose);

      // Global settings set to opposite values to verify strict separation.
      provider.setOutputFormat(LyricOutputFormat.ttml);
      provider.setTranslationLayout(LyricTranslationLayout.none);
      provider.setTrackOrder(const [LyricTrackType.original]);
      await provider.addFiles(['/music/bilingual.flac']);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LyricsEditorDialog(item: provider.items.single),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Legacy Format / Convert button is removed and no shortcut hints appear.
      expect(find.text('格式化 / 转换'), findsNothing);
      expect(find.textContaining('Ctrl+Z'), findsNothing);
      expect(find.textContaining('Ctrl+Y'), findsNothing);

      // Format and translation layout selectors auto-detected local lyrics.
      final formatSelector = tester.widget<AppMenuSelector<LyricOutputFormat>>(
        find.byType(AppMenuSelector<LyricOutputFormat>),
      );
      final layoutSelector = tester
          .widget<AppMenuSelector<LyricTranslationLayout>>(
            find.byType(AppMenuSelector<LyricTranslationLayout>),
          );
      expect(formatSelector.value, LyricOutputFormat.verbatimLrc);
      expect(layoutSelector.value, LyricTranslationLayout.sameTimestamp);
      expect(layoutSelector.enabled, isTrue);

      final editorField = find.byType(TextField).last;

      // Selecting translation layout converts immediately while preserving tracks.
      await tester.tap(find.byType(AppMenuSelector<LyricTranslationLayout>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同行 / 分隔').last);
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(editorField).controller!.text,
        '[00:01.00]明[00:01.50]日[00:02.00] / 明天 / ashita',
      );

      // Switching format to TTML converts immediately and disables layout selector.
      await tester.tap(find.byType(AppMenuSelector<LyricOutputFormat>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TTML').last);
      await tester.pumpAndSettle();

      final ttmlText = tester.widget<TextField>(editorField).controller!.text;
      expect(ttmlText, contains('<tt'));
      expect(ttmlText, contains('<span ttm:role="x-translation">明天</span>'));
      expect(ttmlText, contains('<span ttm:role="x-roman">ashita</span>'));
      expect(
        tester
            .widget<AppMenuSelector<LyricTranslationLayout>>(
              find.byType(AppMenuSelector<LyricTranslationLayout>),
            )
            .enabled,
        isFalse,
      );

      // Switching format actively from TTML back to verbatim LRC re-enables layout selector.
      await tester.tap(find.byType(AppMenuSelector<LyricOutputFormat>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('方括号逐字 LRC').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(editorField).controller!.text,
        '[00:01.00]明[00:01.50]日[00:02.00] / 明天 / ashita',
      );
      expect(
        tester
            .widget<AppMenuSelector<LyricTranslationLayout>>(
              find.byType(AppMenuSelector<LyricTranslationLayout>),
            )
            .enabled,
        isTrue,
      );

      // Undo twice reverts verbatim LRC -> TTML -> slashInline verbatim LRC.
      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(editorField).controller!.text,
        contains('<tt'),
      );
      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(editorField).controller!.text,
        '[00:01.00]明[00:01.50]日[00:02.00] / 明天 / ashita',
      );
      expect(
        tester
            .widget<AppMenuSelector<LyricTranslationLayout>>(
              find.byType(AppMenuSelector<LyricTranslationLayout>),
            )
            .enabled,
        isTrue,
      );
    },
  );

  testWidgets(
    'LyricsEditorDialog maintains independent per-source undo/redo stacks and silent Ctrl+Z/Ctrl+Y across all edit operations',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final io =
          FakeLyricsIoService(
              {
                '/music/dual_hist.flac': const LyricTaskItem(
                  filePath: '/music/dual_hist.flac',
                  fileName: 'dual_hist.flac',
                  title: 'DualHist',
                  artists: ['Artist'],
                  localSyncType: LyricSyncType.line,
                  hasEmbeddedLyric: true,
                  sidecarPath: '/music/dual_hist.lrc',
                  existingLyricsText: '[00:01.00]Hello\n[00:01.00]你好',
                ),
              },
              {
                '/music/dual_hist.flac': const LocalLyricInspection(
                  syncType: LyricSyncType.line,
                  hasEmbeddedLyric: true,
                  sidecarPath: '/music/dual_hist.lrc',
                  rawText: '[00:01.00]Hello\n[00:01.00]你好',
                  embeddedText: '[00:01.00]Hello\n[00:01.00]你好',
                  sidecarText: '[00:02.00]Sidecar line',
                ),
              },
            )
            ..onReadLyricFile = (_) async =>
                (text: '[00:05.00]Imported / 导入译文', hasDecodingWarning: false);
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
        pickFiles: ({List<String>? allowedExtensions}) async => const [
          '/music/imported.lrc',
        ],
      );
      addTearDown(provider.dispose);
      await provider.addFiles(['/music/dual_hist.flac']);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LyricsEditorDialog(item: provider.items.single),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final editorField = find.byType(TextField).last;
      String currentText() =>
          tester.widget<TextField>(editorField).controller!.text;

      // 1. Offset on embedded.
      await tester.tap(find.text('+100 ms'));
      await tester.pumpAndSettle();
      expect(currentText(), '[00:01.10]Hello\n[00:01.10]你好');

      // 2. Translation layout conversion on embedded.
      await tester.tap(find.byType(AppMenuSelector<LyricTranslationLayout>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同行 / 分隔').last);
      await tester.pumpAndSettle();
      expect(currentText(), '[00:01.10]Hello / 你好');

      // 3. File import on embedded (also auto-detects lineLrc + slashInline).
      await tester.tap(find.text('导入文件'));
      await tester.pumpAndSettle();
      expect(currentText(), '[00:05.00]Imported / 导入译文');
      expect(
        tester
            .widget<AppMenuSelector<LyricOutputFormat>>(
              find.byType(AppMenuSelector<LyricOutputFormat>),
            )
            .value,
        LyricOutputFormat.lineLrc,
      );
      expect(
        tester
            .widget<AppMenuSelector<LyricTranslationLayout>>(
              find.byType(AppMenuSelector<LyricTranslationLayout>),
            )
            .value,
        LyricTranslationLayout.slashInline,
      );

      // Switch to sidecar: its history stack starts clean (cannot undo) and selectors auto-detect.
      await tester.tap(find.text('外挂文件'));
      await tester.pumpAndSettle();
      expect(currentText(), '[00:02.00]Sidecar line');
      expect(
        tester
            .widget<AppMenuSelector<LyricOutputFormat>>(
              find.byType(AppMenuSelector<LyricOutputFormat>),
            )
            .value,
        LyricOutputFormat.lineLrc,
      );
      expect(
        tester
            .widget<AppMenuSelector<LyricTranslationLayout>>(
              find.byType(AppMenuSelector<LyricTranslationLayout>),
            )
            .value,
        LyricTranslationLayout.none,
      );
      final undoButtonOnSidecar = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('上一步'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(undoButtonOnSidecar.onPressed, isNull);

      // Manual edit on sidecar, then silent Ctrl+Z / Ctrl+Y.
      await tester.enterText(editorField, '[00:02.00]Sidecar edited');
      await tester.pump();
      expect(currentText(), '[00:02.00]Sidecar edited');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(currentText(), '[00:02.00]Sidecar line');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyY);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyY);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(currentText(), '[00:02.00]Sidecar edited');

      // Switch back to embedded: embedded history stack is untouched!
      await tester.tap(find.text('内嵌歌词'));
      await tester.pumpAndSettle();
      expect(currentText(), '[00:05.00]Imported / 导入译文');

      // Undo import -> slashInline -> offset -> initial.
      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(currentText(), '[00:01.10]Hello / 你好');

      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(currentText(), '[00:01.10]Hello\n[00:01.10]你好');

      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(currentText(), '[00:01.00]Hello\n[00:01.00]你好');

      // Redo step via button.
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(currentText(), '[00:01.10]Hello\n[00:01.10]你好');
    },
  );

  testWidgets(
    'LyricsEditorDialog shortcuts avoid EditableText hijack, delegate offset focus, record IME commits, guard plain text TTML, and sync dirty state on undo/save',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final io = FakeLyricsIoService(
        {
          '/music/edge.flac': const LyricTaskItem(
            filePath: '/music/edge.flac',
            fileName: 'edge.flac',
            title: 'Edge',
            artists: ['Artist'],
            localSyncType: LyricSyncType.line,
            hasEmbeddedLyric: true,
            existingLyricsText: '[00:01.00]Hello\n[00:01.00]你好',
          ),
        },
        {
          '/music/edge.flac': const LocalLyricInspection(
            syncType: LyricSyncType.line,
            hasEmbeddedLyric: true,
            rawText: '[00:01.00]Hello\n[00:01.00]你好',
            embeddedText: '[00:01.00]Hello\n[00:01.00]你好',
          ),
        },
      );
      final provider = LyricsProvider(
        repository: LyricsRepository(sources: const []),
        ioService: io,
      );
      addTearDown(provider.dispose);
      await provider.addFiles(['/music/edge.flac']);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) =>
                          LyricsEditorDialog(item: provider.items.single),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final offsetField = find.byType(TextField).first;
      final editorField = find.byType(TextField).last;
      TextEditingController editorController() =>
          tester.widget<TextField>(editorField).controller!;
      OutlinedButton undoButton() => tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('上一步'),
          matching: find.byType(OutlinedButton),
        ),
      );
      OutlinedButton redoButton() => tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('下一步'),
          matching: find.byType(OutlinedButton),
        ),
      );

      // 1. Perform discrete layout conversion, then focus main TextField and press Ctrl+Z / Ctrl+Shift+Z.
      await tester.tap(find.byType(AppMenuSelector<LyricTranslationLayout>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同行 / 分隔').last);
      await tester.pumpAndSettle();
      expect(editorController().text, '[00:01.00]Hello / 你好');

      await tester.tap(editorField);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(editorController().text, '[00:01.00]Hello\n[00:01.00]你好');
      expect(
        tester
            .widget<AppMenuSelector<LyricTranslationLayout>>(
              find.byType(AppMenuSelector<LyricTranslationLayout>),
            )
            .value,
        LyricTranslationLayout.sameTimestamp,
      );
      expect(undoButton().onPressed, isNull);
      expect(redoButton().onPressed, isNotNull);

      // Ctrl+Shift+Z redoes layout conversion even while main TextField is focused.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(editorController().text, '[00:01.00]Hello / 你好');
      expect(
        tester
            .widget<AppMenuSelector<LyricTranslationLayout>>(
              find.byType(AppMenuSelector<LyricTranslationLayout>),
            )
            .value,
        LyricTranslationLayout.slashInline,
      );

      // 2. Offset TextField focus delegates Ctrl+Z to offset field without undoing main lyrics stack.
      await tester.enterText(offsetField, '250');
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(editorController().text, '[00:01.00]Hello / 你好');

      // 3. IME composing commit with identical final text still records in undo stack.
      const imeText = '[00:01.00]Hello / 你好世界';
      editorController().value = const TextEditingValue(
        text: imeText,
        selection: TextSelection.collapsed(offset: imeText.length),
        composing: TextRange(start: imeText.length - 2, end: imeText.length),
      );
      await tester.pump();
      // Commit IME with identical text and collapsed composing range.
      editorController().value = const TextEditingValue(
        text: imeText,
        selection: TextSelection.collapsed(offset: imeText.length),
        composing: TextRange.empty,
      );
      await tester.pump();

      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(editorController().text, '[00:01.00]Hello / 你好');

      // 4. Plain text switching format to TTML is a no-op (no fake history entry, layout stays enabled).
      await tester.enterText(editorField, 'Plain line without timestamp');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(AppMenuSelector<LyricOutputFormat>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TTML').last);
      await tester.pumpAndSettle();
      expect(editorController().text, 'Plain line without timestamp');
      expect(
        tester
            .widget<AppMenuSelector<LyricOutputFormat>>(
              find.byType(AppMenuSelector<LyricOutputFormat>),
            )
            .value,
        LyricOutputFormat.lineLrc,
      );
      expect(
        tester
            .widget<AppMenuSelector<LyricTranslationLayout>>(
              find.byType(AppMenuSelector<LyricTranslationLayout>),
            )
            .enabled,
        isTrue,
      );

      // 5. Undo back to clean clears dirty state so Esc closes without discard prompt.
      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(editorController().text, '[00:01.00]Hello\n[00:01.00]你好');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(LyricsEditorDialog), findsNothing);

      // 6. Saving edited lyrics succeeds and closes cleanly without discard prompt.
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        editorField,
        '[00:01.00]Hello Saved\n[00:01.00]你好',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.save_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(LyricsEditorDialog), findsNothing);
      expect(
        provider.items.single.existingLyricsText,
        '[00:01.00]Hello Saved\n[00:01.00]你好',
      );
    },
  );
}

class _FlakyInspectLyricsIoService extends FakeLyricsIoService {
  _FlakyInspectLyricsIoService({
    required this.shouldFail,
    required this.inspection,
  });

  final bool Function() shouldFail;
  final LocalLyricInspection inspection;

  @override
  Future<LocalLyricInspection> inspectLocalLyrics(
    String audioFilePath, {
    bool hasPreloadedEmbeddedLyrics = false,
    String? preloadedEmbeddedLyrics,
    String? sidecarDirectory,
    bool throwOnReadError = false,
  }) async {
    if (shouldFail()) {
      throw const FileSystemException('Read error');
    }
    return inspection;
  }
}

Widget _wrapLyricsApp(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);
