import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/audio_provider.dart';
import '../../providers/locale_provider.dart';
import '../../providers/lyrics_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/spectrogram_provider.dart';
import '../../providers/theme_provider.dart';
import '../../providers/transcode_provider.dart';
import '../../providers/update_provider.dart';
import 'menu_check_icon.dart';

/// 左侧竖向工具栏：支持展开（图标+文字）和收起（仅图标）两种状态。
/// 窗口宽度小于 [AppConstants.sidebarAutoCollapseWidth] 时自动收起。
class LeftSidebar extends StatefulWidget {
  const LeftSidebar({super.key});

  @override
  State<LeftSidebar> createState() => _LeftSidebarState();
}

class _LeftSidebarState extends State<LeftSidebar> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final localeController = context.watch<LocaleController>();
    final themeController = context.watch<ThemeController>();
    final navController = context.watch<NavigationController>();
    final currentPage = navController.currentPage;
    final userWantsExpanded = navController.sidebarExpanded;
    final hasUpdateBadge = context.watch<UpdateProvider>().hasUnseenUpdate;

    // 响应式：订阅窗口宽度变化，宽度不足时自动收起
    final windowWidth = MediaQuery.sizeOf(context).width;
    final expanded =
        userWantsExpanded &&
        windowWidth >= AppConstants.sidebarAutoCollapseWidth;
    // 用户想展开但窗口太窄：需要给出视觉提示
    final forcedCollapsed = userWantsExpanded && !expanded;

    void toggleSidebar() {
      context.read<NavigationController>().setSidebarExpanded(
        !userWantsExpanded,
      );
    }

    final targetWidth = expanded
        ? AppConstants.sidebarExpandedWidth
        : AppConstants.sidebarCollapsedWidth;

    return AnimatedContainer(
      duration: AppConstants.defaultAnimationDuration,
      curve: Curves.easeInOut,
      width: targetWidth,
      child: Material(
        color: scheme.surfaceContainerLow,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              right: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
          ),
          child: ClipRect(
            child: OverflowBox(
              alignment: AlignmentDirectional.topStart,
              minWidth: targetWidth,
              maxWidth: targetWidth,
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _SidebarItem(
                            icon: expanded ? Icons.menu_open : Icons.menu,
                            label: expanded
                                ? l10n.sidebarCollapse
                                : l10n.sidebarExpand,
                            expanded: expanded,
                            showLabel: false,
                            showBadge: forcedCollapsed,
                            tooltipOverride: forcedCollapsed
                                ? l10n.sidebarTooNarrow
                                : null,
                            onPressed: forcedCollapsed ? null : toggleSidebar,
                          ),

                          const Divider(height: 1, indent: 8, endIndent: 8),

                          _SidebarItem(
                            icon: currentPage == AppPage.home
                                ? Icons.home
                                : Icons.home_outlined,
                            label: l10n.navHome,
                            expanded: expanded,
                            isActive: currentPage == AppPage.home,
                            onPressed: () => context
                                .read<NavigationController>()
                                .navigateTo(AppPage.home),
                          ),

                          _SidebarItem(
                            icon: Icons.graphic_eq,
                            label: l10n.navTranscode,
                            expanded: expanded,
                            isActive: currentPage == AppPage.transcode,
                            onPressed: () => context
                                .read<NavigationController>()
                                .navigateTo(AppPage.transcode),
                          ),

                          _SidebarItem(
                            icon: currentPage == AppPage.lyrics
                                ? Icons.lyrics
                                : Icons.lyrics_outlined,
                            label: l10n.navLyrics,
                            expanded: expanded,
                            isActive: currentPage == AppPage.lyrics,
                            onPressed: () => context
                                .read<NavigationController>()
                                .navigateTo(AppPage.lyrics),
                          ),

                          _SidebarItem(
                            icon: currentPage == AppPage.spectrogram
                                ? Icons.area_chart
                                : Icons.area_chart_outlined,
                            label: l10n.navSpectrogram,
                            expanded: expanded,
                            isActive: currentPage == AppPage.spectrogram,
                            onPressed: () => context
                                .read<NavigationController>()
                                .navigateTo(AppPage.spectrogram),
                          ),

                          const Spacer(),

                          const Divider(height: 1, indent: 8, endIndent: 8),

                          _SidebarItem(
                            icon: currentPage == AppPage.settings
                                ? Icons.settings
                                : Icons.settings_outlined,
                            label: l10n.navSettings,
                            expanded: expanded,
                            showBadge: hasUpdateBadge,
                            badgeKey: const Key('settings-update-dot'),
                            isActive: currentPage == AppPage.settings,
                            onPressed: () => context
                                .read<NavigationController>()
                                .navigateTo(AppPage.settings),
                          ),

                          _SidebarMenuAnchor(
                            icon: Icons.language,
                            label: l10n.language,
                            expanded: expanded,
                            menuAnchorAlignment: AlignmentDirectional.topEnd,
                            menuChildren: [
                              MenuItemButton(
                                onPressed: () => context
                                    .read<LocaleController>()
                                    .setLocale(null),
                                leadingIcon: MenuCheckIcon(
                                  selected: localeController.locale == null,
                                ),
                                child: Text(l10n.followSystem),
                              ),
                              MenuItemButton(
                                onPressed: () => context
                                    .read<LocaleController>()
                                    .setLocale(const Locale('zh')),
                                leadingIcon: MenuCheckIcon(
                                  selected:
                                      localeController.locale?.languageCode ==
                                      'zh',
                                ),
                                child: Text(l10n.chinese),
                              ),
                              MenuItemButton(
                                onPressed: () => context
                                    .read<LocaleController>()
                                    .setLocale(const Locale('en')),
                                leadingIcon: MenuCheckIcon(
                                  selected:
                                      localeController.locale?.languageCode ==
                                      'en',
                                ),
                                child: Text(l10n.english),
                              ),
                            ],
                          ),

                          _SidebarItem(
                            icon: switch (themeController.themeMode) {
                              ThemeMode.light => Icons.light_mode,
                              ThemeMode.dark => Icons.dark_mode,
                              ThemeMode.system => Icons.brightness_auto,
                            },
                            label: switch (themeController.themeMode) {
                              ThemeMode.light => l10n.switchToLight,
                              ThemeMode.dark => l10n.switchToDark,
                              ThemeMode.system => l10n.followSystem,
                            },
                            expanded: expanded,
                            onPressed: () => context
                                .read<ThemeController>()
                                .toggleThemeMode(),
                          ),

                          Consumer4<
                            AudioProvider,
                            TranscodeProvider,
                            LyricsProvider,
                            SpectrogramProvider
                          >(
                            builder:
                                (
                                  context,
                                  audioProvider,
                                  transcodeProvider,
                                  lyricsProvider,
                                  spectrogramProvider,
                                  child,
                                ) {
                                  final isShared = audioProvider.shareFileList;
                                  final bool canClear;
                                  final String? tooltipOverride;
                                  if (currentPage == AppPage.settings) {
                                    canClear = false;
                                    tooltipOverride = null;
                                  } else if (isShared) {
                                    canClear = audioProvider.canClearSharedList;
                                    tooltipOverride =
                                        audioProvider.isSharedClearBlockedByBusy
                                        ? l10n.clearListBusyTooltip
                                        : null;
                                  } else {
                                    canClear = switch (currentPage) {
                                      AppPage.transcode =>
                                        transcodeProvider.totalFilesCount > 0 &&
                                            !transcodeProvider.isBusy,
                                      AppPage.lyrics =>
                                        lyricsProvider.totalFilesCount > 0 &&
                                            !lyricsProvider.isBusy,
                                      AppPage.spectrogram =>
                                        spectrogramProvider.totalFilesCount >
                                                0 &&
                                            !spectrogramProvider.isBusy,
                                      AppPage.home =>
                                        audioProvider.totalFilesCount > 0 &&
                                            !audioProvider.isBusy,
                                      AppPage.settings => false,
                                    };
                                    tooltipOverride = null;
                                  }
                                  return _SidebarClearItem(
                                    icon: Icons.delete_sweep_outlined,
                                    label: l10n.clearList,
                                    tooltipOverride: tooltipOverride,
                                    expanded: expanded,
                                    canClear: canClear,
                                    onPressed: !canClear
                                        ? null
                                        : () async {
                                            if (isShared) {
                                              audioProvider.clearSharedFiles();
                                              return;
                                            }
                                            switch (currentPage) {
                                              case AppPage.transcode:
                                                await transcodeProvider
                                                    .clearItems();
                                              case AppPage.lyrics:
                                                lyricsProvider.clearItems();
                                              case AppPage.spectrogram:
                                                spectrogramProvider
                                                    .clearItems();
                                              case AppPage.home:
                                                await audioProvider
                                                    .clearFiles();
                                              case AppPage.settings:
                                                break;
                                            }
                                          },
                                  );
                                },
                          ),

                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 普通可点击侧边栏项，支持可选小圆点标记与短暂高亮提示。
class _SidebarItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? tooltipOverride;
  final bool expanded;
  final bool showLabel;
  final bool showBadge;
  final Key? badgeKey;
  final bool isActive;
  final double highlightIntensity;
  final VoidCallback? onPressed;

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.expanded,
    this.tooltipOverride,
    required this.onPressed,
    this.showLabel = true,
    this.showBadge = false,
    this.badgeKey,
    this.isActive = false,
    this.highlightIntensity = 0.0,
  });

  Widget _wrapHighlight(Widget child, ColorScheme scheme) {
    if (highlightIntensity <= 0) return child;
    return DecoratedBox(
      key: const Key('clear-list-highlight'),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(
          alpha: AppConstants.clearListHighlightAlpha * highlightIntensity,
        ),
        border: Border.all(
          color: scheme.primary.withValues(
            alpha:
                AppConstants.clearListHighlightBorderAlpha * highlightIntensity,
          ),
        ),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final showText = expanded && showLabel;
    final activeBg = isActive ? scheme.secondaryContainer : null;
    final activeFg = isActive ? scheme.onSecondaryContainer : null;

    Widget iconWidget = Icon(icon);
    if (showBadge) {
      // 不用 Material Badge：其纯圆点模式忽略 offset，且直接贴死图标右上角内边缘。
      // 这里放在图标外侧右上方，并套一圈与按钮底色一致的镂空圈，避免圆点压住齿轮线条，
      // 保证任意主题色、亮暗色下圆点都与图标轮廓清晰分离。
      iconWidget = Stack(
        clipBehavior: Clip.none,
        children: [
          iconWidget,
          PositionedDirectional(
            top: AppConstants.sidebarBadgeTopOffset,
            end: AppConstants.sidebarBadgeEndOffset,
            child: Container(
              key: badgeKey,
              width: AppConstants.sidebarBadgeOuterSize,
              height: AppConstants.sidebarBadgeOuterSize,
              padding: const EdgeInsets.all(AppConstants.spacingTiny),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isActive
                    ? scheme.secondaryContainer
                    : scheme.surfaceContainerLow,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (!showText) {
      return _wrapHighlight(
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AppConstants.sidebarItemMinHeight,
            minWidth: double.infinity,
          ),
          child: IconButton(
            tooltip: tooltipOverride ?? label,
            icon: iconWidget,
            onPressed: onPressed,
            style: IconButton.styleFrom(
              shape: const RoundedRectangleBorder(),
              backgroundColor: activeBg,
              foregroundColor: activeFg,
            ),
          ),
        ),
        scheme,
      );
    }

    final button = ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: AppConstants.sidebarItemMinHeight,
        minWidth: double.infinity,
      ),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: const RoundedRectangleBorder(),
          backgroundColor: activeBg,
          foregroundColor: activeFg,
        ),
        child: Row(
          children: [
            iconWidget,
            const SizedBox(width: 14),
            Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
    );
    final highlighted = _wrapHighlight(button, scheme);
    if (tooltipOverride != null) {
      return Tooltip(message: tooltipOverride!, child: highlighted);
    }
    return highlighted;
  }
}

/// 清空列表按钮：仅在可清空状态由不可用变为可用（如刚添加文件）时，
/// 短暂叠一层主题色高亮并自动淡出，帮助首次使用者注意到入口位置。
class _SidebarClearItem extends StatefulWidget {
  const _SidebarClearItem({
    required this.icon,
    required this.label,
    required this.expanded,
    required this.canClear,
    required this.onPressed,
    this.tooltipOverride,
  });

  final IconData icon;
  final String label;
  final bool expanded;
  final bool canClear;
  final String? tooltipOverride;
  final VoidCallback? onPressed;

  @override
  State<_SidebarClearItem> createState() => _SidebarClearItemState();
}

class _SidebarClearItemState extends State<_SidebarClearItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppConstants.clearListHighlightDuration,
    value: 1.0,
  );

  @override
  void didUpdateWidget(covariant _SidebarClearItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.canClear && widget.canClear) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final intensity = _controller.isCompleted
            ? 0.0
            : 1.0 - Curves.easeOut.transform(_controller.value);
        return _SidebarItem(
          icon: widget.icon,
          label: widget.label,
          expanded: widget.expanded,
          tooltipOverride: widget.tooltipOverride,
          highlightIntensity: intensity,
          onPressed: widget.onPressed,
        );
      },
    );
  }
}

/// 带弹出菜单的侧边栏项
class _SidebarMenuAnchor extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool expanded;
  final AlignmentGeometry menuAnchorAlignment;
  final List<Widget> menuChildren;

  const _SidebarMenuAnchor({
    required this.icon,
    required this.label,
    required this.expanded,
    required this.menuChildren,
    this.menuAnchorAlignment = AlignmentDirectional.topEnd,
  });

  @override
  State<_SidebarMenuAnchor> createState() => _SidebarMenuAnchorState();
}

class _SidebarMenuAnchorState extends State<_SidebarMenuAnchor> {
  final MenuController _menuController = MenuController();

  @override
  Widget build(BuildContext context) {
    void onTap() {
      if (_menuController.isOpen) {
        _menuController.close();
      } else {
        _menuController.open();
      }
    }

    return MenuAnchor(
      controller: _menuController,
      menuChildren: widget.menuChildren,
      style: MenuStyle(alignment: widget.menuAnchorAlignment),
      builder: (context, controller, child) {
        if (!widget.expanded) {
          return ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppConstants.sidebarItemMinHeight,
              minWidth: double.infinity,
            ),
            child: IconButton(
              tooltip: widget.label,
              icon: Icon(widget.icon),
              onPressed: onTap,
              style: IconButton.styleFrom(
                shape: const RoundedRectangleBorder(),
              ),
            ),
          );
        }

        return ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AppConstants.sidebarItemMinHeight,
            minWidth: double.infinity,
          ),
          child: TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: const RoundedRectangleBorder(),
            ),
            child: Row(
              children: [
                Icon(widget.icon),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(widget.label, overflow: TextOverflow.ellipsis),
                ),
                const Icon(Icons.chevron_right, size: 18),
              ],
            ),
          ),
        );
      },
    );
  }
}
