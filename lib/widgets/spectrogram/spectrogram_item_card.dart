import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../models/spectrogram_models.dart';
import '../../providers/spectrogram_provider.dart';

/// Builds a concise objective audio spec line from probe metadata.
String formatSpectrogramSpecs(
  AppLocalizations l10n,
  SpectrogramTrackItem item, {
  bool includeFormat = true,
}) {
  final probe = item.probeInfo;
  if (probe == null) {
    return includeFormat ? item.extension.toUpperCase() : '';
  }
  final parts = <String>[
    if (includeFormat) probe.kindLabel.toUpperCase(),
    ?SpectrogramTrackItem.formatSampleRate(probe.sampleRate),
    if (!probe.isLossy && probe.bitDepth != null) '${probe.bitDepth!}-bit',
    ?SpectrogramTrackItem.formatBitRate(probe.bitRate),
    ?SpectrogramTrackItem.formatDuration(probe.durationSeconds),
    if (probe.channels != null && probe.channels! > 0)
      switch (probe.channels!) {
        1 => l10n.spectrogramChannelMono,
        2 => l10n.spectrogramChannelStereo,
        final count => l10n.spectrogramChannelCount(count),
      },
  ];
  return parts.join(' · ');
}

/// Clickable track card in the spectrogram list view.
class SpectrogramItemCard extends StatefulWidget {
  const SpectrogramItemCard({super.key, required this.item});

  final SpectrogramTrackItem item;

  @override
  State<SpectrogramItemCard> createState() => _SpectrogramItemCardState();
}

class _SpectrogramItemCardState extends State<SpectrogramItemCard> {
  String? _requestedProbePath;
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
    _scheduleProbeIfNeeded();
  }

  @override
  void didUpdateWidget(covariant SpectrogramItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.filePath != widget.item.filePath) {
      _scheduleProbeIfNeeded();
    }
  }

  void _scheduleProbeIfNeeded() {
    final path = widget.item.filePath;
    if (_requestedProbePath == path) return;
    _requestedProbePath = path;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<SpectrogramProvider>().ensureTrackProbed(path);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final isCached = context.select<SpectrogramProvider, bool>(
      (p) => p.hasCachedSpectrogram(widget.item.filePath),
    );
    final item = widget.item;
    final specs = formatSpectrogramSpecs(l10n, item, includeFormat: false);
    final formatBadge = (item.probeInfo?.kindLabel ?? item.extension)
        .toUpperCase();

    return Card(
      margin: const EdgeInsets.symmetric(
        horizontal: AppConstants.spacingMedium,
        vertical: AppConstants.spacingExtraSmall,
      ),
      elevation: 0,
      color: _isHovered ? scheme.surfaceContainer : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMedium),
        side: BorderSide(
          color: isCached
              ? scheme.primary.withValues(alpha: _isHovered ? 0.65 : 0.45)
              : _isHovered
              ? scheme.primary.withValues(alpha: 0.35)
              : scheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMedium),
        hoverColor: Colors.transparent,
        splashColor: scheme.primary.withValues(alpha: 0.08),
        highlightColor: scheme.primary.withValues(alpha: 0.05),
        onHover: (hovered) {
          if (_isHovered != hovered) {
            setState(() => _isHovered = hovered);
          }
        },
        onTap: () =>
            context.read<SpectrogramProvider>().openTrack(item.filePath),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppConstants.spacingMedium,
            vertical: AppConstants.spacingMediumSmall,
          ),
          child: Row(
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 46),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(
                    AppConstants.borderRadiusSmall,
                  ),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  formatBadge.isEmpty ? 'AUDIO' : formatBadge,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: AppConstants.spacingMediumSmall),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: item.fileName,
                      child: Text(
                        item.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(height: AppConstants.spacingTiny),
                    Row(
                      children: [
                        if (item.isProbing) ...[
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: AppConstants.spacingExtraSmall),
                        ],
                        Expanded(
                          child: Text(
                            item.probeInfo != null
                                ? specs
                                : item.isProbing
                                ? l10n.readingMetadata
                                : (specs.isEmpty ? '—' : specs),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (isCached) ...[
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
                    l10n.spectrogramCached,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: AppConstants.spacingSmall),
              IconButton(
                tooltip: l10n.removeItem,
                icon: const Icon(
                  Icons.close,
                  size: AppConstants.iconSizeMedium,
                ),
                visualDensity: VisualDensity.compact,
                onPressed: () => context.read<SpectrogramProvider>().removeItem(
                  item.filePath,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
