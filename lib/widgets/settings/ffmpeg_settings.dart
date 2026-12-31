import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/ffmpeg_binary_provider.dart';
import '../../services/cover_image_service.dart';
import '../../services/error_message_mapper.dart';
import '../../services/ffmpeg_binary_service.dart';
import '../../services/ffmpeg_installer_service.dart';
import '../common/bragimint_snack_bar.dart';
import '../common/selectable_card.dart';
import '../common/setting_item_header.dart';
import '../common/status_callout.dart';

class FfmpegSettings extends StatelessWidget {
  const FfmpegSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final provider = context.watch<FfmpegBinaryProvider>();
    final readProvider = context.read<FfmpegBinaryProvider>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bodyStyle = theme.textTheme.bodyLarge?.copyWith(
      fontWeight: FontWeight.w500,
    );
    final controlsLocked = provider.isLocked;
    final ffmpegStatus = provider.ffmpegStatus;
    final ffprobeStatus = provider.ffprobeStatus;
    final linuxCommand = provider.linuxInstallCommand;
    final missingCapabilities =
        ffmpegStatus.capabilities?.missingCapabilities ?? const <String>[];
    final hasFoundBoth = ffmpegStatus.isFound && ffprobeStatus.isFound;

    Future<void> showPickResult(CustomBinaryPickResult result) async {
      if (!context.mounted || result == CustomBinaryPickResult.cancelled) {
        return;
      }
      final message = switch (result) {
        CustomBinaryPickResult.applied => l10n.ffmpegCustomBinaryApplied,
        CustomBinaryPickResult.invalidBinary => l10n.ffmpegCustomBinaryInvalid,
        CustomBinaryPickResult.notFoundInFolder =>
          l10n.ffmpegCustomBinaryNotFoundInFolder,
        CustomBinaryPickResult.incompleteFolder =>
          l10n.ffmpegCustomBinaryIncompleteFolder,
        CustomBinaryPickResult.cancelled => '',
      };
      BragiMintSnackBar.showFloating(context, message: message);
    }

    Future<void> handleRefresh() async {
      readProvider.clearInstallFeedback();
      await readProvider.refreshBinaryStatus(force: true);
      if (!context.mounted) return;
      final message = ErrorMessageMapper.formatBinaryRefreshMessage(
        l10n,
        readProvider.binaryErrorKind,
      );
      BragiMintSnackBar.showFloating(context, message: message);
    }

    Future<void> runBooleanAction(
      Future<bool> Function() action, {
      required String successMessage,
      required String failureMessage,
    }) async {
      final ok = await action();
      if (!context.mounted) return;
      BragiMintSnackBar.showFloating(
        context,
        message: ok ? successMessage : failureMessage,
      );
    }

    String sourceLabel(FfmpegBinarySource source) => switch (source) {
      FfmpegBinarySource.custom => l10n.ffmpegBinarySourceCustom,
      FfmpegBinarySource.bundled => l10n.ffmpegBinarySourceBundled,
      FfmpegBinarySource.systemPath => l10n.ffmpegBinarySourceSystemPath,
    };

    String statusLabelFor(FfmpegToolStatus status) {
      if (status.isInvalid) return l10n.ffmpegBinarySourceInvalid;
      if (status.isFound) return sourceLabel(status.source!);
      return l10n.ffmpegBinarySourceMissing;
    }

    Widget buildBinaryRow({
      required String toolLabel,
      required FfmpegToolStatus status,
    }) {
      final isError = !status.isFound;
      final effectivePath = status.path;
      final labelWidget = ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: AppConstants.binaryToolLabelWidth,
        ),
        child: Text(
          toolLabel,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      final pathWidget = Tooltip(
        message: effectivePath ?? '',
        child: Text(
          effectivePath ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: isError ? scheme.error : scheme.onSurfaceVariant,
          ),
        ),
      );
      final versionBadge = status.isFound && status.version != null
          ? Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.spacingSmall,
                vertical: AppConstants.spacingTiny,
              ),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(
                  AppConstants.borderRadiusSmall,
                ),
              ),
              child: Text(
                l10n.ffmpegVersionLabel(status.version!),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFamily: AppConstants.monospaceFontFamily,
                ),
              ),
            )
          : null;
      final statusWidget = Text(
        statusLabelFor(status),
        style: theme.textTheme.labelMedium?.copyWith(
          color: isError ? scheme.error : scheme.primary,
          fontWeight: FontWeight.w600,
        ),
      );
      final openFolderButton = status.isFound && effectivePath != null
          ? IconButton(
              tooltip: l10n.ffmpegOpenContainingFolder,
              icon: const Icon(
                Icons.folder_open_outlined,
                size: AppConstants.iconSizeSmall,
              ),
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: controlsLocked
                  ? null
                  : () => runBooleanAction(
                      () => readProvider.openBinaryContainingFolder(
                        effectivePath,
                      ),
                      successMessage: l10n.ffmpegOpenContainingFolderSuccess,
                      failureMessage: l10n.ffmpegOpenContainingFolderFailed,
                    ),
            )
          : null;

      return Padding(
        padding: const EdgeInsets.only(top: AppConstants.spacingSmall),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isCompact =
                constraints.maxWidth <
                AppConstants.ffmpegBinaryRowCompactMaxWidth;
            if (!isCompact) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  labelWidget,
                  const SizedBox(width: AppConstants.spacingSmall),
                  Expanded(child: pathWidget),
                  if (versionBadge != null) ...[
                    const SizedBox(width: AppConstants.spacingSmall),
                    versionBadge,
                  ],
                  const SizedBox(width: AppConstants.spacingSmall),
                  statusWidget,
                  if (openFolderButton != null) ...[
                    const SizedBox(width: AppConstants.spacingExtraSmall),
                    openFolderButton,
                  ],
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppConstants.spacingSmall,
                  runSpacing: AppConstants.spacingExtraSmall,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    labelWidget,
                    ?versionBadge,
                    statusWidget,
                    ?openFolderButton,
                  ],
                ),
                if (effectivePath != null && effectivePath.isNotEmpty) ...[
                  const SizedBox(height: AppConstants.spacingTiny),
                  pathWidget,
                ],
              ],
            );
          },
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingItemHeader(
          title: l10n.ffmpegToolchainTitle,
          helpText: l10n.ffmpegToolchainHelp,
          titleStyle: bodyStyle,
          trailing: provider.isValidatingBinary || provider.isRefreshing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
        ),
        buildBinaryRow(
          toolLabel: AppConstants.ffmpegBaseName,
          status: ffmpegStatus,
        ),
        buildBinaryRow(
          toolLabel: AppConstants.ffprobeBaseName,
          status: ffprobeStatus,
        ),
        if (missingCapabilities.isNotEmpty) ...[
          const SizedBox(height: AppConstants.spacingSmall),
          StatusCallout(
            icon: Icons.warning_amber_outlined,
            color: scheme.tertiary,
            text: l10n.ffmpegCapabilitiesMissing(
              missingCapabilities.join(', '),
            ),
          ),
        ],
        const SizedBox(height: AppConstants.spacingMedium),
        SelectableOptionChips<FfmpegSourceMode>(
          values: FfmpegSourceMode.values,
          selected: provider.hasCustomBinaryPath ? null : provider.sourceMode,
          enabled: !controlsLocked,
          labelBuilder: (mode) => switch (mode) {
            FfmpegSourceMode.auto => l10n.ffmpegSourceModeAuto,
            FfmpegSourceMode.systemPath => l10n.ffmpegSourceModeSystemPath,
          },
          onSelected: readProvider.setSourceMode,
        ),
        const SizedBox(height: AppConstants.spacingMedium),
        if (provider.supportsOneClickInstall) ...[
          _buildWindowsInstallSection(
            context,
            l10n,
            provider,
            readProvider,
            controlsLocked,
            hasFoundBoth: hasFoundBoth,
            hasMissingCapabilities: missingCapabilities.isNotEmpty,
          ),
          const SizedBox(height: AppConstants.spacingMedium),
        ] else if (linuxCommand != null) ...[
          Text(
            l10n.ffmpegInstallLinuxHint,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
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
                    linuxCommand,
                    style: theme.textTheme.bodySmall?.copyWith(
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
                    final ok = await readProvider.copyLinuxInstallCommand();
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
          const SizedBox(height: AppConstants.spacingMedium),
        ],
        Wrap(
          spacing: AppConstants.spacingSmall,
          runSpacing: AppConstants.spacingSmall,
          children: [
            OutlinedButton.icon(
              onPressed: controlsLocked
                  ? null
                  : () async => showPickResult(
                      await readProvider.pickAndSetCustomBinaryFolder(),
                    ),
              icon: const Icon(Icons.folder_open),
              label: Text(l10n.ffmpegPickBinaryFolder),
            ),
            OutlinedButton.icon(
              onPressed: controlsLocked
                  ? null
                  : () async => showPickResult(
                      await readProvider.pickAndSetCustomFfmpeg(),
                    ),
              icon: const Icon(Icons.file_open_outlined),
              label: Text(l10n.ffmpegPickFfmpeg),
            ),
            OutlinedButton.icon(
              onPressed: controlsLocked
                  ? null
                  : () async => showPickResult(
                      await readProvider.pickAndSetCustomFfprobe(),
                    ),
              icon: const Icon(Icons.file_open_outlined),
              label: Text(l10n.ffmpegPickFfprobe),
            ),
            OutlinedButton.icon(
              onPressed: controlsLocked ? null : handleRefresh,
              icon: const Icon(Icons.refresh),
              label: Text(l10n.ffmpegRefreshBinary),
            ),
            OutlinedButton.icon(
              onPressed: controlsLocked
                  ? null
                  : () => runBooleanAction(
                      readProvider.openBinaryDownloadPage,
                      successMessage: l10n.ffmpegOpenDownloadPageSuccess,
                      failureMessage: l10n.ffmpegOpenDownloadPageFailed,
                    ),
              icon: const Icon(Icons.open_in_new),
              label: Text(l10n.ffmpegOpenDownloadPage),
            ),
            OutlinedButton.icon(
              onPressed: controlsLocked
                  ? null
                  : () => runBooleanAction(
                      readProvider.openBinaryFolder,
                      successMessage: l10n.ffmpegOpenBinaryFolderSuccess,
                      failureMessage: l10n.ffmpegOpenBinaryFolderFailed,
                    ),
              icon: const Icon(Icons.folder_outlined),
              label: Text(l10n.ffmpegOpenBinaryFolder),
            ),
            if (provider.hasBundledBinary)
              TextButton.icon(
                onPressed: controlsLocked
                    ? null
                    : () => runBooleanAction(
                        readProvider.removeBundledBinaries,
                        successMessage: l10n.ffmpegRemoveBundledSuccess,
                        failureMessage: l10n.ffmpegRemoveBundledFailed,
                      ),
                icon: const Icon(Icons.delete_outline),
                label: Text(l10n.ffmpegRemoveBundledButton),
              ),
            if (provider.hasCustomBinaryPath)
              TextButton.icon(
                onPressed: controlsLocked
                    ? null
                    : readProvider.resetCustomBinaryPaths,
                icon: const Icon(Icons.restart_alt),
                label: Text(l10n.ffmpegResetBinaryPaths),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildWindowsInstallSection(
    BuildContext context,
    AppLocalizations l10n,
    FfmpegBinaryProvider provider,
    FfmpegBinaryProvider readProvider,
    bool controlsLocked, {
    required bool hasFoundBoth,
    required bool hasMissingCapabilities,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preferChinaMirror =
        Localizations.localeOf(context).languageCode.toLowerCase() == 'zh';
    final state = provider.installState;
    final needsUrgentInstall = !hasFoundBoth || hasMissingCapabilities;
    final installLabel = provider.hasBundledBinary
        ? l10n.ffmpegReinstallButton
        : !hasFoundBoth
        ? l10n.ffmpegInstallButton
        : l10n.ffmpegDownloadBundledButton;
    final showStatusCallout =
        state != FfmpegInstallState.idle &&
        state != FfmpegInstallState.cancelled;

    void startInstall() =>
        readProvider.startOneClickInstall(preferChinaMirror: preferChinaMirror);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppConstants.spacingSmall,
          runSpacing: AppConstants.spacingSmall,
          children: [
            if (!provider.isInstalling)
              if (needsUrgentInstall)
                FilledButton.tonalIcon(
                  onPressed: controlsLocked ? null : startInstall,
                  icon: const Icon(Icons.download_outlined),
                  label: Text(installLabel),
                )
              else
                OutlinedButton.icon(
                  onPressed: controlsLocked ? null : startInstall,
                  icon: const Icon(Icons.download_outlined),
                  label: Text(installLabel),
                ),
            if (provider.isInstalling)
              OutlinedButton(
                onPressed: () {
                  if (readProvider.cancelInstall()) {
                    BragiMintSnackBar.showFloating(
                      context,
                      message: l10n.ffmpegInstallCancelled,
                    );
                  }
                },
                child: Text(l10n.cancel),
              ),
          ],
        ),
        if (showStatusCallout) ...[
          const SizedBox(height: AppConstants.spacingSmall),
          switch (state) {
            FfmpegInstallState.idle ||
            FfmpegInstallState.cancelled => const SizedBox.shrink(),
            FfmpegInstallState.fetchingChecksum => StatusCallout(
              icon: Icons.security_outlined,
              color: scheme.primary,
              text: l10n.ffmpegInstallFetchingChecksum,
              showSpinner: true,
            ),
            FfmpegInstallState.downloading => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: provider.totalBytes > 0
                      ? provider.installProgress
                      : null,
                  borderRadius: BorderRadius.circular(
                    AppConstants.progressBorderRadius,
                  ),
                ),
                const SizedBox(height: AppConstants.spacingExtraSmall),
                Text(
                  l10n.ffmpegInstallDownloadingProgress(
                    CoverImageService.formatByteSize(provider.downloadedBytes),
                    CoverImageService.formatByteSize(provider.totalBytes),
                  ),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            FfmpegInstallState.verifying => StatusCallout(
              icon: Icons.verified_user_outlined,
              color: scheme.primary,
              text: l10n.ffmpegInstallVerifying,
              showSpinner: true,
            ),
            FfmpegInstallState.extracting => StatusCallout(
              icon: Icons.unarchive_outlined,
              color: scheme.primary,
              text: l10n.ffmpegInstallExtracting,
              showSpinner: true,
            ),
            FfmpegInstallState.validating => StatusCallout(
              icon: Icons.check_circle_outline,
              color: scheme.primary,
              text: l10n.ffmpegInstallValidating,
              showSpinner: true,
            ),
            FfmpegInstallState.installed => StatusCallout(
              icon: Icons.check_circle_outline,
              color: scheme.primary,
              text: l10n.ffmpegInstallSuccess,
              onDismiss: readProvider.clearInstallFeedback,
              dismissTooltip: l10n.close,
            ),
            FfmpegInstallState.error => StatusCallout(
              icon: Icons.error_outline,
              color: scheme.error,
              text: ErrorMessageMapper.formatFfmpegInstallError(
                l10n,
                provider.installErrorKind ?? FfmpegInstallErrorKind.network,
              ),
              onDismiss: readProvider.clearInstallFeedback,
              dismissTooltip: l10n.close,
            ),
          },
        ],
      ],
    );
  }
}
