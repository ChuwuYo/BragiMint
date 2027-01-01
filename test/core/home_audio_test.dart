import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/l10n/app_localizations_en.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/widgets/common/selectable_card.dart';
import 'package:bragimint/widgets/home/file_list_item.dart';
import 'package:bragimint/widgets/home/rename_control_panel.dart';
import 'package:bragimint/widgets/settings/rename_settings.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  TextScaler? textScaler,
}) {
  Widget app = MaterialApp(
    locale: locale,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en'), Locale('zh')],
    home: Scaffold(body: child),
  );
  if (textScaler != null) {
    app = MediaQuery(
      data: MediaQueryData(size: const Size(800, 600), textScaler: textScaler),
      child: app,
    );
  }
  return app;
}

void main() {
  group('artist separator selection', () {
    test('clicking an unselected separator makes it the active one', () {
      final provider = AudioProvider();
      expect(provider.artistSeparator, AppConstants.defaultArtistSeparator);

      provider.toggleArtistSeparator(';');

      expect(provider.allowedArtistSeparators, [';', '_']);
      expect(provider.artistSeparator, ';');
    });

    test('clicking a selected non-active separator promotes it to active', () {
      final provider = AudioProvider();
      provider.toggleArtistSeparator(';');
      provider.toggleArtistSeparator(',');

      expect(provider.allowedArtistSeparators, [',', ';', '_']);
      expect(provider.artistSeparator, ',');

      provider.toggleArtistSeparator(';');

      expect(provider.allowedArtistSeparators, [';', ',', '_']);
      expect(provider.artistSeparator, ';');
    });

    test('clicking the active separator removes it and promotes the next', () {
      final provider = AudioProvider();
      provider.toggleArtistSeparator(';');

      provider.toggleArtistSeparator(';');

      expect(provider.allowedArtistSeparators, ['_']);
      expect(provider.artistSeparator, '_');
    });

    test('the last remaining separator cannot be removed', () {
      final provider = AudioProvider();

      provider.toggleArtistSeparator('_');

      expect(provider.allowedArtistSeparators, ['_']);
      expect(provider.artistSeparator, '_');
    });
  });

  group('artist split delimiters', () {
    test('adds, removes, and resets custom split delimiters', () {
      final provider = AudioProvider();
      expect(
        provider.artistSplitDelimiters,
        AppConstants.defaultArtistSplitDelimiters,
      );
      expect(provider.isDefaultArtistSplitDelimiters, isTrue);

      expect(provider.addArtistSplitDelimiter('feat.'), isTrue);
      expect(provider.artistSplitDelimiters, [
        ...AppConstants.defaultArtistSplitDelimiters,
        'feat.',
      ]);
      expect(provider.isDefaultArtistSplitDelimiters, isFalse);

      // Duplicate, blank, and zero-width entries are rejected.
      expect(provider.addArtistSplitDelimiter('feat.'), isFalse);
      expect(provider.addArtistSplitDelimiter('   '), isFalse);
      expect(provider.addArtistSplitDelimiter('\u200B'), isFalse);
      expect(provider.addArtistSplitDelimiter('a\uFEFFb'), isFalse);

      provider.removeArtistSplitDelimiter('feat.');
      expect(
        provider.artistSplitDelimiters,
        AppConstants.defaultArtistSplitDelimiters,
      );

      provider.setArtistSplitDelimiters(const []);
      expect(provider.artistSplitDelimiters, isEmpty);

      provider.resetArtistSplitDelimiters();
      expect(
        provider.artistSplitDelimiters,
        AppConstants.defaultArtistSplitDelimiters,
      );
      expect(provider.isDefaultArtistSplitDelimiters, isTrue);
    });

    test('updates maxArtistsInFileName and artistOverflowSuffix safely', () {
      final provider = AudioProvider();
      expect(
        provider.maxArtistsInFileName,
        AppConstants.defaultMaxArtistsInFileName,
      );
      expect(
        provider.artistOverflowSuffix,
        AppConstants.defaultArtistOverflowSuffix,
      );

      provider.setMaxArtistsInFileName(3);
      expect(provider.maxArtistsInFileName, 3);

      provider.setMaxArtistsInFileName(0);
      expect(provider.maxArtistsInFileName, 0);

      provider.setMaxArtistsInFileName(-1);
      expect(provider.maxArtistsInFileName, 0);

      provider.setArtistOverflowSuffix('等');
      expect(provider.artistOverflowSuffix, '等');

      provider.setArtistOverflowSuffix('et al.');
      expect(provider.artistOverflowSuffix, 'et al.');

      provider.setArtistOverflowSuffix('');
      expect(provider.artistOverflowSuffix, '');

      // Rejects invalid filename characters.
      provider.setArtistOverflowSuffix('/');
      expect(provider.artistOverflowSuffix, '');
    });
  });

  test(
    'AudioProvider deduplicates imported paths and preserves errors in invalid filter',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('bragimint_step3_');
      addTearDown(() => tempDir.delete(recursive: true));
      final filePath = p.join(tempDir.path, 'sample.mp3');
      await File(filePath).writeAsBytes(const [0, 1, 2, 3]);

      final provider = AudioProvider();
      addTearDown(provider.dispose);

      await provider.addFiles([filePath, filePath]);
      expect(provider.totalFilesCount, 1);

      // Adding the same file again (including different casing on Windows) must not duplicate.
      await provider.addFiles([
        Platform.isWindows ? filePath.toUpperCase() : filePath,
      ]);
      expect(provider.totalFilesCount, 1);

      // Failed item must stay visible when filtering to "needs rename" (FileFilter.invalid).
      provider.files.single.status = ProcessingStatus.error;
      provider.files.single.errorMessage = 'renameFailed';
      provider.setFilter(FileFilter.invalid);
      expect(provider.files, hasLength(1));
    },
  );

  testWidgets(
    'RenameControlPanel updates filter, sort criteria, and sort direction',
    (WidgetTester tester) async {
      final audioProvider = AudioProvider();
      addTearDown(audioProvider.dispose);
      final l10n = AppLocalizationsEn();

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: audioProvider,
          child: _wrapApp(const RenameControlPanel()),
        ),
      );

      await tester.tap(find.byTooltip(l10n.filter));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.showNeedRename));
      await tester.pumpAndSettle();
      expect(audioProvider.filter, FileFilter.invalid);

      await tester.tap(find.byTooltip(l10n.sort));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.sortByTitle));
      await tester.pumpAndSettle();
      expect(audioProvider.sortCriteria, 'title');

      expect(audioProvider.sortAscending, isTrue);
      await tester.tap(find.byTooltip(l10n.sortAscending));
      await tester.pumpAndSettle();
      expect(audioProvider.sortAscending, isFalse);
    },
  );

  testWidgets(
    'FileListItem uses Text.rich, tooltips, and per-item remove button',
    (WidgetTester tester) async {
      final tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('bragimint_home_'),
      );
      addTearDown(() => tempDir!.delete(recursive: true));
      final filePath = p.join(tempDir!.path, 'old_song_name.mp3');
      await tester.runAsync(() => File(filePath).writeAsBytes(const [0, 1]));

      final provider = AudioProvider();
      await tester.runAsync(() => provider.addFiles([filePath]));
      final item = provider.files.single;
      item.status = ProcessingStatus.success;
      item.newFileName = 'Artist - New Title.mp3';

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: _wrapApp(FileListItem(file: item)),
        ),
      );

      final l10n = AppLocalizationsEn();
      expect(find.byTooltip(l10n.editTags), findsOneWidget);
      expect(find.byTooltip(l10n.metadataOnlineMatch), findsOneWidget);
      expect(find.byTooltip(l10n.removeItem), findsOneWidget);
      expect(find.byType(Tooltip), findsNWidgets(3));
      expect(find.byTooltip('old_song_name.mp3'), findsNothing);
      expect(
        find.byTooltip('${l10n.renameToPrefix}Artist - New Title.mp3'),
        findsNothing,
      );
      expect(find.byIcon(Icons.close), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(provider.totalFilesCount, 0);
    },
  );

  test(
    'AudioProvider.removeFile recalculates index-based preview names',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('bragimint_rm_');
      addTearDown(() => tempDir.delete(recursive: true));
      final fileA = p.join(tempDir.path, 'a.mp3');
      final fileB = p.join(tempDir.path, 'b.mp3');
      await File(fileA).writeAsBytes(const [1]);
      await File(fileB).writeAsBytes(const [2]);

      final provider = AudioProvider();
      await provider.addFiles([fileA, fileB]);
      for (final f in provider.files) {
        f.status = ProcessingStatus.success;
        f.metadata = AudioMetadata(file: File(f.path))
          ..title = p.basenameWithoutExtension(f.path);
      }
      provider.setPattern('{index} - {title}');
      expect(provider.files[0].newFileName, '01 - a.mp3');
      expect(provider.files[1].newFileName, '02 - b.mp3');

      provider.removeFile(provider.files.first);
      expect(provider.totalFilesCount, 1);
      expect(provider.files.single.path, fileB);
      expect(provider.files.single.newFileName, '01 - b.mp3');
    },
  );

  test(
    'AudioProvider.renameAll removes already-correct files even on partial failure',
    () async {
      final dir = await Directory.systemTemp.createTemp('bragimint_renall_');
      addTearDown(() => dir.delete(recursive: true));
      final alreadyCorrect = p.join(dir.path, 'Correct.mp3');
      final missingSource = p.join(dir.path, 'Missing.mp3');
      await File(alreadyCorrect).writeAsBytes(const [1]);
      await File(missingSource).writeAsBytes(const [2]);

      final provider = AudioProvider();
      await provider.addFiles([alreadyCorrect, missingSource]);
      for (final f in provider.files) {
        f.status = ProcessingStatus.success;
        f.metadata = AudioMetadata(file: File(f.path))
          ..title = p.basenameWithoutExtension(f.path);
      }
      provider.setPattern('{title}');
      final missingItem = provider.files.firstWhere(
        (f) => f.path == missingSource,
      );
      missingItem.newFileName = 'Renamed.mp3';
      // Delete missingSource before renameAll so it fails while alreadyCorrect needs no rename.
      await File(missingSource).delete();

      final result = await provider.renameAll();
      expect(result.renamed, 0);
      expect(result.failed, 1);
      expect(provider.files.map((f) => f.path), [missingSource]);
    },
  );

  testWidgets(
    'RenameSettings passes onTap: null for the last locked artist separator',
    (WidgetTester tester) async {
      final audioProvider = AudioProvider();
      addTearDown(audioProvider.dispose);
      expect(audioProvider.allowedArtistSeparators, ['_']);

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: audioProvider,
          child: _wrapApp(const SingleChildScrollView(child: RenameSettings())),
        ),
      );

      final lockedCard = tester.widget<SelectableCard>(
        find.ancestor(
          of: find.text('_'),
          matching: find.byType(SelectableCard),
        ),
      );
      expect(lockedCard.isSelected, isTrue);
      expect(lockedCard.onTap, isNull);
    },
  );
}
