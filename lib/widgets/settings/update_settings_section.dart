import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../models/app_update_info.dart';
import '../../providers/update_provider.dart';
import '../../services/cover_image_service.dart';
import '../../services/error_message_mapper.dart';
import '../../services/update_service.dart';
import '../common/bragimint_snack_bar.dart';
import '../common/setting_item_header.dart';

class UpdateSettingsSection extends StatelessWidget {
  const UpdateSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = context.watch<UpdateProvider>();
    final channelLabel = _channelLabel(l10n, provider.installChannel);
    final lastChecked = provider.lastUpdateCheckAt;
    final skipped = provider.skippedUpdateVersion;
    final checkDisabled = provider.isChecking || provider.isActionBusy;
    final showDetails =
        provider.hasAvailableUpdate ||
        provider.actionState != UpdateActionState.idle;

    Future<void> handleOpenReleasePage() async {
      final ok = await provider.openReleasePage();
      if (!ok && context.mounted) {
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.updateOpenLinkFailed,
        );
      }
    }

    final statusWidget = switch (provider.status) {
      UpdateCheckStatus.checking => Text(
        l10n.updateChecking,
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      UpdateCheckStatus.upToDate => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.check_circle_outline,
            size: AppConstants.iconSizeSmall,
            color: scheme.primary,
          ),
          const SizedBox(width: AppConstants.spacingExtraSmall),
          Text(
            l10n.updateUpToDate,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary),
          ),
        ],
      ),
      UpdateCheckStatus.available => Text(
        l10n.updateAvailableLabel(provider.availableRelease!.version.tag),
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w500,
        ),
      ),
      UpdateCheckStatus.error => Text(
        ErrorMessageMapper.formatUpdateError(
          l10n,
          provider.errorKind ?? UpdateErrorKind.network,
        ),
        style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
      ),
      UpdateCheckStatus.idle => null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingItemHeader(
          title: l10n.updateSectionTitle,
          helpText: l10n.updateSectionHelp,
        ),
        const SizedBox(height: AppConstants.spacingMediumSmall),
        Wrap(
          spacing: AppConstants.spacingSmall,
          runSpacing: AppConstants.spacingSmall,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              l10n.updateCurrentVersion('v${provider.currentVersion}'),
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            _ChannelChip(label: channelLabel),
          ],
        ),
        if (lastChecked != null) ...[
          const SizedBox(height: AppConstants.spacingExtraSmall),
          Text(
            l10n.updateLastChecked(
              UpdateService.formatLastChecked(lastChecked, l10n.localeName),
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: AppConstants.spacingMediumSmall),
        Wrap(
          spacing: AppConstants.spacingSmall,
          runSpacing: AppConstants.spacingSmall,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: checkDisabled
                  ? null
                  : () => provider.checkForUpdates(manual: true),
              icon: provider.isChecking
                  ? const SizedBox(
                      width: AppConstants.iconSizeSmall,
                      height: AppConstants.iconSizeSmall,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(
                      Icons.refresh,
                      size: AppConstants.iconSizeMedium,
                    ),
              label: Text(
                provider.isChecking ? l10n.updateChecking : l10n.updateCheckNow,
              ),
            ),
            if (provider.status == UpdateCheckStatus.error)
              TextButton(
                onPressed: handleOpenReleasePage,
                child: Text(l10n.updateOpenReleasePage),
              ),
          ],
        ),
        if (statusWidget != null && !showDetails) ...[
          const SizedBox(height: AppConstants.spacingSmall),
          statusWidget,
        ],
        if (showDetails) ...[
          const SizedBox(height: AppConstants.spacingMediumSmall),
          _InlineUpdateCard(
            provider: provider,
            onOpenReleasePage: handleOpenReleasePage,
          ),
        ],
        if (skipped != null) ...[
          const SizedBox(height: AppConstants.spacingSmall),
          Wrap(
            spacing: AppConstants.spacingSmall,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l10n.updateSkippedBadge('v$skipped'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              TextButton(
                onPressed: provider.clearSkippedVersion,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(l10n.updateRestoreSkipped),
              ),
            ],
          ),
        ],
        const SizedBox(height: AppConstants.spacingMedium),
        Row(
          children: [
            Expanded(
              child: SettingItemHeader(
                title: l10n.updateAutoCheckLabel,
                titleStyle: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                helpText: l10n.updateAutoCheckHelp,
              ),
            ),
            const SizedBox(width: AppConstants.spacingSmall),
            Switch(
              value: provider.autoCheckUpdates,
              onChanged: provider.setAutoCheckUpdates,
            ),
          ],
        ),
      ],
    );
  }
}

class _InlineUpdateCard extends StatelessWidget {
  const _InlineUpdateCard({
    required this.provider,
    required this.onOpenReleasePage,
  });

  final UpdateProvider provider;
  final Future<void> Function() onOpenReleasePage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final release = provider.availableRelease;
    final asset = provider.targetAsset;
    final actionState = provider.actionState;
    final isBusy = provider.isActionBusy;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppConstants.spacingMedium),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMedium),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (release != null) ...[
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
                _ChannelChip(
                  label: _channelLabel(l10n, provider.installChannel),
                  highlighted: true,
                ),
              ],
            ),
            const SizedBox(height: AppConstants.spacingSmall),
            if (asset != null)
              _AssetSummary(asset: asset)
            else
              _StatusCallout(
                icon: Icons.info_outline,
                color: scheme.tertiary,
                text: l10n.updateNoCompatibleAsset,
              ),
            const SizedBox(height: AppConstants.spacingMediumSmall),
            Text(
              l10n.updateNotesTitle,
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppConstants.spacingExtraSmall),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(
                maxHeight: AppConstants.updateNotesInlineMaxHeight,
              ),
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
              child: SingleChildScrollView(
                child: SelectableText(
                  provider.availableReleaseNotes.isEmpty
                      ? l10n.updateNoNotes
                      : provider.availableReleaseNotes,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                ),
              ),
            ),
          ],
          if (actionState != UpdateActionState.idle) ...[
            if (release != null)
              const SizedBox(height: AppConstants.spacingMediumSmall),
            _ActionStatusSection(provider: provider),
          ],
          const SizedBox(height: AppConstants.spacingMediumSmall),
          Wrap(
            spacing: AppConstants.spacingSmall,
            runSpacing: AppConstants.spacingSmall,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ..._buildPrimaryAction(context, l10n, provider),
              if (actionState == UpdateActionState.downloading)
                OutlinedButton(
                  onPressed: provider.cancelDownload,
                  child: Text(l10n.cancel),
                ),
              if (release != null &&
                  !isBusy &&
                  actionState != UpdateActionState.readyToRestart &&
                  !provider.isCurrentUpdateSkipped)
                TextButton(
                  onPressed: provider.skipCurrentUpdate,
                  child: Text(l10n.updateSkipVersion),
                ),
              TextButton(
                onPressed: onOpenReleasePage,
                child: Text(l10n.updateOpenReleasePage),
              ),
            ],
          ),
        ],
      ),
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
          onPressed: provider.isRestarting ? null : provider.relaunchAppImage,
          icon: provider.isRestarting
              ? const SizedBox(
                  width: AppConstants.iconSizeSmall,
                  height: AppConstants.iconSizeSmall,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(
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

    if (provider.supportsDirectApply && !asset.hasSha256) {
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

class _AssetSummary extends StatelessWidget {
  const _AssetSummary({required this.asset});

  final UpdateAsset asset;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sizeLabel = CoverImageService.formatByteSize(asset.size);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.updateAssetMeta(asset.name, sizeLabel),
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppConstants.spacingExtraSmall),
        Row(
          children: [
            Icon(
              asset.hasSha256
                  ? Icons.verified_user_outlined
                  : Icons.warning_amber,
              size: AppConstants.iconSizeSmall,
              color: asset.hasSha256 ? scheme.primary : scheme.error,
            ),
            const SizedBox(width: AppConstants.spacingExtraSmall),
            Expanded(
              child: Text(
                asset.hasSha256
                    ? l10n.updateChecksumVerified
                    : l10n.updateChecksumUnavailable,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: asset.hasSha256 ? scheme.primary : scheme.error,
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
      UpdateActionState.readyToRestart => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StatusCallout(
            icon: Icons.check_circle_outline,
            color: scheme.primary,
            text: l10n.updateReadyToRestart,
          ),
          if (provider.errorKind != null) ...[
            const SizedBox(height: AppConstants.spacingSmall),
            _StatusCallout(
              icon: Icons.error_outline,
              color: scheme.error,
              text: ErrorMessageMapper.formatUpdateError(
                l10n,
                provider.errorKind!,
              ),
            ),
          ],
        ],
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
                    final ok = await provider.copyDebInstallCommand();
                    if (!ok || !context.mounted) return;
                    BragiMintSnackBar.showFloating(
                      context,
                      message: l10n.updateCommandCopied,
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      );
    }

    final savedPath = provider.downloadedFilePath ?? '';
    final text = switch (provider.installChannel) {
      InstallChannel.linuxAppImage => l10n.updateDownloadedAppImageManual(
        savedPath,
      ),
      _ => l10n.updateDownloadedPortable(savedPath),
    };
    return _StatusCallout(
      icon: Icons.check_circle_outline,
      color: scheme.primary,
      text: text,
    );
  }
}

class _ChannelChip extends StatelessWidget {
  const _ChannelChip({required this.label, this.highlighted = false});

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = highlighted
        ? scheme.secondaryContainer
        : scheme.surfaceContainerHighest;
    final fg = highlighted
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.spacingSmall,
        vertical: AppConstants.spacingTiny,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusSmall),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: highlighted ? FontWeight.w500 : FontWeight.normal,
        ),
      ),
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

String _channelLabel(AppLocalizations l10n, InstallChannel channel) =>
    switch (channel) {
      InstallChannel.windowsInstaller => l10n.updateChannelWindowsInstaller,
      InstallChannel.windowsPortable => l10n.updateChannelWindowsPortable,
      InstallChannel.linuxDeb => l10n.updateChannelLinuxDeb,
      InstallChannel.linuxAppImage => l10n.updateChannelLinuxAppImage,
      InstallChannel.linuxTarGz => l10n.updateChannelLinuxTarGz,
      InstallChannel.unsupported => l10n.updateChannelUnsupported,
    };
