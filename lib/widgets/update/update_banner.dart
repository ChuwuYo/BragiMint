import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/update_provider.dart';
import 'update_dialog.dart';

/// Subtle, dismissible banner shown at the top of the workspace when a newer
/// release has been detected and not skipped.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final UpdateProvider provider;
    try {
      provider = context.watch<UpdateProvider>();
    } on ProviderNotFoundException {
      return const SizedBox.shrink();
    }
    if (!provider.shouldShowUpdateBanner) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final versionTag = provider.availableRelease!.version.tag;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.spacingMedium,
        AppConstants.spacingSmall,
        AppConstants.spacingMedium,
        0,
      ),
      child: Material(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMedium),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppConstants.spacingMedium,
            vertical: AppConstants.spacingSmall,
          ),
          child: Row(
            children: [
              Icon(
                Icons.system_update_alt_outlined,
                size: AppConstants.iconSizeNotice,
                color: scheme.onSecondaryContainer,
              ),
              const SizedBox(width: AppConstants.spacingSmall),
              Expanded(
                child: Text(
                  l10n.updateBannerMessage(versionTag),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSecondaryContainer,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppConstants.spacingSmall),
              FilledButton.tonal(
                onPressed: () => showUpdateDialog(context),
                child: Text(l10n.updateViewAction),
              ),
              const SizedBox(width: AppConstants.spacingExtraSmall),
              IconButton(
                tooltip: l10n.updateRemindLater,
                onPressed: provider.dismissBanner,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.close,
                  size: AppConstants.iconSizeMedium,
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
