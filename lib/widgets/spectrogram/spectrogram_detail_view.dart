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

typedef SpectrogramPngAnnotator =
    Future<Uint8List?> Function({
      required Uint8List sourcePngBytes,
      required SpectrogramViewport viewport,
      required SpectrogramColorPalette palette,
      required double? maxFreqHz,
      double? durationSeconds,
      required String title,
      required String subtitle,
      SpectrogramCanvasStyle style,
    });

/// Full-width interactive spectrogram detail view with zoom, pan, keyboard
/// navigation, view controls, and PNG export.
class SpectrogramDetailView extends StatefulWidget {
  const SpectrogramDetailView({super.key, this.annotatePngOverride});

  @visibleForTesting
  final SpectrogramPngAnnotator? annotatePngOverride;

  @override
  State<SpectrogramDetailView> createState() => _SpectrogramDetailViewState();
}

class _SpectrogramDetailViewState extends State<SpectrogramDetailView> {
  final FocusNode _focusNode = FocusNode();
  SpectrogramViewport _viewport = const SpectrogramViewport.full();
  String? _lastTrackPath;
  bool _isExporting = false;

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

  ({double? maxFreqHz, double? durationSeconds}) _resolveMetrics(
    SpectrogramTrackItem track,
    SpectrogramResult result,
  ) {
    final maxFreqHz = resolveSpectrogramMaxFrequencyHz(
      options: result.options,
      sampleRate: result.probeInfo?.sampleRate ?? track.probeInfo?.sampleRate,
    );
    final durationSeconds =
        result.probeInfo?.durationSeconds ?? track.probeInfo?.durationSeconds;
    return (maxFreqHz: maxFreqHz, durationSeconds: durationSeconds);
  }

  Future<void> _handleExportPng({
    required SpectrogramProvider provider,
    required AppLocalizations l10n,
    required SpectrogramTrackItem track,
    required String specs,
    required SpectrogramResult? activeResult,
    required SpectrogramCanvasStyle canvasStyle,
  }) async {
    if (_isExporting || activeResult == null) return;
    _isExporting = true;
    try {
      final metrics = _resolveMetrics(track, activeResult);
      final annotate =
          widget.annotatePngOverride ?? renderAnnotatedSpectrogramPng;
      final annotatedBytes = await annotate(
        sourcePngBytes: activeResult.pngBytes,
        viewport: _viewport,
        palette: activeResult.options.palette,
        maxFreqHz: metrics.maxFreqHz,
        durationSeconds: metrics.durationSeconds,
        title: track.fileName,
        subtitle: specs,
        style: canvasStyle,
      );
      if (!mounted || !identical(provider.activeResult, activeResult)) return;
      final savedPath = await provider.exportCurrentPng(
        dialogTitle: l10n.spectrogramExportPng,
        pngBytesOverride: annotatedBytes,
        expectedResult: activeResult,
      );
      if (!mounted || savedPath == null) return;
      BragiMintSnackBar.showFloating(
        context,
        message: l10n.spectrogramExportSuccess,
      );
    } on Object catch (error) {
      if (!mounted) return;
      BragiMintSnackBar.showFloating(
        context,
        message:
            '${l10n.spectrogramExportFailed}: ${ErrorMessageMapper.format(error, l10n)}',
      );
    } finally {
      _isExporting = false;
    }
  }

  Future<void> _handleOpenDownloadPage(
    SpectrogramProvider provider,
    AppLocalizations l10n,
  ) async {
    final ok = await provider.ffmpegProvider.openBinaryDownloadPage();
    if (!mounted) return;
    BragiMintSnackBar.showFloating(
      context,
      message: ok
          ? l10n.ffmpegOpenDownloadPageSuccess
          : l10n.ffmpegOpenDownloadPageFailed,
    );
  }

  Future<void> _handleOpenBinaryFolder(
    SpectrogramProvider provider,
    AppLocalizations l10n,
  ) async {
    final ok = await provider.ffmpegProvider.openBinaryFolder();
    if (!mounted) return;
    BragiMintSnackBar.showFloating(
      context,
      message: ok
          ? l10n.ffmpegOpenBinaryFolderSuccess
          : l10n.ffmpegOpenBinaryFolderFailed,
    );
  }

  Future<void> _handleRefreshBinaryStatus(
    SpectrogramProvider provider,
    AppLocalizations l10n,
  ) async {
    await provider.refreshBinaryStatus(validateCustom: true);
    if (!mounted) return;
    final message = ErrorMessageMapper.formatBinaryRefreshMessage(
      l10n,
      provider.binaryErrorKind,
    );
    BragiMintSnackBar.showFloating(context, message: message);
    if (provider.binaryPaths != null) {
      await provider.regenerateCurrent();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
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
    final canExport =
        state.activeResult != null &&
        state.errorKind == null &&
        !state.isRendering;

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
              _SpectrogramDetailHeader(
                trackName: track.fileName,
                specs: specs,
                selectedIndex: state.selectedIndex,
                totalCount: state.totalCount,
                hasPrevious: state.hasPrevious,
                hasNext: state.hasNext,
                isRendering: state.isRendering,
                canExport: canExport,
                showZoomControls:
                    state.activeResult != null && state.errorKind == null,
                palette: state.palette,
                frequencyRange: state.frequencyRange,
                viewport: _viewport,
                onBack: provider.backToList,
                onPrevious: provider.openPreviousTrack,
                onNext: provider.openNextTrack,
                onRegenerate: provider.regenerateCurrent,
                onExport: () => _handleExportPng(
                  provider: provider,
                  l10n: l10n,
                  track: track,
                  specs: specs,
                  activeResult: state.activeResult,
                  canvasStyle: canvasStyle,
                ),
                onPaletteChanged: provider.setColorPalette,
                onFrequencyRangeChanged: (range) {
                  _resetZoom();
                  provider.setFrequencyRange(range);
                },
                onZoomIn: _zoomIn,
                onZoomOut: _zoomOut,
                onZoomReset: _resetZoom,
              ),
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
                    onRefreshBinary: () =>
                        _handleRefreshBinaryStatus(provider, l10n),
                    onOpenDownloadPage: () =>
                        _handleOpenDownloadPage(provider, l10n),
                    onOpenBinaryFolder: () =>
                        _handleOpenBinaryFolder(provider, l10n),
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
            binaryError: binaryError ?? AppConstants.ffmpegBinaryMissing,
            binaryErrorPath: binaryErrorPath,
            enabled: !isRendering,
            onRefresh: onRefreshBinary,
            onConfigurePath: () => context
                .read<NavigationController>()
                .navigateToSettings(SettingsCategory.ffmpeg),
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

    final metrics = _resolveMetrics(track, activeResult);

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
            maxFreqHz: metrics.maxFreqHz,
            durationSeconds: metrics.durationSeconds,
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

class _SpectrogramDetailHeader extends StatelessWidget {
  const _SpectrogramDetailHeader({
    required this.trackName,
    required this.specs,
    required this.selectedIndex,
    required this.totalCount,
    required this.hasPrevious,
    required this.hasNext,
    required this.isRendering,
    required this.canExport,
    required this.showZoomControls,
    required this.palette,
    required this.frequencyRange,
    required this.viewport,
    required this.onBack,
    required this.onPrevious,
    required this.onNext,
    required this.onRegenerate,
    required this.onExport,
    required this.onPaletteChanged,
    required this.onFrequencyRangeChanged,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onZoomReset,
  });

  final String trackName;
  final String specs;
  final int selectedIndex;
  final int totalCount;
  final bool hasPrevious;
  final bool hasNext;
  final bool isRendering;
  final bool canExport;
  final bool showZoomControls;
  final SpectrogramColorPalette palette;
  final SpectrogramFrequencyRange frequencyRange;
  final SpectrogramViewport viewport;
  final VoidCallback onBack;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onRegenerate;
  final VoidCallback onExport;
  final ValueChanged<SpectrogramColorPalette> onPaletteChanged;
  final ValueChanged<SpectrogramFrequencyRange> onFrequencyRangeChanged;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomReset;

  String _paletteLabel(AppLocalizations l10n, SpectrogramColorPalette value) =>
      switch (value) {
        SpectrogramColorPalette.magma => l10n.spectrogramPaletteMagma,
        SpectrogramColorPalette.fire => l10n.spectrogramPaletteFire,
        SpectrogramColorPalette.viridis => l10n.spectrogramPaletteViridis,
        SpectrogramColorPalette.rainbow => l10n.spectrogramPaletteRainbow,
        SpectrogramColorPalette.intensity => l10n.spectrogramPaletteIntensity,
      };

  String _rangeLabel(AppLocalizations l10n, SpectrogramFrequencyRange value) =>
      switch (value) {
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
    final zoomPercent = '${(viewport.zoom * 100).round()}%';

    return ControlPanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final backButton = IconButton(
                tooltip: l10n.spectrogramBackToList,
                icon: const Icon(Icons.arrow_back),
                onPressed: onBack,
              );
              final titleColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: trackName,
                    child: Text(
                      trackName,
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
              );
              final trackNavCluster = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: l10n.spectrogramPreviousTrack,
                    icon: const Icon(Icons.chevron_left),
                    visualDensity: VisualDensity.compact,
                    onPressed: hasPrevious ? onPrevious : null,
                  ),
                  Text(
                    '${selectedIndex + 1} / $totalCount',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.spectrogramNextTrack,
                    icon: const Icon(Icons.chevron_right),
                    visualDensity: VisualDensity.compact,
                    onPressed: hasNext ? onNext : null,
                  ),
                ],
              );
              final refreshButton = IconButton(
                tooltip: l10n.spectrogramRegenerate,
                icon: const Icon(Icons.refresh),
                onPressed: isRendering ? null : onRegenerate,
              );
              final exportButton = FilledButton.tonalIcon(
                onPressed: canExport ? onExport : null,
                icon: const Icon(
                  Icons.download_outlined,
                  size: AppConstants.iconSizeMedium,
                ),
                label: Text(l10n.spectrogramExportPng),
              );
              final isCompact =
                  constraints.maxWidth <
                  AppConstants.spectrogramHeaderCompactMaxWidth;
              if (!isCompact) {
                return Row(
                  children: [
                    backButton,
                    const SizedBox(width: AppConstants.spacingExtraSmall),
                    Expanded(child: titleColumn),
                    const SizedBox(width: AppConstants.spacingSmall),
                    trackNavCluster,
                    const SizedBox(
                      height: 20,
                      child: VerticalDivider(width: AppConstants.spacingMedium),
                    ),
                    refreshButton,
                    const SizedBox(width: AppConstants.spacingExtraSmall),
                    exportButton,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      backButton,
                      const SizedBox(width: AppConstants.spacingExtraSmall),
                      Expanded(child: titleColumn),
                    ],
                  ),
                  const SizedBox(height: AppConstants.spacingSmall),
                  Wrap(
                    spacing: AppConstants.spacingSmall,
                    runSpacing: AppConstants.spacingExtraSmall,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [trackNavCluster, refreshButton, exportButton],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: AppConstants.spacingSmall),
          Wrap(
            spacing: AppConstants.spacingSmall,
            runSpacing: AppConstants.spacingExtraSmall,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppMenuSelector<SpectrogramColorPalette>(
                value: palette,
                tooltip: l10n.spectrogramPalette,
                leadingIcon: const Icon(
                  Icons.palette_outlined,
                  size: AppConstants.iconSizeSmall,
                ),
                options: [
                  for (final option in SpectrogramColorPalette.values)
                    MenuOption(
                      value: option,
                      label: _paletteLabel(l10n, option),
                    ),
                ],
                onSelected: onPaletteChanged,
              ),
              AppMenuSelector<SpectrogramFrequencyRange>(
                value: frequencyRange,
                tooltip: l10n.spectrogramFrequencyRange,
                leadingIcon: const Icon(
                  Icons.tune,
                  size: AppConstants.iconSizeSmall,
                ),
                options: [
                  for (final option in SpectrogramFrequencyRange.values)
                    MenuOption(value: option, label: _rangeLabel(l10n, option)),
                ],
                onSelected: onFrequencyRangeChanged,
              ),
              if (showZoomControls)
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
                        onPressed: viewport.isZoomed ? onZoomOut : null,
                      ),
                      Tooltip(
                        message: l10n.spectrogramZoomReset,
                        child: TextButton(
                          onPressed: viewport.isZoomed ? onZoomReset : null,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            minimumSize: const Size(52, 32),
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppConstants.spacingSmall,
                            ),
                            textStyle: theme.textTheme.labelMedium?.copyWith(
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
                            viewport.zoom < AppConstants.spectrogramMaxZoom
                            ? onZoomIn
                            : null,
                      ),
                      IconButton(
                        tooltip: l10n.spectrogramZoomReset,
                        icon: const Icon(
                          Icons.fit_screen_outlined,
                          size: AppConstants.iconSizeSmall,
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: viewport.isZoomed ? onZoomReset : null,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
