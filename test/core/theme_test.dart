import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/providers/theme_provider.dart';
import 'package:bragimint/widgets/settings/theme_color_selector.dart';

Widget _buildThemeSelectorApp(ThemeController controller) {
  return ChangeNotifierProvider<ThemeController>.value(
    value: controller,
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Column(
          children: [
            const ThemeColorSelector(),
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => FocusScope.of(context).unfocus(),
                child: const Text('blur'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  group('ThemeController hue behavior', () {
    test('clamps hue into valid range', () {
      final controller = ThemeController();

      controller.setThemeHue(AppConstants.themeHueMax + 50);
      expect(controller.themeHue, AppConstants.themeHueMax);

      controller.setThemeHue(AppConstants.themeHueMin - 50);
      expect(controller.themeHue, AppConstants.themeHueMin);
    });

    test('notifies listeners only on actual hue change', () {
      final controller = ThemeController();
      var notifyCount = 0;
      controller.addListener(() {
        notifyCount++;
      });

      controller.setThemeHue(controller.themeHue);
      expect(notifyCount, 0);

      controller.setThemeHue(controller.themeHue + 1);
      expect(notifyCount, 1);
    });

    test('updates seedColorValue when hue changes', () {
      final controller = ThemeController();
      final before = controller.seedColorValue.toARGB32();

      controller.setThemeHue(240);

      expect(controller.seedColorValue.toARGB32(), isNot(before));
    });

    test('updates hue previewing state only on change', () {
      final controller = ThemeController();
      var notifyCount = 0;
      controller.addListener(() {
        notifyCount++;
      });

      controller.setHuePreviewing(false);
      expect(notifyCount, 0);

      controller.setHuePreviewing(true);
      expect(controller.isHuePreviewing, isTrue);
      expect(notifyCount, 1);

      controller.setHuePreviewing(true);
      expect(notifyCount, 1);
    });
  });

  test('parseHueInput reports validation status', () {
    final controller = ThemeController();

    expect(
      controller.parseHueInput('abc').status,
      HueInputStatus.invalidNumber,
    );
    expect(controller.parseHueInput('999').status, HueInputStatus.outOfRange);

    final valid = controller.parseHueInput('120');
    expect(valid.status, HueInputStatus.valid);
    expect(valid.hue, 120);
  });

  testWidgets('typed hue commits on focus loss', (tester) async {
    final controller = ThemeController();
    await tester.pumpWidget(_buildThemeSelectorApp(controller));
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    await tester.enterText(field, '120');
    await tester.tap(find.text('blur'));
    await tester.pumpAndSettle();

    expect(controller.themeHue, 120);
    expect(tester.widget<TextField>(field).controller!.text, '120');
  });

  testWidgets('invalid hue on focus loss reverts to current value', (
    tester,
  ) async {
    final controller = ThemeController();
    await tester.pumpWidget(_buildThemeSelectorApp(controller));
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    final original = tester.widget<TextField>(field).controller!.text;
    await tester.enterText(field, '999');
    await tester.tap(find.text('blur'));
    await tester.pumpAndSettle();

    expect(controller.themeHue, int.parse(original));
    expect(tester.widget<TextField>(field).controller!.text, original);
  });

  testWidgets('invalid hue on Apply shows a persistent error', (tester) async {
    final controller = ThemeController();
    await tester.pumpWidget(_buildThemeSelectorApp(controller));
    await tester.pumpAndSettle();
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    final field = find.byType(TextField);
    final original = controller.themeHue;
    await tester.enterText(field, '999');
    await tester.tap(find.text(l10n.apply));
    await tester.pumpAndSettle();

    expect(
      find.text(
        l10n.invalidHueRange(
          AppConstants.themeHueMin,
          AppConstants.themeHueMax,
        ),
      ),
      findsOneWidget,
    );
    expect(controller.themeHue, original);
    expect(tester.widget<TextField>(field).controller!.text, '999');
  });

  testWidgets('error from Apply clears and reverts on focus loss', (
    tester,
  ) async {
    final controller = ThemeController();
    await tester.pumpWidget(_buildThemeSelectorApp(controller));
    await tester.pumpAndSettle();
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    final field = find.byType(TextField);
    final original = tester.widget<TextField>(field).controller!.text;
    await tester.enterText(field, '999');
    await tester.tap(find.text(l10n.apply));
    await tester.pumpAndSettle();

    expect(
      find.text(
        l10n.invalidHueRange(
          AppConstants.themeHueMin,
          AppConstants.themeHueMax,
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('blur'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        l10n.invalidHueRange(
          AppConstants.themeHueMin,
          AppConstants.themeHueMax,
        ),
      ),
      findsNothing,
    );
    expect(controller.themeHue, int.parse(original));
    expect(tester.widget<TextField>(field).controller!.text, original);
  });

  testWidgets('valid hue on Apply commits without an error', (tester) async {
    final controller = ThemeController();
    await tester.pumpWidget(_buildThemeSelectorApp(controller));
    await tester.pumpAndSettle();
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    final field = find.byType(TextField);
    await tester.enterText(field, '120');
    await tester.tap(find.text(l10n.apply));
    await tester.pumpAndSettle();

    expect(controller.themeHue, 120);
    expect(find.text(l10n.invalidNumber), findsNothing);
    expect(
      find.text(
        l10n.invalidHueRange(
          AppConstants.themeHueMin,
          AppConstants.themeHueMax,
        ),
      ),
      findsNothing,
    );
    expect(tester.widget<TextField>(field).controller!.text, '120');
  });
}
