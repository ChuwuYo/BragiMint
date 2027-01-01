import 'package:flutter/material.dart';

/// Displays elliptical text and only attaches a [Tooltip] when the text is
/// actually truncated, avoiding redundant hover popups on fully visible text
/// while still revealing long labels on narrow layouts.
///
/// The measurement uses the exact effective [TextStyle] and [InlineSpan] that
/// [Text.rich] renders (ambient [DefaultTextStyle], accessibility overrides,
/// locale and text scaler), so overflow detection never disagrees with the
/// rendered ellipsis.
///
/// Only plain text and [TextSpan] trees are supported; [WidgetSpan] children
/// require placeholder dimensions that cannot be measured before layout, so
/// they are rejected with an [ArgumentError].
class OverflowTooltipText extends StatelessWidget {
  const OverflowTooltipText({
    super.key,
    this.text,
    this.textSpan,
    this.style,
    this.maxLines = 1,
    this.textAlign,
  }) : assert(
         (text != null) != (textSpan != null),
         'Provide exactly one of text or textSpan.',
       );

  final String? text;
  final TextSpan? textSpan;
  final TextStyle? style;
  final int maxLines;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final defaultTextStyle = DefaultTextStyle.of(context);
        final defaultStyle = defaultTextStyle.style;
        var effectiveStyle = style == null || style!.inherit
            ? defaultStyle.merge(style)
            : style!;
        if (MediaQuery.boldTextOf(context)) {
          effectiveStyle = effectiveStyle.merge(
            const TextStyle(fontWeight: FontWeight.bold),
          );
        }
        final effectiveTextAlign =
            textAlign ?? defaultTextStyle.textAlign ?? TextAlign.start;
        final rootSpan = textSpan != null
            ? TextSpan(style: effectiveStyle, children: <InlineSpan>[textSpan!])
            : TextSpan(text: text, style: effectiveStyle);
        final effectiveSpan = _applySpacingOverrides(context, rootSpan);
        if (_containsPlaceholderSpan(effectiveSpan)) {
          throw ArgumentError(
            'OverflowTooltipText does not support WidgetSpan or other '
            'PlaceholderSpan children because their dimensions are unknown '
            'before layout.',
          );
        }

        final painter = TextPainter(
          text: effectiveSpan,
          maxLines: maxLines,
          textAlign: effectiveTextAlign,
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: Directionality.of(context),
          locale: Localizations.maybeLocaleOf(context),
          ellipsis: '\u2026',
        );
        final bool exceeds;
        try {
          painter.layout(maxWidth: constraints.maxWidth);
          exceeds = painter.didExceedMaxLines;
        } finally {
          painter.dispose();
        }

        final child = Text.rich(
          effectiveSpan,
          maxLines: maxLines,
          textAlign: effectiveTextAlign,
          overflow: TextOverflow.ellipsis,
        );
        if (!exceeds) return child;
        return Tooltip(message: effectiveSpan.toPlainText(), child: child);
      },
    );
  }

  static bool _containsPlaceholderSpan(InlineSpan span) {
    if (span is PlaceholderSpan) return true;
    var contains = false;
    span.visitChildren((child) {
      if (child is PlaceholderSpan) {
        contains = true;
        return false;
      }
      return true;
    });
    return contains;
  }

  /// Mirrors Flutter's Text.build spacing overrides on every nested [TextSpan].
  static TextSpan _applySpacingOverrides(BuildContext context, TextSpan span) {
    final lineHeightScaleFactor =
        MediaQuery.maybeLineHeightScaleFactorOverrideOf(context);
    final letterSpacing = MediaQuery.maybeLetterSpacingOverrideOf(context);
    final wordSpacing = MediaQuery.maybeWordSpacingOverrideOf(context);
    if (lineHeightScaleFactor == null &&
        letterSpacing == null &&
        wordSpacing == null) {
      return span;
    }
    final override = TextStyle(
      height: lineHeightScaleFactor,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
    );
    TextSpan apply(TextSpan current) => TextSpan(
      text: current.text,
      children: current.children
          ?.map(
            (child) => child is TextSpan && child.runtimeType == TextSpan
                ? apply(child)
                : child,
          )
          .toList(),
      style: current.style?.merge(override) ?? override,
      recognizer: current.recognizer,
      mouseCursor: current.mouseCursor,
      onEnter: current.onEnter,
      onExit: current.onExit,
      semanticsLabel: current.semanticsLabel,
      semanticsIdentifier: current.semanticsIdentifier,
      locale: current.locale,
      spellOut: current.spellOut,
    );
    return apply(span);
  }
}
