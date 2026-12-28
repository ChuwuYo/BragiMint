import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/update_provider.dart';
import '../../services/cover_image_service.dart';
import '../../services/error_message_mapper.dart';
import '../../services/update/update_service.dart';
import '../common/bragimint_snack_bar.dart';
import 'update_ui_helpers.dart';

Future<void> showUpdateDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const UpdateDialog(),
  );
}

class UpdateDialog extends StatelessWidget {
  const UpdateDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = context.watch<UpdateProvider>();
    final release = provider.availableRelease;

    if (release == null) {
      return AlertDialog(
        title: Text(l10n.updateSectionTitle),
        content: Text(l10n.updateUpToDate),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.confirm),
          ),
        ],
      );
    }

    final channel = provider.installChannel;
    final asset = provider.targetAsset;
    final notesSummary = provider.availableReleaseNotes;
    final actionState = provider.actionState;
    final isBusy = provider.isActionBusy;

    Future<void> handleOpenReleasePage() async {
      final ok = await provider.openReleasePage();
      if (!ok && context.mounted) {
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.updateOpenLinkFailed,
          coversWindow: true,
        );
      }
    }

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(
        AppConstants.dialogHorizontalPadding,
        AppConstants.dialogVerticalPadding,
        AppConstants.dialogHorizontalPadding,
        AppConstants.spacingSmall,
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppConstants.dialogHorizontalPadding,
        vertical: AppConstants.spacingSmall,
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        AppConstants.dialogHorizontalPadding,
        AppConstants.spacingSmall,
        AppConstants.dialogHorizontalPadding,
        AppConstants.spacingMedium,
      ),
      title: Row(
        children: [
          Icon(
            Icons.system_update_alt_outlined,
            color: scheme.primary,
            size: AppConstants.iconSizeDefault,
          ),
          const SizedBox(width: AppConstants.spacingSmall),
          Expanded(child: Text(l10n.updateDialogTitle)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth:
              AppConstants.dialogMaxWidth -
              AppConstants.updateDialogHorizontalInset,
          maxHeight: AppConstants.updateDialogMaxHeight,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: AppConstants.spacingSmall,
                runSpacing: AppConstants.spacingExtraSmall,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    l10n.updateVersionTransition(
                      'v${provider.currentVersion}',
                      release.version.tag,
                    ),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.primary,
                    ),
                  ),
                  UpdateChannelChip(
                    label: UpdateUiHelpers.channelLabel(l10n, channel),
                    highlighted: true,
                  ),
                ],
              ),
              const SizedBox(height: AppConstants.spacingMediumSmall),
              if (asset != null)
                _AssetSummaryBox(
                  fileName: asset.name,
                  sizeLabel: CoverImageService.formatByteSize(asset.size),
                  hasSha256: asset.hasSha256,
                )
              else
                _StatusCallout(
                  icon: Icons.info_outline,
                  color: scheme.tertiary,
                  text: l10n.updateNoCompatibleAsset,
                ),
              const SizedBox(height: AppConstants.spacingMedium),
              Text(
                l10n.updateNotesTitle,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppConstants.spacingExtraSmall),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppConstants.spacingMediumSmall),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(
                    AppConstants.borderRadiusMedium,
                  ),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
                child: SelectableText(
                  notesSummary.isEmpty ? l10n.updateNoNotes : notesSummary,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                ),
              ),
              if (actionState != UpdateActionState.idle) ...[
                const SizedBox(height: AppConstants.spacingMedium),
                _ActionStatusSection(provider: provider),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!isBusy && actionState != UpdateActionState.readyToRestart)
          TextButton(
            onPressed: () {
              provider.skipCurrentUpdate();
              Navigator.of(context).pop();
            },
            child: Text(l10n.updateSkipVersion),
          ),
        TextButton(
          onPressed: handleOpenReleasePage,
          child: Text(l10n.updateOpenReleasePage),
        ),
        if (actionState == UpdateActionState.downloading)
          OutlinedButton(
            onPressed: provider.cancelDownload,
            child: Text(l10n.cancel),
          )
        else if (!isBusy)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.updateRemindLater),
          ),
        ..._buildPrimaryAction(context, l10n, provider),
      ],
    );
  }

  List<Widget> _buildPrimaryAction(
    BuildContext context,
    AppLocalizations l10n,
    UpdateProvider provider,
  ) {
    final asset = provider.targetAsset;
    final state = provider.actionState;

    if (state == UpdateActionState.readyToRestart) {
      return [
        FilledButton.icon(
          onPressed: provider.relaunchAppImage,
          icon: const Icon(
            Icons.restart_alt,
            size: AppConstants.iconSizeMedium,
          ),
          label: Text(l10n.updateRestartNow),
        ),
      ];
    }

    if (state == UpdateActionState.downloaded) {
      return [
        FilledButton.icon(
          onPressed: () async {
            final ok = await provider.openDownloadedLocation();
            if (!ok && context.mounted) {
              BragiMintSnackBar.showFloating(
                context,
                message: l10n.updateOpenFolderFailed,
                coversWindow: true,
              );
            }
          },
          icon: const Icon(
            Icons.folder_open_outlined,
            size: AppConstants.iconSizeMedium,
          ),
          label: Text(l10n.updateOpenFolder),
        ),
      ];
    }

    if (provider.isActionBusy || asset == null) {
      return const [];
    }

    final needsChecksumForDirect = provider.supportsDirectApply;
    if (needsChecksumForDirect && !asset.hasSha256) {
      return const [];
    }

    final label = switch (provider.installChannel) {
      InstallChannel.windowsInstaller => l10n.updateDownloadAndInstall,
      InstallChannel.linuxAppImage when provider.canAutoApplyAppImage =>
        l10n.updateDownloadAndUpdate,
      _ => l10n.updateDownloadPackage,
    };

    return [
      FilledButton.icon(
        onPressed: provider.startDownloadAndApply,
        icon: const Icon(
          Icons.download_outlined,
          size: AppConstants.iconSizeMedium,
        ),
        label: Text(label),
      ),
    ];
  }
}

class _AssetSummaryBox extends StatelessWidget {
  const _AssetSummaryBox({
    required this.fileName,
    required this.sizeLabel,
    required this.hasSha256,
  });

  final String fileName;
  final String sizeLabel;
  final bool hasSha256;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.updateAssetMeta(fileName, sizeLabel),
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppConstants.spacingExtraSmall),
        Row(
          children: [
            Icon(
              hasSha256 ? Icons.verified_user_outlined : Icons.warning_amber,
              size: AppConstants.iconSizeSmall,
              color: hasSha256 ? scheme.primary : scheme.error,
            ),
            const SizedBox(width: AppConstants.spacingExtraSmall),
            Expanded(
              child: Text(
                hasSha256
                    ? l10n.updateChecksumVerified
                    : l10n.updateChecksumUnavailable,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: hasSha256 ? scheme.primary : scheme.error,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ActionStatusSection extends StatelessWidget {
  const _ActionStatusSection({required this.provider});

  final UpdateProvider provider;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return switch (provider.actionState) {
      UpdateActionState.idle => const SizedBox.shrink(),
      UpdateActionState.downloading => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: provider.totalBytes > 0 ? provider.downloadProgress : null,
            borderRadius: BorderRadius.circular(
              AppConstants.progressBorderRadius,
            ),
          ),
          const SizedBox(height: AppConstants.spacingExtraSmall),
          Text(
            l10n.updateDownloadingProgress(
              CoverImageService.formatByteSize(provider.downloadedBytes),
              CoverImageService.formatByteSize(provider.totalBytes),
            ),
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      UpdateActionState.verifying => _StatusCallout(
        icon: Icons.verified_user_outlined,
        color: scheme.primary,
        text: l10n.updateVerifying,
        showSpinner: true,
      ),
      UpdateActionState.installing => _StatusCallout(
        icon: Icons.install_desktop_outlined,
        color: scheme.primary,
        text: provider.installChannel == InstallChannel.windowsInstaller
            ? l10n.updateInstallingWindows
            : l10n.updateInstallingAppImage,
        showSpinner: true,
      ),
      UpdateActionState.readyToRestart => _StatusCallout(
        icon: Icons.check_circle_outline,
        color: scheme.primary,
        text: l10n.updateReadyToRestart,
      ),
      UpdateActionState.downloaded => _buildDownloadedGuidance(
        context,
        l10n,
        scheme,
      ),
      UpdateActionState.cancelled => _StatusCallout(
        icon: Icons.cancel_outlined,
        color: scheme.onSurfaceVariant,
        text: l10n.updateDownloadCancelled,
      ),
      UpdateActionState.error => _StatusCallout(
        icon: Icons.error_outline,
        color: scheme.error,
        text: ErrorMessageMapper.formatUpdateError(
          l10n,
          provider.errorKind ?? UpdateErrorKind.network,
        ),
      ),
    };
  }

  Widget _buildDownloadedGuidance(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final debCommand = provider.debInstallCommand;
    if (debCommand != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StatusCallout(
            icon: Icons.check_circle_outline,
            color: scheme.primary,
            text: l10n.updateDownloadedDeb,
          ),
          const SizedBox(height: AppConstants.spacingSmall),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppConstants.spacingMediumSmall,
              vertical: AppConstants.spacingSmall,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(
                AppConstants.borderRadiusSmall,
              ),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    debCommand,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFamily: AppConstants.monospaceFontFamily,
                    ),
                  ),
                ),
                const SizedBox(width: AppConstants.spacingSmall),
                IconButton(
                  tooltip: l10n.updateCopyCommand,
                  icon: const Icon(
                    Icons.copy_outlined,
                    size: AppConstants.iconSizeSmall,
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: debCommand));
                    if (!context.mounted) return;
                    BragiMintSnackBar.showFloating(
                      context,
                      message: l10n.updateCommandCopied,
                      coversWindow: true,
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      );
    }

    final text = switch (provider.installChannel) {
      InstallChannel.linuxAppImage => l10n.updateDownloadedAppImageManual,
      _ => l10n.updateDownloadedPortable,
    };
    return _StatusCallout(
      icon: Icons.check_circle_outline,
      color: scheme.primary,
      text: text,
    );
  }
}

class _StatusCallout extends StatelessWidget {
  const _StatusCallout({
    required this.icon,
    required this.color,
    required this.text,
    this.showSpinner = false,
  });

  final IconData icon;
  final Color color;
  final String text;
  final bool showSpinner;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppConstants.spacingMediumSmall),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMedium),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          if (showSpinner)
            SizedBox(
              width: AppConstants.iconSizeSmall,
              height: AppConstants.iconSizeSmall,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            )
          else
            Icon(icon, size: AppConstants.iconSizeNotice, color: color),
          const SizedBox(width: AppConstants.spacingSmall),
          Expanded(
            child: Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
