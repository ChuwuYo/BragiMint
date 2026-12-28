import 'package:intl/intl.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../services/update/update_service.dart';

/// Shared formatting helpers for update UI widgets.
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

  static String errorMessage(AppLocalizations l10n, UpdateErrorKind kind) =>
      switch (kind) {
        UpdateErrorKind.network => l10n.updateErrorNetwork,
        UpdateErrorKind.rateLimited => l10n.updateErrorRateLimited,
        UpdateErrorKind.invalidResponse => l10n.updateErrorInvalidResponse,
        UpdateErrorKind.noCompatibleAsset => l10n.updateErrorNoCompatibleAsset,
        UpdateErrorKind.unsafeUrl => l10n.updateErrorUnsafeUrl,
        UpdateErrorKind.tooManyRedirects => l10n.updateErrorTooManyRedirects,
        UpdateErrorKind.tooLarge => l10n.updateErrorTooLarge,
        UpdateErrorKind.timeout => l10n.updateErrorTimeout,
        UpdateErrorKind.checksumMissing => l10n.updateErrorChecksumMissing,
        UpdateErrorKind.checksumMismatch => l10n.updateErrorChecksumMismatch,
        UpdateErrorKind.fileSystem => l10n.updateErrorFileSystem,
        UpdateErrorKind.launchFailed => l10n.updateErrorLaunchFailed,
        UpdateErrorKind.cancelled => l10n.updateDownloadCancelled,
      };

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024;
      unitIndex++;
    }
    return unitIndex == 0
        ? '${value.round()} ${units[unitIndex]}'
        : '${value.toStringAsFixed(1)} ${units[unitIndex]}';
  }

  static String formatLastChecked(String isoUtc, String localeName) {
    final dt = DateTime.tryParse(isoUtc)?.toLocal();
    if (dt == null) return isoUtc;
    return DateFormat('yyyy-MM-dd HH:mm', localeName).format(dt);
  }
}
