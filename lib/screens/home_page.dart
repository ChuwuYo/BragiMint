import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants.dart';
import '../l10n/app_localizations.dart';
import '../providers/audio_provider.dart';
import '../providers/lyrics_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/spectrogram_provider.dart';
import '../providers/transcode_provider.dart';
import '../widgets/common/bragimint_snack_bar.dart';
import '../widgets/common/file_drop_target.dart';
import '../widgets/common/left_sidebar.dart';
import '../widgets/common/list_state.dart';
import '../widgets/common/title_bar.dart';
import '../widgets/home/bottom_right_panel.dart';
import '../widgets/home/file_list_item.dart';
import '../widgets/home/rename_control_panel.dart';
import 'lyrics_page.dart';
import 'settings_page.dart';
import 'spectrogram_page.dart';
import 'transcode_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  NavigationController? _navigation;
  AppPage? _lastSyncedPage;
  bool _initialSyncScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextNav = context.read<NavigationController>();
    if (!identical(_navigation, nextNav)) {
      _navigation?.removeListener(_handleNavigationChanged);
      _navigation = nextNav;
      _navigation!.addListener(_handleNavigationChanged);
    }
    if (!_initialSyncScheduled) {
      _initialSyncScheduled = true;
      final page = _navigation!.currentPage;
      _lastSyncedPage = page;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _syncActiveWorkbench(page);
      });
    }
  }

  void _handleNavigationChanged() {
    final nextPage = _navigation?.currentPage;
    if (nextPage == null || nextPage == _lastSyncedPage) return;
    _lastSyncedPage = nextPage;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncActiveWorkbench(nextPage);
    });
  }

  void _syncActiveWorkbench(AppPage page) {
    switch (page) {
      case AppPage.home:
        unawaited(context.read<AudioProvider>().syncFromSharedList());
      case AppPage.transcode:
        unawaited(context.read<TranscodeProvider>().syncFromSharedList());
      case AppPage.lyrics:
        unawaited(context.read<LyricsProvider>().syncFromSharedList());
      case AppPage.spectrogram:
        context.read<SpectrogramProvider>().syncFromSharedList();
      case AppPage.settings:
        break;
    }
  }

  @override
  void dispose() {
    _navigation?.removeListener(_handleNavigationChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final currentPage = context.watch<NavigationController>().currentPage;
    return Scaffold(
      body: Column(
        children: [
          BragiMintTitleBar(title: l10n.appTitle),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const LeftSidebar(),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: AppConstants.defaultAnimationDuration,
                    transitionBuilder: (child, animation) {
                      final isIncoming = child.key == ValueKey(currentPage);
                      final curved = CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeInOut,
                      );
                      final offsetAnimation = Tween<Offset>(
                        begin: Offset(
                          0,
                          isIncoming
                              ? AppConstants.pageTransitionSlideOffset
                              : -AppConstants.pageTransitionSlideOffset,
                        ),
                        end: Offset.zero,
                      ).animate(curved);
                      return FileDropScope(
                        enabled: isIncoming,
                        child: FadeTransition(
                          opacity: curved,
                          child: SlideTransition(
                            position: offsetAnimation,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: switch (currentPage) {
                      AppPage.home => const _HomeContent(
                        key: ValueKey(AppPage.home),
                      ),
                      AppPage.transcode => const TranscodePage(
                        key: ValueKey(AppPage.transcode),
                      ),
                      AppPage.lyrics => const LyricsPage(
                        key: ValueKey(AppPage.lyrics),
                      ),
                      AppPage.spectrogram => const SpectrogramPage(
                        key: ValueKey(AppPage.spectrogram),
                      ),
                      AppPage.settings => const SettingsPage(
                        key: ValueKey(AppPage.settings),
                      ),
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeContent extends StatelessWidget {
  const _HomeContent({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Consumer<AudioProvider>(
      child: const BottomRightPanel(),
      builder: (context, provider, floatingPanel) {
        final files = provider.files;
        return FileDropTarget(
          enabled: !provider.isBusy,
          overlayLabel: l10n.spectrogramDropOverlay,
          onPathsDropped: (paths) async {
            final found = await provider.addDroppedPaths(paths);
            if (!context.mounted || found != 0) return;
            BragiMintSnackBar.showFloating(
              context,
              message: l10n.spectrogramDropNoValidFiles,
            );
          },
          child: ListPageScaffold(
            listState: provider.listState,
            controlPanel: const RenameControlPanel(),
            empty: ListStateMessage(
              icon: Icons.library_music_outlined,
              iconSize: AppConstants.iconSizeHuge,
              title: l10n.emptyTitle,
              subtitle: l10n.emptySubtitle,
            ),
            noMatch: ListStateMessage(
              icon: Icons.filter_alt_off_outlined,
              iconSize: AppConstants.iconSizeExtraLarge,
              title: l10n.noMatchTitle,
              subtitle: l10n.noMatchSubtitle,
            ),
            itemCount: files.length,
            itemBuilder: (context, index) => FileListItem(file: files[index]),
            floatingPanel: floatingPanel!,
          ),
        );
      },
    );
  }
}
