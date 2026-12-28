import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';

/// Shared formatting and small visual helpers for update UI widgets.
abstract final class UpdateUiHelpers {
  static String channelLabel(AppLocalizations l10n, InstallChannel channel) =>
      switch (channel) {
        InstallChannel.windowsInstaller => l10n.updateChannelWindowsInstaller,
        InstallChannel.windowsPortable => l10n.updateChannelWindowsPortable,
        InstallChannel.linuxDeb => l10n.updateChannelLinuxDeb,
        InstallChannel.linuxAppImage => l10n.updateChannelLinuxAppImage,
        InstallChannel.linuxTarGz => l10n.updateChannelLinuxTarGz,
        InstallChannel.unsupported => l10n.updateChannelUnsupported,
      };

  static String formatLastChecked(String isoUtc, String localeName) {
    final dt = DateTime.tryParse(isoUtc)?.toLocal();
    if (dt == null) return isoUtc;
    return DateFormat('yyyy-MM-dd HH:mm', localeName).format(dt);
  }
}

/// Compact pill displaying the detected distribution channel.
class UpdateChannelChip extends StatelessWidget {
  const UpdateChannelChip({
    super.key,
    required this.label,
    this.highlighted = false,
  });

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
