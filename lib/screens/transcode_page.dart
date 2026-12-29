import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants.dart';
import '../l10n/app_localizations.dart';
import '../providers/transcode_provider.dart';
import '../widgets/common/bragimint_snack_bar.dart';
import '../widgets/common/file_drop_target.dart';
import '../widgets/common/list_state.dart';
import '../widgets/transcode/transcode_bottom_panel.dart';
import '../widgets/transcode/transcode_control_panel.dart';
import '../widgets/transcode/transcode_item_card.dart';

class TranscodePage extends StatelessWidget {
  const TranscodePage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Consumer<TranscodeProvider>(
      child: const TranscodeBottomPanel(),
      builder: (context, provider, floatingPanel) {
        final items = provider.displayItems;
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
            controlPanel: const TranscodeControlPanel(),
            empty: ListStateMessage(
              icon: Icons.multitrack_audio,
              iconSize: AppConstants.iconSizeHuge,
              title: l10n.transcodeEmptyTitle,
              subtitle: l10n.transcodeEmptySubtitle,
            ),
            noMatch: ListStateMessage(
              icon: Icons.filter_alt_off_outlined,
              iconSize: AppConstants.iconSizeExtraLarge,
              title: l10n.transcodeNoMatchTitle,
              subtitle: l10n.transcodeNoMatchSubtitle,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) =>
                TranscodeItemCard(item: items[index]),
            floatingPanel: floatingPanel!,
          ),
        );
      },
    );
  }
}
