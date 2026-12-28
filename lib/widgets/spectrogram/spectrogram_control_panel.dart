import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/spectrogram_provider.dart';
import '../../services/error_message_mapper.dart';
import '../common/bragimint_snack_bar.dart';
import '../common/control_panel_card.dart';
import '../common/ffmpeg_binary_banner.dart';
import '../common/file_import_buttons.dart';

/// Top control panel for the spectrogram track list view.
class SpectrogramControlPanel extends StatelessWidget {
  const SpectrogramControlPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final state = context
        .select<
          SpectrogramProvider,
          ({
            String? binaryError,
            String? binaryErrorPath,
            bool isImporting,
            bool isBusy,
            int totalFilesCount,
            int cachedCount,
          })
        >(
          (p) => (
            binaryError: p.binaryError,
            binaryErrorPath: p.binaryErrorPath,
            isImporting: p.isImporting,
            isBusy: p.isBusy,
            totalFilesCount: p.totalFilesCount,
            cachedCount: p.cachedCount,
          ),
        );
    final provider = context.read<SpectrogramProvider>();

    Future<void> handleScanDirectory() async {
      final result = await provider.pickAndScanDirectory();
      if (!context.mounted) return;
      if (!result.cancelled && result.foundCount == 0) {
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.scanDirectoryEmpty,
        );
      }
    }

    Future<void> handleOpenDownloadPage() async {
      final ok = await provider.openBinaryDownloadPage();
      if (!context.mounted) return;
      BragiMintSnackBar.showFloating(
        context,
        message: ok
            ? l10n.transcodeOpenDownloadPageSuccess
            : l10n.transcodeOpenDownloadPageFailed,
      );
    }

    Future<void> handleOpenBinaryFolder() async {
      final ok = await provider.openBinaryFolder();
      if (!context.mounted) return;
      BragiMintSnackBar.showFloating(
        context,
        message: ok
            ? l10n.transcodeOpenBinaryFolderSuccess
            : l10n.transcodeOpenBinaryFolderFailed,
      );
    }

    Future<void> handleRefreshBinaryStatus() async {
      await provider.refreshBinaryStatus(validateCustom: true);
      if (!context.mounted) return;
      final message = ErrorMessageMapper.formatBinaryRefreshMessage(
        l10n,
        provider.binaryErrorKind,
      );
      BragiMintSnackBar.showFloating(context, message: message);
    }

    return ControlPanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state.binaryError != null) ...[
            FfmpegBinaryBanner(
              binaryError: state.binaryError!,
              binaryErrorPath: state.binaryErrorPath,
              enabled: !state.isBusy,
              onRefresh: handleRefreshBinaryStatus,
              onConfigurePath: () => context
                  .read<NavigationController>()
                  .navigateToSettings(SettingsCategory.transcode),
              onOpenDownloadPage: handleOpenDownloadPage,
              onOpenBinaryFolder: handleOpenBinaryFolder,
            ),
            const SizedBox(height: AppConstants.spacingMedium),
          ],
          Row(
            children: [
              Expanded(
                child: FileImportButtonGroup(
                  enabled: !state.isImporting,
                  onAddFiles: provider.pickAndAddFiles,
                  onScanDirectory: handleScanDirectory,
                ),
              ),
              if (state.totalFilesCount > 0) ...[
                const SizedBox(width: AppConstants.spacingSmall),
                Text(
                  l10n.spectrogramTrackCount(state.totalFilesCount),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (state.cachedCount > 0) ...[
                  const SizedBox(width: AppConstants.spacingSmall),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(
                        AppConstants.borderRadiusSmall,
                      ),
                      border: Border.all(
                        color: scheme.primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      l10n.spectrogramCachedCount(state.cachedCount),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
          const SizedBox(height: AppConstants.spacingSmall),
          Row(
            children: [
              Icon(
                Icons.file_upload_outlined,
                size: AppConstants.iconSizeSmall,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppConstants.spacingExtraSmall),
              Expanded(
                child: Text(
                  l10n.spectrogramDropHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
