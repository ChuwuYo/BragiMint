import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../constants.dart';
import 'selectable_card.dart';

@immutable
class CategoryTabItem<T> {
  final T value;
  final IconData icon;
  final String label;

  const CategoryTabItem({
    required this.value,
    required this.icon,
    required this.label,
  });
}

class CategoryTabBar<T> extends StatefulWidget {
  final List<CategoryTabItem<T>> items;
  final T selectedValue;
  final ValueChanged<T> onChanged;
  final String? scrollLeftTooltip;
  final String? scrollRightTooltip;

  const CategoryTabBar({
    super.key,
    required this.items,
    required this.selectedValue,
    required this.onChanged,
    this.scrollLeftTooltip,
    this.scrollRightTooltip,
  });

  @override
  State<CategoryTabBar<T>> createState() => _CategoryTabBarState<T>();
}

class _CategoryTabBarState<T> extends State<CategoryTabBar<T>> {
  static const double _scrollEpsilon = 0.5;
  static const LinearGradient _opaqueMaskGradient = LinearGradient(
    colors: [Colors.white, Colors.white],
  );
  static const ValueKey<String> _leftArrowKey = ValueKey('scroll-left');
  static const ValueKey<String> _rightArrowKey = ValueKey('scroll-right');
  static const ValueKey<String> _leftEmptyKey = ValueKey('scroll-left-empty');
  static const ValueKey<String> _rightEmptyKey = ValueKey('scroll-right-empty');

  final ScrollController _scrollController = ScrollController();
  final Map<T, GlobalKey> _itemKeys = {};
  bool _canScrollLeft = false;
  bool _canScrollRight = false;
  bool _postFrameUpdateScheduled = false;
  bool _pendingRevealSelected = false;
  double? _pendingScrollTarget;
  int _scrollAnimationToken = 0;

  void _clearPendingScrollTarget() {
    _scrollAnimationToken++;
    _pendingScrollTarget = null;
  }

  @override
  void initState() {
    super.initState();
    _syncItemKeys();
    _scrollController.addListener(_updateScrollState);
    _schedulePostFrameUpdate(revealSelected: true);
  }

  @override
  void didUpdateWidget(covariant CategoryTabBar<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncItemKeys();
    _schedulePostFrameUpdate(
      revealSelected: oldWidget.selectedValue != widget.selectedValue,
    );
  }

  void _syncItemKeys() {
    final values = widget.items.map((item) => item.value).toSet();
    _itemKeys.removeWhere((value, _) => !values.contains(value));
    for (final item in widget.items) {
      _itemKeys.putIfAbsent(item.value, GlobalKey.new);
    }
  }

  void _schedulePostFrameUpdate({bool revealSelected = false}) {
    if (revealSelected) {
      _pendingRevealSelected = true;
    }
    if (_postFrameUpdateScheduled) return;
    _postFrameUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameUpdateScheduled = false;
      final shouldReveal = _pendingRevealSelected;
      _pendingRevealSelected = false;
      if (!mounted) return;
      _updateScrollState();
      if (shouldReveal) {
        _revealSelectedItem();
      }
    });
  }

  void _revealSelectedItem() {
    final itemContext = _itemKeys[widget.selectedValue]?.currentContext;
    if (itemContext == null || !mounted) return;

    _clearPendingScrollTarget();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    Scrollable.ensureVisible(
      itemContext,
      duration: disableAnimations
          ? Duration.zero
          : AppConstants.settingsTabTransitionDuration,
      curve: Curves.easeOutCubic,
      alignment: 0.5,
    );
  }

  void _updateScrollState() {
    if (!_scrollController.hasClients || !mounted) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    final canScrollLeft =
        position.pixels > position.minScrollExtent + _scrollEpsilon;
    final canScrollRight =
        position.pixels < position.maxScrollExtent - _scrollEpsilon;
    if (canScrollLeft == _canScrollLeft && canScrollRight == _canScrollRight) {
      return;
    }
    setState(() {
      _canScrollLeft = canScrollLeft;
      _canScrollRight = canScrollRight;
    });
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions ||
        position.maxScrollExtent <= _scrollEpsilon) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (
      PointerSignalEvent resolvedEvent,
    ) {
      if (resolvedEvent is! PointerScrollEvent ||
          !_scrollController.hasClients) {
        return;
      }
      final currentPosition = _scrollController.position;
      if (!currentPosition.hasContentDimensions) return;
      final delta = resolvedEvent.scrollDelta.dx != 0
          ? resolvedEvent.scrollDelta.dx
          : resolvedEvent.scrollDelta.dy;
      final target = (currentPosition.pixels + delta).clamp(
        currentPosition.minScrollExtent,
        currentPosition.maxScrollExtent,
      );
      if ((target - currentPosition.pixels).abs() > _scrollEpsilon) {
        _clearPendingScrollTarget();
        _scrollController.jumpTo(target);
      }
    });
  }

  void _scrollBy(double offset) {
    if (!_scrollController.hasClients || !mounted) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;

    final base = _pendingScrollTarget ?? position.pixels;
    var target = (base + offset).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );

    const snapThreshold =
        AppConstants.categoryTabScrollButtonSize +
        AppConstants.categoryTabEdgeFadeWidth;
    if (offset > 0 && position.maxScrollExtent - target < snapThreshold) {
      target = position.maxScrollExtent;
    } else if (offset < 0 &&
        target - position.minScrollExtent < snapThreshold) {
      target = position.minScrollExtent;
    }

    if (_pendingScrollTarget != null &&
        (_pendingScrollTarget! - target).abs() <= _scrollEpsilon) {
      return;
    }

    if ((target - position.pixels).abs() <= _scrollEpsilon) {
      final hadPendingAnimation = _pendingScrollTarget != null;
      _clearPendingScrollTarget();
      if (hadPendingAnimation) {
        _scrollController.jumpTo(target);
      }
      return;
    }

    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      _clearPendingScrollTarget();
      _scrollController.jumpTo(target);
      return;
    }

    _pendingScrollTarget = target;
    final token = ++_scrollAnimationToken;
    _scrollController
        .animateTo(
          target,
          duration: AppConstants.settingsTabTransitionDuration,
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (_scrollAnimationToken == token) {
            _pendingScrollTarget = null;
          }
        });
  }

  Widget _buildScrollButton({
    required Key key,
    required IconData icon,
    required String? tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      key: key,
      icon: Icon(icon, size: AppConstants.iconSizeNotice),
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: AppConstants.categoryTabScrollButtonSize,
        height: AppConstants.categoryTabScrollButtonSize,
      ),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
    );
  }

  Widget _buildOverlayArrow({
    required bool visible,
    required ValueKey<String> activeKey,
    required ValueKey<String> emptyKey,
    required IconData icon,
    required String? tooltip,
    required VoidCallback onPressed,
    required bool disableAnimations,
  }) {
    final targetKey = visible ? activeKey : emptyKey;
    return Center(
      child: AnimatedSwitcher(
        duration: disableAnimations
            ? Duration.zero
            : AppConstants.fastAnimationDuration,
        transitionBuilder: (child, animation) => IgnorePointer(
          ignoring: child.key != targetKey,
          child: FadeTransition(opacity: animation, child: child),
        ),
        child: visible
            ? _buildScrollButton(
                key: activeKey,
                icon: icon,
                tooltip: tooltip,
                onPressed: onPressed,
              )
            : SizedBox.shrink(key: emptyKey),
      ),
    );
  }

  Widget _buildScrollView(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return NotificationListener<Notification>(
      onNotification: (notification) {
        if (notification is ScrollMetricsNotification) {
          _schedulePostFrameUpdate();
        } else if (notification is ScrollStartNotification &&
            notification.dragDetails != null) {
          _clearPendingScrollTarget();
        }
        return false;
      },
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(
          context,
        ).copyWith(scrollbars: false, overscroll: false),
        child: SingleChildScrollView(
          controller: _scrollController,
          scrollDirection: Axis.horizontal,
          physics: const ClampingScrollPhysics(),
          child: Row(
            children: [
              for (var i = 0; i < widget.items.length; i++) ...[
                if (i > 0) const SizedBox(width: AppConstants.spacingSmall),
                _buildTabCard(widget.items[i], scheme),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEdgeFadedScrollView(BuildContext context) {
    return AnimatedBuilder(
      animation: _scrollController,
      child: _buildScrollView(context),
      builder: (context, child) {
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            if (bounds.width <= 0 || !_scrollController.hasClients) {
              return _opaqueMaskGradient.createShader(bounds);
            }
            final position = _scrollController.position;
            if (!position.hasContentDimensions ||
                position.maxScrollExtent <= _scrollEpsilon) {
              return _opaqueMaskGradient.createShader(bounds);
            }

            final ramp = math.min(
              AppConstants.categoryTabEdgeFadeWidth,
              position.maxScrollExtent,
            );
            final leftProgress =
                ((position.pixels - position.minScrollExtent) / ramp).clamp(
                  0.0,
                  1.0,
                );
            final rightProgress =
                ((position.maxScrollExtent - position.pixels) / ramp).clamp(
                  0.0,
                  1.0,
                );

            if (leftProgress <= 0 && rightProgress <= 0) {
              return _opaqueMaskGradient.createShader(bounds);
            }

            final leftSolid =
                (AppConstants.categoryTabScrollButtonSize / bounds.width).clamp(
                  0.0,
                  0.25,
                );
            final leftFadeEnd =
                ((AppConstants.categoryTabScrollButtonSize +
                            AppConstants.categoryTabEdgeFadeWidth) /
                        bounds.width)
                    .clamp(leftSolid, 0.4);
            final rightSolid =
                (1.0 - AppConstants.categoryTabScrollButtonSize / bounds.width)
                    .clamp(0.75, 1.0);
            final rightFadeStart =
                (1.0 -
                        (AppConstants.categoryTabScrollButtonSize +
                                AppConstants.categoryTabEdgeFadeWidth) /
                            bounds.width)
                    .clamp(0.6, rightSolid);

            final leftEdgeColor = Color.lerp(
              Colors.white,
              Colors.transparent,
              leftProgress,
            )!;
            final rightEdgeColor = Color.lerp(
              Colors.white,
              Colors.transparent,
              rightProgress,
            )!;

            return LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                leftEdgeColor,
                leftEdgeColor,
                Colors.white,
                Colors.white,
                rightEdgeColor,
                rightEdgeColor,
              ],
              stops: [
                0.0,
                leftSolid,
                leftFadeEnd,
                rightFadeStart,
                rightSolid,
                1.0,
              ],
            ).createShader(bounds);
          },
          child: child,
        );
      },
    );
  }

  Widget _buildTabCard(CategoryTabItem<T> item, ColorScheme scheme) {
    final isSelected = item.value == widget.selectedValue;
    final iconColor = isSelected ? scheme.primary : scheme.onSurfaceVariant;

    return SelectableCard(
      key: _itemKeys[item.value],
      isSelected: isSelected,
      isActive: isSelected,
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.spacingMedium,
        vertical: AppConstants.spacingSmall,
      ),
      onTap: () => widget.onChanged(item.value),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(item.icon, size: AppConstants.iconSizeMedium, color: iconColor),
          const SizedBox(width: AppConstants.spacingSmall),
          Text(
            item.label,
            style: TextStyle(
              color: isSelected ? scheme.primary : scheme.onSurface,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return Listener(
      onPointerSignal: _handlePointerSignal,
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          SizedBox(
            width: double.infinity,
            child: _buildEdgeFadedScrollView(context),
          ),
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            child: _buildOverlayArrow(
              visible: _canScrollLeft,
              activeKey: _leftArrowKey,
              emptyKey: _leftEmptyKey,
              icon: Icons.chevron_left,
              tooltip: widget.scrollLeftTooltip,
              onPressed: () => _scrollBy(-AppConstants.categoryTabScrollStep),
              disableAnimations: disableAnimations,
            ),
          ),
          PositionedDirectional(
            end: 0,
            top: 0,
            bottom: 0,
            child: _buildOverlayArrow(
              visible: _canScrollRight,
              activeKey: _rightArrowKey,
              emptyKey: _rightEmptyKey,
              icon: Icons.chevron_right,
              tooltip: widget.scrollRightTooltip,
              onPressed: () => _scrollBy(AppConstants.categoryTabScrollStep),
              disableAnimations: disableAnimations,
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _scrollController.removeListener(_updateScrollState);
    _scrollController.dispose();
    super.dispose();
  }
}
