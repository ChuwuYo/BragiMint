import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../models/spectrogram_models.dart';
import '../../models/spectrogram_viewport.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/spectrogram_provider.dart';
import '../../services/error_message_mapper.dart';
import '../common/app_menu_selector.dart';
import '../common/bragimint_snack_bar.dart';
import '../common/control_panel_card.dart';
import '../common/ffmpeg_binary_banner.dart';
import '../common/sort_filter_buttons.dart';
import 'spectrogram_canvas.dart';
import 'spectrogram_item_card.dart';

/// Full-width interactive spectrogram detail view with zoom, pan, keyboard
/// navigation, view controls, and PNG export.
class SpectrogramDetailView extends StatefulWidget {
  const SpectrogramDetailView({super.key});

  @override
  State<SpectrogramDetailView> createState() => _SpectrogramDetailViewState();
}

class _SpectrogramDetailViewState extends State<SpectrogramDetailView> {
  final FocusNode _focusNode = FocusNode();
  SpectrogramViewport _viewport = const SpectrogramViewport.full();
  String? _lastTrackPath;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _setViewport(SpectrogramViewport next) {
    if (next == _viewport || !mounted) return;
    setState(() => _viewport = next);
  }

  void _resetZoom() => _setViewport(const SpectrogramViewport.full());

  void _zoomIn() => _setViewport(
    _viewport.zoomAt(
      targetZoom: _viewport.zoom * AppConstants.spectrogramZoomStep,
    ),
  );

  void _zoomOut() => _setViewport(
    _viewport.zoomAt(
      targetZoom: _viewport.zoom / AppConstants.spectrogramZoomStep,
    ),
  );

  String _paletteLabel(
    AppLocalizations l10n,
    SpectrogramColorPalette palette,
  ) => switch (palette) {
    SpectrogramColorPalette.magma => l10n.spectrogramPaletteMagma,
    SpectrogramColorPalette.fire => l10n.spectrogramPaletteFire,
    SpectrogramColorPalette.viridis => l10n.spectrogramPaletteViridis,
    SpectrogramColorPalette.rainbow => l10n.spectrogramPaletteRainbow,
    SpectrogramColorPalette.intensity => l10n.spectrogramPaletteIntensity,
  };

  String _rangeLabel(AppLocalizations l10n, SpectrogramFrequencyRange range) =>
      switch (range) {
        SpectrogramFrequencyRange.full => l10n.spectrogramRangeFull,
        SpectrogramFrequencyRange.upTo24k => l10n.spectrogramRange24k,
        SpectrogramFrequencyRange.upTo20k => l10n.spectrogramRange20k,
        SpectrogramFrequencyRange.upTo16k => l10n.spectrogramRange16k,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final viewportTheme = SpectrogramCanvasStyle.resolveViewportTheme(theme);
    final canvasStyle = SpectrogramCanvasStyle.fromTheme(theme);
    final provider = context.read<SpectrogramProvider>();
    final state = context
        .select<
          SpectrogramProvider,
          ({
            SpectrogramTrackItem? track,
            int selectedIndex,
            int totalCount,
            bool hasPrevious,
            bool hasNext,
            SpectrogramColorPalette palette,
            SpectrogramFrequencyRange frequencyRange,
            SpectrogramResult? activeResult,
            bool isRendering,
            SpectrogramErrorKind? errorKind,
            String? binaryError,
            String? binaryErrorPath,
          })
        >(
          (p) => (
            track: p.selectedTrack,
            selectedIndex: p.selectedIndex,
            totalCount: p.totalFilesCount,
            hasPrevious: p.hasPreviousTrack,
            hasNext: p.hasNextTrack,
            palette: p.colorPalette,
            frequencyRange: p.frequencyRange,
            activeResult: p.activeResult,
            isRendering: p.isRendering,
            errorKind: p.renderErrorKind,
            binaryError: p.binaryError,
            binaryErrorPath: p.binaryErrorPath,
          ),
        );

    final track = state.track;
    if (track == null) return const SizedBox.shrink();

    if (_lastTrackPath != track.filePath) {
      _lastTrackPath = track.filePath;
      _viewport = const SpectrogramViewport.full();
    }

    final specs = formatSpectrogramSpecs(l10n, track);
    final zoomPercent = '${(_viewport.zoom * 100).round()}%';

    Future<void> handleExportPng() async {
      try {
        final activeResult = state.activeResult;
        Uint8List? annotatedBytes;
        if (activeResult != null) {
          final maxFreqHz = resolveSpectrogramMaxFrequencyHz(
            options: activeResult.options,
            sampleRate:
                activeResult.probeInfo?.sampleRate ??
                track.probeInfo?.sampleRate,
          );
          final durationSeconds =
              activeResult.probeInfo?.durationSeconds ??
              track.probeInfo?.durationSeconds;
          annotatedBytes = await renderAnnotatedSpectrogramPng(
            sourcePngBytes: activeResult.pngBytes,
            viewport: _viewport,
            palette: activeResult.options.palette,
            maxFreqHz: maxFreqHz,
            durationSeconds: durationSeconds,
            title: track.fileName,
            subtitle: specs,
            style: canvasStyle,
          );
        }
        final savedPath = await provider.exportCurrentPng(
          dialogTitle: l10n.spectrogramExportPng,
          pngBytesOverride: annotatedBytes,
        );
        if (!context.mounted || savedPath == null) return;
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.spectrogramExportSuccess,
        );
      } on Object catch (error) {
        if (!context.mounted) return;
        BragiMintSnackBar.showFloating(
          context,
          message:
              '${l10n.spectrogramExportFailed}: ${ErrorMessageMapper.format(error, l10n)}',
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
      if (provider.binaryPaths != null) {
        await provider.regenerateCurrent();
      }
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): provider.backToList,
        const SingleActivator(LogicalKeyboardKey.arrowLeft):
            provider.openPreviousTrack,
        const SingleActivator(LogicalKeyboardKey.arrowRight):
            provider.openNextTrack,
        const SingleActivator(LogicalKeyboardKey.equal): _zoomIn,
        const SingleActivator(LogicalKeyboardKey.equal, shift: true): _zoomIn,
        const SingleActivator(LogicalKeyboardKey.add): _zoomIn,
        const SingleActivator(LogicalKeyboardKey.numpadAdd): _zoomIn,
        const SingleActivator(LogicalKeyboardKey.minus): _zoomOut,
        const SingleActivator(LogicalKeyboardKey.numpadSubtract): _zoomOut,
        const SingleActivator(LogicalKeyboardKey.digit0): _resetZoom,
        const SingleActivator(LogicalKeyboardKey.numpad0): _resetZoom,
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        child: Material(
          color: Colors.transparent,
          child: Column(
            children: [
              // Compact top control card matching other pages
              ControlPanelCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          tooltip: l10n.spectrogramBackToList,
                          icon: const Icon(Icons.arrow_back),
                          onPressed: provider.backToList,
                        ),
                        const SizedBox(width: AppConstants.spacingExtraSmall),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Tooltip(
                                message: track.fileName,
                                child: Text(
                                  track.fileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              Text(
                                specs,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppConstants.spacingSmall),
                        IconButton(
                          tooltip: l10n.spectrogramPreviousTrack,
                          icon: const Icon(Icons.chevron_left),
                          visualDensity: VisualDensity.compact,
                          onPressed: state.hasPrevious
                              ? provider.openPreviousTrack
                              : null,
                        ),
                        Text(
                          '${state.selectedIndex + 1} / ${state.totalCount}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.spectrogramNextTrack,
                          icon: const Icon(Icons.chevron_right),
                          visualDensity: VisualDensity.compact,
                          onPressed: state.hasNext
                              ? provider.openNextTrack
                              : null,
                        ),
                        const SizedBox(
                          height: 20,
                          child: VerticalDivider(
                            width: AppConstants.spacingMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.spectrogramRegenerate,
                          icon: const Icon(Icons.refresh),
                          onPressed: state.isRendering
                              ? null
                              : provider.regenerateCurrent,
                        ),
                        const SizedBox(width: AppConstants.spacingExtraSmall),
                        FilledButton.tonalIcon(
                          onPressed:
                              state.activeResult != null &&
                                  state.errorKind == null &&
                                  !state.isRendering
                              ? handleExportPng
                              : null,
                          icon: const Icon(
                            Icons.download_outlined,
                            size: AppConstants.iconSizeMedium,
                          ),
                          label: Text(l10n.spectrogramExportPng),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppConstants.spacingSmall),
                    Wrap(
                      spacing: AppConstants.spacingSmall,
                      runSpacing: AppConstants.spacingExtraSmall,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        AppMenuSelector<SpectrogramColorPalette>(
                          value: state.palette,
                          tooltip: l10n.spectrogramPalette,
                          leadingIcon: const Icon(
                            Icons.palette_outlined,
                            size: AppConstants.iconSizeSmall,
                          ),
                          options: [
                            for (final palette
                                in SpectrogramColorPalette.values)
                              MenuOption(
                                value: palette,
                                label: _paletteLabel(l10n, palette),
                              ),
                          ],
                          onSelected: provider.setColorPalette,
                        ),
                        AppMenuSelector<SpectrogramFrequencyRange>(
                          value: state.frequencyRange,
                          tooltip: l10n.spectrogramFrequencyRange,
                          leadingIcon: const Icon(
                            Icons.tune,
                            size: AppConstants.iconSizeSmall,
                          ),
                          options: [
                            for (final range
                                in SpectrogramFrequencyRange.values)
                              MenuOption(
                                value: range,
                                label: _rangeLabel(l10n, range),
                              ),
                          ],
                          onSelected: (range) {
                            _resetZoom();
                            provider.setFrequencyRange(range);
                          },
                        ),
                        if (state.activeResult != null &&
                            state.errorKind == null)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(
                                AppConstants.borderRadiusMedium,
                              ),
                              border: Border.all(color: scheme.outlineVariant),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: l10n.spectrogramZoomOut,
                                  icon: const Icon(
                                    Icons.remove,
                                    size: AppConstants.iconSizeSmall,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: _viewport.isZoomed
                                      ? _zoomOut
                                      : null,
                                ),
                                Tooltip(
                                  message: l10n.spectrogramZoomReset,
                                  child: TextButton(
                                    onPressed: _viewport.isZoomed
                                        ? _resetZoom
                                        : null,
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      minimumSize: const Size(52, 32),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: AppConstants.spacingSmall,
                                      ),
                                      textStyle: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                    child: Text(zoomPercent),
                                  ),
                                ),
                                IconButton(
                                  tooltip: l10n.spectrogramZoomIn,
                                  icon: const Icon(
                                    Icons.add,
                                    size: AppConstants.iconSizeSmall,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed:
                                      _viewport.zoom <
                                          AppConstants.spectrogramMaxZoom
                                      ? _zoomIn
                                      : null,
                                ),
                                IconButton(
                                  tooltip: l10n.spectrogramZoomReset,
                                  icon: const Icon(
                                    Icons.fit_screen_outlined,
                                    size: AppConstants.iconSizeSmall,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: _viewport.isZoomed
                                      ? _resetZoom
                                      : null,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              // Main full-width canvas
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppConstants.spacingMedium,
                    0,
                    AppConstants.spacingMedium,
                    AppConstants.spacingMedium,
                  ),
                  child: _buildCanvasContent(
                    context: context,
                    l10n: l10n,
                    provider: provider,
                    track: track,
                    activeResult: state.activeResult,
                    isRendering: state.isRendering,
                    errorKind: state.errorKind,
                    binaryError: state.binaryError,
                    binaryErrorPath: state.binaryErrorPath,
                    viewportTheme: viewportTheme,
                    canvasStyle: canvasStyle,
                    onRefreshBinary: handleRefreshBinaryStatus,
                    onOpenDownloadPage: handleOpenDownloadPage,
                    onOpenBinaryFolder: handleOpenBinaryFolder,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildViewportFrame({
    required BuildContext context,
    required ThemeData viewportTheme,
    required SpectrogramCanvasStyle canvasStyle,
    required Widget child,
  }) {
    final hostTheme = Theme.of(context);
    final isLightHost = hostTheme.brightness == Brightness.light;
    final hostScheme = hostTheme.colorScheme;
    final viewportScheme = viewportTheme.colorScheme;
    final borderRadius = BorderRadius.circular(AppConstants.borderRadiusMedium);
    final borderColor = isLightHost
        ? viewportScheme.outlineVariant.withValues(alpha: 0.45)
        : hostScheme.outlineVariant.withValues(alpha: 0.6);

    return Container(
      decoration: BoxDecoration(
        color: canvasStyle.frameBackground,
        borderRadius: borderRadius,
        boxShadow: isLightHost
            ? [
                BoxShadow(
                  color: hostScheme.shadow.withValues(alpha: 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(color: borderColor),
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Theme(data: viewportTheme, child: child),
      ),
    );
  }

  Widget _buildCanvasContent({
    required BuildContext context,
    required AppLocalizations l10n,
    required SpectrogramProvider provider,
    required SpectrogramTrackItem track,
    required SpectrogramResult? activeResult,
    required bool isRendering,
    required SpectrogramErrorKind? errorKind,
    required String? binaryError,
    required String? binaryErrorPath,
    required ThemeData viewportTheme,
    required SpectrogramCanvasStyle canvasStyle,
    required VoidCallback onRefreshBinary,
    required VoidCallback onOpenDownloadPage,
    required VoidCallback onOpenBinaryFolder,
  }) {
    final scheme = Theme.of(context).colorScheme;

    if (errorKind == SpectrogramErrorKind.binaryMissing) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppConstants.dialogMaxWidth,
          ),
          child: FfmpegBinaryBanner(
            binaryError: binaryError ?? AppConstants.transcodeSkipBinaryMissing,
            binaryErrorPath: binaryErrorPath,
            enabled: !isRendering,
            onRefresh: onRefreshBinary,
            onConfigurePath: () => context
                .read<NavigationController>()
                .navigateToSettings(SettingsCategory.transcode),
            onOpenDownloadPage: onOpenDownloadPage,
            onOpenBinaryFolder: onOpenBinaryFolder,
          ),
        ),
      );
    }

    if (errorKind != null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: AppConstants.iconSizeExtraLarge,
                color: scheme.error,
              ),
              const SizedBox(height: AppConstants.spacingMedium),
              Text(
                ErrorMessageMapper.formatSpectrogramError(l10n, errorKind),
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(color: scheme.onSurface),
              ),
              const SizedBox(height: AppConstants.spacingLarge),
              Wrap(
                spacing: AppConstants.spacingSmall,
                runSpacing: AppConstants.spacingSmall,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: provider.regenerateCurrent,
                    icon: const Icon(Icons.refresh),
                    label: Text(l10n.spectrogramRetry),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => provider.removeItem(track.filePath),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(l10n.removeItem),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (isRendering && activeResult == null) {
      return _buildViewportFrame(
        context: context,
        viewportTheme: viewportTheme,
        canvasStyle: canvasStyle,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: AppConstants.spacingMedium),
              Text(
                l10n.spectrogramGenerating,
                style: viewportTheme.textTheme.bodyMedium?.copyWith(
                  color: viewportTheme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (activeResult == null) {
      return const SizedBox.shrink();
    }

    final maxFreqHz = resolveSpectrogramMaxFrequencyHz(
      options: activeResult.options,
      sampleRate:
          activeResult.probeInfo?.sampleRate ?? track.probeInfo?.sampleRate,
    );
    final durationSeconds =
        activeResult.probeInfo?.durationSeconds ??
        track.probeInfo?.durationSeconds;

    return _buildViewportFrame(
      context: context,
      viewportTheme: viewportTheme,
      canvasStyle: canvasStyle,
      child: Stack(
        fit: StackFit.expand,
        children: [
          SpectrogramCanvas(
            pngBytes: activeResult.pngBytes,
            viewport: _viewport,
            onViewportChanged: _setViewport,
            palette: activeResult.options.palette,
            maxFreqHz: maxFreqHz,
            durationSeconds: durationSeconds,
            onRequestFocus: _focusNode.requestFocus,
            semanticLabel: track.fileName,
            style: canvasStyle,
          ),
          if (isRendering)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }
}
