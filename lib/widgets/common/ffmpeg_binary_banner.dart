import 'package:flutter/material.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../services/error_message_mapper.dart';

/// Reusable banner shown when `ffmpeg` or `ffprobe` is missing or invalid.
class FfmpegBinaryBanner extends StatelessWidget {
  const FfmpegBinaryBanner({
    super.key,
    required this.binaryError,
    this.binaryErrorPath,
    this.enabled = true,
    required this.onRefresh,
    required this.onConfigurePath,
    required this.onOpenDownloadPage,
    required this.onOpenBinaryFolder,
  });

  final String binaryError;
  final String? binaryErrorPath;
  final bool enabled;
  final VoidCallback onRefresh;
  final VoidCallback onConfigurePath;
  final VoidCallback onOpenDownloadPage;
  final VoidCallback onOpenBinaryFolder;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final message =
        ErrorMessageMapper.formatBinaryErrorKey(l10n, binaryError) ??
        binaryError;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppConstants.spacingMediumSmall),
      decoration: BoxDecoration(
        color: colorScheme.error.withValues(
          alpha: AppConstants.bannerErrorBackgroundAlpha,
        ),
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMedium),
        border: Border.all(
          color: colorScheme.error.withValues(
            alpha: AppConstants.bannerErrorBorderAlpha,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.error_outline,
                size: AppConstants.iconSizeNotice,
                color: colorScheme.error,
              ),
              const SizedBox(width: AppConstants.spacingSmall),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message,
                      style: TextStyle(
                        color: colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (binaryError == AppConstants.transcodeSkipBinaryMissing)
                      Text(
                        ErrorMessageMapper.formatBinaryMissingHint(l10n),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colorScheme.error,
                        ),
                      ),
                    if (binaryErrorPath != null)
                      Tooltip(
                        message: binaryErrorPath!,
                        child: Text(
                          binaryErrorPath!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.error),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppConstants.spacingSmall),
          Wrap(
            spacing: AppConstants.spacingSmall,
            runSpacing: AppConstants.spacingSmall,
            children: [
              for (final (icon, label, action) in [
                (Icons.refresh, l10n.transcodeRefreshBinary, onRefresh),
                (
                  Icons.settings_outlined,
                  l10n.transcodeConfigureBinaryPath,
                  onConfigurePath,
                ),
                (
                  Icons.open_in_new,
                  l10n.transcodeOpenDownloadPage,
                  onOpenDownloadPage,
                ),
                (
                  Icons.folder_open,
                  l10n.transcodeOpenBinaryFolder,
                  onOpenBinaryFolder,
                ),
              ])
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colorScheme.error,
                    side: BorderSide(
                      color: colorScheme.error.withValues(
                        alpha: AppConstants.bannerErrorButtonBorderAlpha,
                      ),
                    ),
                  ),
                  onPressed: enabled ? action : null,
                  icon: Icon(icon),
                  label: Text(label),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
