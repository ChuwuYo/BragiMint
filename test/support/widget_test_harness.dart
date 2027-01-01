import 'package:bragimint/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

/// Wraps [child] with the app's standard localization setup for widget tests,
/// optionally providing a [Scaffold], [theme], and [MediaQuery] overrides.
Widget wrapTestApp(
  Widget child, {
  Locale locale = const Locale('en'),
  ThemeData? theme,
  TextScaler? textScaler,
  MediaQueryData? mediaQueryData,
  bool scaffold = true,
}) {
  assert(
    mediaQueryData == null || textScaler == null,
    'Provide either mediaQueryData or textScaler, not both.',
  );
  final overrides =
      mediaQueryData ??
      (textScaler == null
          ? null
          : MediaQueryData(size: const Size(800, 600), textScaler: textScaler));
  return MaterialApp(
    locale: locale,
    theme: theme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: overrides == null
        ? null
        : (context, appChild) => MediaQuery(
            data: overrides,
            child: appChild ?? const SizedBox.shrink(),
          ),
    home: scaffold ? Scaffold(body: child) : child,
  );
}
