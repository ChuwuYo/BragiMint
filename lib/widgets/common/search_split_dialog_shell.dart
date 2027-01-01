import 'package:flutter/material.dart';

import '../../constants.dart';

/// Shared frame, header, keyword search bar, and 5:6 split-pane layout for
/// online metadata and lyrics search dialogs.
class SearchSplitDialogShell extends StatelessWidget {
  const SearchSplitDialogShell({
    super.key,
    required this.title,
    required this.closeTooltip,
    required this.onClose,
    required this.maxWidth,
    required this.maxHeight,
    required this.keywordController,
    required this.keywordHint,
    this.keywordErrorText,
    required this.searchActionLabel,
    required this.isBusy,
    required this.isSearching,
    this.allowSearchWhileSearching = false,
    required this.isKeywordEmpty,
    required this.onSearch,
    this.headerActions = const [],
    this.subHeader,
    required this.resultsPane,
    required this.previewPane,
    required this.footer,
  });

  final String title;
  final String closeTooltip;
  final VoidCallback? onClose;
  final double maxWidth;
  final double maxHeight;
  final TextEditingController keywordController;
  final String keywordHint;
  final String? keywordErrorText;
  final String searchActionLabel;
  final bool isBusy;
  final bool isSearching;

  /// Whether a new search may start while [isSearching] is true.
  /// Incremental search dialogs can enable this once a search has produced
  /// progress so slow sources can be superseded.
  final bool allowSearchWhileSearching;
  final bool isKeywordEmpty;
  final VoidCallback onSearch;
  final List<Widget> headerActions;
  final Widget? subHeader;
  final Widget resultsPane;
  final Widget previewPane;
  final Widget footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final paneBorder = BorderSide(
      color: scheme.outlineVariant.withValues(alpha: 0.5),
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(AppConstants.dialogHorizontalPadding),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.all(AppConstants.dialogPadding),
          child: LayoutBuilder(
            builder: (context, outerConstraints) {
              final header = Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ...headerActions,
                  IconButton(
                    tooltip: closeTooltip,
                    onPressed: onClose,
                    icon: const Icon(Icons.close),
                  ),
                ],
              );
              final searchBar = Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: keywordController,
                      enabled: !isBusy,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: keywordHint,
                        errorText: keywordErrorText,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            AppConstants.borderRadiusMedium,
                          ),
                        ),
                      ),
                      onSubmitted: (_) {
                        if ((!isSearching || allowSearchWhileSearching) &&
                            !isBusy) {
                          onSearch();
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: AppConstants.spacingSmall),
                  FilledButton.tonalIcon(
                    onPressed:
                        (isSearching && !allowSearchWhileSearching) ||
                            isBusy ||
                            isKeywordEmpty
                        ? null
                        : onSearch,
                    icon: const Icon(Icons.search),
                    label: Text(searchActionLabel),
                  ),
                ],
              );
              final splitPanes = LayoutBuilder(
                builder: (context, constraints) {
                  final resultsCard = Material(
                    color: scheme.surfaceContainerLow,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AppConstants.borderRadiusMedium,
                      ),
                      side: paneBorder,
                    ),
                    child: resultsPane,
                  );
                  final previewCard = Container(
                    padding: const EdgeInsets.all(
                      AppConstants.spacingMediumSmall,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(
                        AppConstants.borderRadiusMedium,
                      ),
                      border: Border.fromBorderSide(paneBorder),
                    ),
                    child: previewPane,
                  );
                  final isHorizontal =
                      constraints.maxWidth >=
                      AppConstants.searchSplitDialogHorizontalMinWidth;
                  if (isHorizontal) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 5, child: resultsCard),
                        const SizedBox(width: AppConstants.spacingMedium),
                        Expanded(flex: 6, child: previewCard),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 4, child: resultsCard),
                      const SizedBox(height: AppConstants.spacingMediumSmall),
                      Expanded(flex: 6, child: previewCard),
                    ],
                  );
                },
              );
              final isShort =
                  outerConstraints.maxHeight.isFinite &&
                  outerConstraints.maxHeight <
                      AppConstants.searchSplitDialogCompactMinHeight;
              if (isShort) {
                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      header,
                      const SizedBox(height: AppConstants.spacingMediumSmall),
                      searchBar,
                      ?subHeader,
                      const SizedBox(height: AppConstants.spacingMedium),
                      SizedBox(
                        height: AppConstants.searchSplitDialogCompactPaneHeight,
                        child: splitPanes,
                      ),
                      const SizedBox(height: AppConstants.spacingMedium),
                      footer,
                    ],
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  header,
                  const SizedBox(height: AppConstants.spacingMediumSmall),
                  searchBar,
                  ?subHeader,
                  const SizedBox(height: AppConstants.spacingMedium),
                  Expanded(child: splitPanes),
                  const SizedBox(height: AppConstants.spacingMedium),
                  footer,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
