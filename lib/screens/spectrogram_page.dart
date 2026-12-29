import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants.dart';
import '../l10n/app_localizations.dart';
import '../providers/navigation_provider.dart';
import '../providers/spectrogram_provider.dart';
import '../widgets/common/bragimint_snack_bar.dart';
import '../widgets/common/file_drop_target.dart';
import '../widgets/common/list_state.dart';
import '../widgets/spectrogram/spectrogram_control_panel.dart';
import '../widgets/spectrogram/spectrogram_detail_view.dart';
import '../widgets/spectrogram/spectrogram_item_card.dart';

/// Sidebar page providing on-demand spectrogram inspection for local audio files.
class SpectrogramPage extends StatefulWidget {
  const SpectrogramPage({super.key});

  @override
  State<SpectrogramPage> createState() => _SpectrogramPageState();
}

class _SpectrogramPageState extends State<SpectrogramPage> {
  final ScrollController _listScrollController = ScrollController();
  SpectrogramProvider? _provider;
  NavigationController? _navigation;
  AppPage? _lastObservedPage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _provider = context.read<SpectrogramProvider>();
    final nextNav = context.read<NavigationController>();
    if (!identical(_navigation, nextNav)) {
      _navigation?.removeListener(_handleNavigationChanged);
      _navigation = nextNav;
      _navigation!.addListener(_handleNavigationChanged);
    }
    _lastObservedPage = _navigation?.currentPage;
  }

  void _handleNavigationChanged() {
    final nextPage = _navigation?.currentPage;
    if (_lastObservedPage == AppPage.spectrogram &&
        nextPage != AppPage.spectrogram) {
      _provider?.cancelActiveAnalysis();
    }
    _lastObservedPage = nextPage;
  }

  @override
  void dispose() {
    _navigation?.removeListener(_handleNavigationChanged);
    if (_navigation?.currentPage != AppPage.spectrogram) {
      _provider?.cancelActiveAnalysis(notify: false);
    }
    _listScrollController.dispose();
    super.dispose();
  }

  Future<void> _handleDroppedPaths(List<String> paths) async {
    if (_navigation?.currentPage != AppPage.spectrogram) return;
    final l10n = AppLocalizations.of(context)!;
    final provider = context.read<SpectrogramProvider>();
    final added = await provider.addDroppedPaths(paths);
    if (!mounted) return;
    if (added == 0) {
      BragiMintSnackBar.showFloating(
        context,
        message: l10n.spectrogramDropNoValidFiles,
      );
    } else if (provider.isDetailMode) {
      BragiMintSnackBar.showFloating(
        context,
        message: l10n.spectrogramDropAdded(added),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDetailMode = context.select<SpectrogramProvider, bool>(
      (p) => p.isDetailMode,
    );

    return FileDropTarget(
      overlayLabel: l10n.spectrogramDropOverlay,
      onPathsDropped: _handleDroppedPaths,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: isDetailMode,
            child: TickerMode(
              enabled: !isDetailMode,
              child: ExcludeFocus(
                excluding: isDetailMode,
                child: Consumer<SpectrogramProvider>(
                  builder: (context, provider, _) {
                    final items = provider.items;
                    return ListPageScaffold(
                      scrollController: _listScrollController,
                      listState: provider.listState,
                      controlPanel: const SpectrogramControlPanel(),
                      empty: ListStateMessage(
                        icon: Icons.area_chart_outlined,
                        iconSize: AppConstants.iconSizeHuge,
                        title: l10n.spectrogramEmptyTitle,
                        subtitle: l10n.spectrogramEmptySubtitle,
                      ),
                      noMatch: ListStateMessage(
                        icon: Icons.filter_alt_off_outlined,
                        iconSize: AppConstants.iconSizeExtraLarge,
                        title: l10n.noMatchTitle,
                        subtitle: l10n.noMatchSubtitle,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, index) =>
                          SpectrogramItemCard(item: items[index]),
                    );
                  },
                ),
              ),
            ),
          ),
          if (isDetailMode)
            const Positioned.fill(child: SpectrogramDetailView()),
        ],
      ),
    );
  }
}
