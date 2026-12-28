import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/update_provider.dart';
import '../../services/update/update_service.dart';
import '../common/setting_item_header.dart';
import '../update/update_dialog.dart';
import '../update/update_ui_helpers.dart';

class UpdateSettingsSection extends StatelessWidget {
  const UpdateSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = context.watch<UpdateProvider>();
    final channelLabel = UpdateUiHelpers.channelLabel(
      l10n,
      provider.installChannel,
    );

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
        UpdateUiHelpers.errorMessage(
          l10n,
          provider.errorKind ?? UpdateErrorKind.network,
        ),
        style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
      ),
      UpdateCheckStatus.idle => null,
    };

    final lastChecked = provider.lastUpdateCheckAt;
    final skipped = provider.skippedUpdateVersion;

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
            Container(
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
                channelLabel,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        if (lastChecked != null) ...[
          const SizedBox(height: AppConstants.spacingExtraSmall),
          Text(
            l10n.updateLastChecked(
              UpdateUiHelpers.formatLastChecked(lastChecked, l10n.localeName),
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
              onPressed: provider.isChecking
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
            if (provider.hasAvailableUpdate)
              FilledButton.icon(
                onPressed: () => showUpdateDialog(context),
                icon: const Icon(
                  Icons.system_update_alt_outlined,
                  size: AppConstants.iconSizeMedium,
                ),
                label: Text(l10n.updateViewAction),
              ),
            if (provider.status == UpdateCheckStatus.error)
              TextButton(
                onPressed: provider.openReleasePage,
                child: Text(l10n.updateOpenReleasePage),
              ),
          ],
        ),
        if (statusWidget != null) ...[
          const SizedBox(height: AppConstants.spacingSmall),
          statusWidget,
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
