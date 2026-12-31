import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/theme_provider.dart';
import '../common/setting_item_header.dart';

class FontScaleSelector extends StatefulWidget {
  const FontScaleSelector({super.key});

  @override
  State<FontScaleSelector> createState() => _FontScaleSelectorState();
}

class _FontScaleSelectorState extends State<FontScaleSelector> {
  double? _draftScale;
  double? _lastAppliedScale;

  void _applyScale(double draftScale) {
    context.read<ThemeController>().setFontScale(draftScale);
  }

  void _restoreDefault() {
    final controller = context.read<ThemeController>();
    if (!controller.isDefaultFontScale) {
      controller.resetFontScale();
    } else if (_draftScale != AppConstants.defaultFontScale) {
      setState(() => _draftScale = AppConstants.defaultFontScale);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final appliedScale = context.select<ThemeController, double>(
      (controller) => controller.fontScale,
    );
    final isDefaultApplied = context.select<ThemeController, bool>(
      (controller) => controller.isDefaultFontScale,
    );
    if (_lastAppliedScale != appliedScale) {
      _lastAppliedScale = appliedScale;
      _draftScale = appliedScale;
    }
    final draftScale = _draftScale ?? appliedScale;
    final hasPendingChanges = draftScale != appliedScale;
    final canRestoreDefault =
        !isDefaultApplied || draftScale != AppConstants.defaultFontScale;
    final draftPercent = (draftScale * 100).round();
    final minPercent = AppConstants.fontScaleMinPercent;
    final maxPercent = AppConstants.fontScaleMaxPercent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingItemHeader(title: l10n.fontScale, helpText: l10n.fontScaleHelp),
        const SizedBox(height: AppConstants.spacingMediumSmall),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppConstants.spacingMedium),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(
              AppConstants.borderRadiusMedium,
            ),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppConstants.spacingSmall,
                  runSpacing: AppConstants.spacingExtraSmall,
                  children: [
                    Text(
                      l10n.fontScalePreviewTitle,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasPendingChanges) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(
                                AppConstants.borderRadiusSmall,
                              ),
                            ),
                            child: Text(
                              l10n.fontScalePending,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppConstants.spacingSmall),
                        ],
                        Text(
                          '$draftPercent%',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: hasPendingChanges
                                ? scheme.primary
                                : scheme.onSurface,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppConstants.spacingSmall),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(
                  minHeight: AppConstants.fontScalePreviewMinHeight,
                ),
                padding: const EdgeInsets.all(AppConstants.spacingMediumSmall),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(
                    AppConstants.borderRadiusSmall,
                  ),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                ),
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: AppTextScaler.compose(
                      MediaQuery.of(context).textScaler,
                      draftScale,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        l10n.fontScalePreviewHeading,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: AppConstants.spacingExtraSmall),
                      Text(
                        l10n.fontPreviewSample,
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: AppConstants.spacingExtraSmall),
                      Text(
                        l10n.fontScalePreviewCaption,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppConstants.spacingSmall),
              Slider(
                value: draftScale,
                min: AppConstants.fontScaleMin,
                max: AppConstants.fontScaleMax,
                divisions: AppConstants.fontScaleDivisions,
                label: '$draftPercent%',
                semanticFormatterCallback: (v) =>
                    '${(AppConstants.normalizeFontScale(v) * 100).round()}%',
                onChanged: (value) {
                  setState(() {
                    _draftScale = AppConstants.normalizeFontScale(value);
                  });
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppConstants.spacingSmall,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '$minPercent%',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      '$maxPercent%',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppConstants.spacingSmall),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: AppConstants.spacingSmall,
                  runSpacing: AppConstants.spacingSmall,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (canRestoreDefault)
                      TextButton(
                        onPressed: _restoreDefault,
                        child: Text(l10n.restoreDefaultFont),
                      ),
                    FilledButton(
                      onPressed: hasPendingChanges
                          ? () => _applyScale(draftScale)
                          : null,
                      child: Text(l10n.apply),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
