import 'dart:async';

import 'package:flutter/material.dart';
import '../constants.dart';
import '../services/system_font_service.dart';
import '../services/theme_color_service.dart';

@immutable
final class AppTextScaler extends TextScaler {
  const AppTextScaler({required this.base, required this.factor})
    : assert(factor >= 0);

  final TextScaler base;
  final double factor;

  static TextScaler compose(TextScaler base, double factor) {
    final rootBase = base is AppTextScaler ? base.base : base;
    if (factor == AppConstants.defaultFontScale) return rootBase;
    return AppTextScaler(base: rootBase, factor: factor);
  }

  @override
  double scale(double fontSize) {
    assert(fontSize >= 0);
    assert(fontSize.isFinite);
    return base.scale(fontSize) * factor;
  }

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => base.scale(1.0) * factor;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppTextScaler &&
        other.base == base &&
        other.factor == factor;
  }

  @override
  int get hashCode => Object.hash(base, factor);
}

enum HueInputStatus { valid, invalidNumber, outOfRange }

class HueParseResult {
  const HueParseResult({required this.status, this.hue});

  final HueInputStatus status;
  final int? hue;
}

class ThemeController extends ChangeNotifier {
  ThemeController({SystemFontService fontService = const SystemFontService()})
    : _fontService = fontService;

  final SystemFontService _fontService;
  String? _fontFamily;
  double _fontScale = AppConstants.defaultFontScale;
  Future<List<String>>? _systemFontsFuture;
  ThemeMode _themeMode = AppConstants.defaultThemeMode;
  int _themeHue = AppConstants.defaultThemeHue;
  bool _isHuePreviewing = false;
  Timer? _huePreviewTimer;
  DateTime _lastHuePreviewAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastFlushedHue = AppConstants.defaultThemeHue;
  int? _pendingHue;

  ThemeMode get themeMode => _themeMode;
  int get themeHue => _themeHue;
  bool get isHuePreviewing => _isHuePreviewing;
  Color get seedColorValue => ThemeColorService.seedColorFromHue(_themeHue);

  /// 用户选择的系统字体；`null` 表示使用内置默认字体。
  String? get fontFamily => _fontFamily;
  String get effectiveFontFamily =>
      _fontFamily ?? AppConstants.defaultFontFamily;
  double get fontScale => _fontScale;
  bool get isDefaultFontScale => _fontScale == AppConstants.defaultFontScale;

  void setThemeMode(ThemeMode themeMode) {
    if (_themeMode == themeMode) return;
    _themeMode = themeMode;
    notifyListeners();
  }

  void setFontFamily(String? family) {
    final trimmed = family?.trim();
    final next =
        trimmed == null ||
            trimmed.isEmpty ||
            trimmed == AppConstants.defaultFontFamily
        ? null
        : trimmed;
    if (_fontFamily == next) return;
    _fontFamily = next;
    notifyListeners();
  }

  void setFontScale(double scale) {
    final normalized = AppConstants.normalizeFontScale(scale);
    if (_fontScale == normalized) return;
    _fontScale = normalized;
    notifyListeners();
  }

  void resetFontScale() => setFontScale(AppConstants.defaultFontScale);

  /// 懒加载并缓存系统字体列表；结果为空（失败）时允许下次重试。
  Future<List<String>> loadSystemFonts() {
    return _systemFontsFuture ??= _fontService.loadFamilies().then((fonts) {
      if (fonts.isEmpty) _systemFontsFuture = null;
      return fonts;
    });
  }

  List<String> filterFonts(List<String> fonts, String query) =>
      SystemFontService.filter(fonts, query);

  void toggleThemeMode() {
    _themeMode = switch (_themeMode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    notifyListeners();
  }

  void setThemeHue(int hue) {
    final normalizedHue = ThemeColorService.normalizeHue(hue);
    if (_themeHue == normalizedHue) return;
    _themeHue = normalizedHue;
    _lastFlushedHue = normalizedHue;
    notifyListeners();
  }

  HueParseResult parseHueInput(String rawText) {
    final parsed = int.tryParse(rawText.trim());
    if (parsed == null) {
      return const HueParseResult(status: HueInputStatus.invalidNumber);
    }
    if (parsed < AppConstants.themeHueMin ||
        parsed > AppConstants.themeHueMax) {
      return const HueParseResult(status: HueInputStatus.outOfRange);
    }
    return HueParseResult(
      status: HueInputStatus.valid,
      hue: ThemeColorService.normalizeHue(parsed),
    );
  }

  void setHuePreviewing(bool value) {
    if (_isHuePreviewing == value) return;
    _isHuePreviewing = value;
    notifyListeners();
  }

  void beginHuePreview() {
    _lastFlushedHue = _themeHue;
    setHuePreviewing(true);
  }

  void updateHuePreview(int hue) {
    _scheduleHuePreview(hue, force: false);
  }

  void commitHuePreview(int hue) {
    _scheduleHuePreview(hue, force: true);
    setHuePreviewing(false);
  }

  void disposeHuePreview() {
    if (_pendingHue != null) {
      _flushHuePreview();
    }
    setHuePreviewing(false);
  }

  void _scheduleHuePreview(int hue, {required bool force}) {
    final normalizedHue = ThemeColorService.normalizeHue(hue);

    if (!force) {
      final hueDelta = (normalizedHue - _lastFlushedHue).abs();
      if (hueDelta < AppConstants.themeHuePreviewMinDelta) {
        return;
      }
    }

    _pendingHue = normalizedHue;

    if (force) {
      _flushHuePreview();
      return;
    }

    final elapsed = DateTime.now().difference(_lastHuePreviewAt);
    if (_huePreviewTimer == null &&
        elapsed >= AppConstants.themeHuePreviewInterval) {
      _flushHuePreview();
      return;
    }

    if (_huePreviewTimer != null) return;

    final waitTime = AppConstants.themeHuePreviewInterval - elapsed;
    _huePreviewTimer = Timer(waitTime, _flushHuePreview);
  }

  void _flushHuePreview() {
    _huePreviewTimer?.cancel();
    _huePreviewTimer = null;

    final pendingHue = _pendingHue;
    _pendingHue = null;
    if (pendingHue == null) return;

    _lastFlushedHue = pendingHue;
    _lastHuePreviewAt = DateTime.now();
    if (_themeHue == pendingHue) return;

    _themeHue = pendingHue;
    notifyListeners();
  }

  @override
  void dispose() {
    _huePreviewTimer?.cancel();
    super.dispose();
  }
}
