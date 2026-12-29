import 'dart:math' as math;

import '../constants.dart';
import 'spectrogram_models.dart';

/// A single tick position (`0.0` at top/left, `1.0` at bottom/right) and its
/// formatted display label.
class SpectrogramAxisTick {
  const SpectrogramAxisTick({required this.fraction, required this.label});

  final double fraction;
  final String label;
}

/// Normalized viewport window (`[0, 1] x [0, 1]`) over the spectrogram image.
class SpectrogramViewport {
  const SpectrogramViewport({
    this.zoom = 1.0,
    this.uStart = 0.0,
    this.vStart = 0.0,
  });

  const SpectrogramViewport.full() : zoom = 1.0, uStart = 0.0, vStart = 0.0;

  final double zoom;
  final double uStart;
  final double vStart;

  double get span => 1.0 / zoom;
  double get uEnd => (uStart + span).clamp(0.0, 1.0);
  double get vEnd => (vStart + span).clamp(0.0, 1.0);
  bool get isZoomed => zoom > 1.01;

  /// Zooms to [targetZoom] while keeping the data point currently at
  /// `(anchorU, anchorV)` pinned at the same normalized position in the view.
  SpectrogramViewport zoomAt({
    required double targetZoom,
    double anchorU = 0.5,
    double anchorV = 0.5,
    double minZoom = AppConstants.spectrogramMinZoom,
    double maxZoom = AppConstants.spectrogramMaxZoom,
  }) {
    final clampedZoom = targetZoom.clamp(minZoom, maxZoom);
    if (clampedZoom <= 1.005) {
      return const SpectrogramViewport.full();
    }
    final safeAnchorU = anchorU.clamp(0.0, 1.0);
    final safeAnchorV = anchorV.clamp(0.0, 1.0);
    final oldSpan = span;
    final newSpan = 1.0 / clampedZoom;
    final focusU = uStart + safeAnchorU * oldSpan;
    final focusV = vStart + safeAnchorV * oldSpan;
    final maxStart = 1.0 - newSpan;
    final nextU = (focusU - safeAnchorU * newSpan).clamp(0.0, maxStart);
    final nextV = (focusV - safeAnchorV * newSpan).clamp(0.0, maxStart);
    return SpectrogramViewport(zoom: clampedZoom, uStart: nextU, vStart: nextV);
  }

  /// Pans the viewport by a fraction of the currently visible plot width and
  /// height (positive deltas drag content right/down, shifting the window left/up).
  SpectrogramViewport panByFraction({
    required double deltaFractionX,
    required double deltaFractionY,
  }) {
    if (!isZoomed) return const SpectrogramViewport.full();
    final currentSpan = span;
    final maxStart = 1.0 - currentSpan;
    final nextU = (uStart - deltaFractionX * currentSpan).clamp(0.0, maxStart);
    final nextV = (vStart - deltaFractionY * currentSpan).clamp(0.0, maxStart);
    return SpectrogramViewport(zoom: zoom, uStart: nextU, vStart: nextV);
  }

  /// Resolves the frequency in Hz at normalized plot Y position (`0` top, `1` bottom).
  double? frequencyAtNormalizedY(double localYFraction, double? maxFreqHz) {
    if (maxFreqHz == null || !maxFreqHz.isFinite || maxFreqHz <= 0) {
      return null;
    }
    final globalV = vStart + localYFraction.clamp(0.0, 1.0) * span;
    return ((1.0 - globalV) * maxFreqHz).clamp(0.0, maxFreqHz);
  }

  /// Resolves the relative vertical fraction (`0` bottom, `1` top) at
  /// normalized plot Y position (`0` top, `1` bottom).
  double relativeFrequencyFractionAtNormalizedY(double localYFraction) {
    final globalV = vStart + localYFraction.clamp(0.0, 1.0) * span;
    return (1.0 - globalV).clamp(0.0, 1.0);
  }

  /// Resolves the time in seconds at normalized plot X position (`0` left, `1` right).
  double? timeAtNormalizedX(double localXFraction, double? durationSeconds) {
    if (durationSeconds == null ||
        !durationSeconds.isFinite ||
        durationSeconds <= 0) {
      return null;
    }
    final globalU = uStart + localXFraction.clamp(0.0, 1.0) * span;
    return (globalU * durationSeconds).clamp(0.0, durationSeconds);
  }

  /// Resolves the relative horizontal fraction (`0` left, `1` right) at
  /// normalized plot X position (`0` left, `1` right).
  double relativeTimeFractionAtNormalizedX(double localXFraction) {
    final globalU = uStart + localXFraction.clamp(0.0, 1.0) * span;
    return globalU.clamp(0.0, 1.0);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SpectrogramViewport &&
        other.zoom == zoom &&
        other.uStart == uStart &&
        other.vStart == vStart;
  }

  @override
  int get hashCode => Object.hash(zoom, uStart, vStart);
}

/// Resolves the displayed upper frequency bound in Hz, or `null` when the
/// track sample rate is unknown and the frequency axis cannot be calibrated.
double? resolveSpectrogramMaxFrequencyHz({
  required SpectrogramViewOptions options,
  int? sampleRate,
}) {
  if (sampleRate == null || sampleRate <= 0) return null;
  final stopHz = options.stopFrequencyHz(sampleRate: sampleRate);
  if (stopHz > 0) return stopHz.toDouble();
  return sampleRate / 2.0;
}

/// Formats a frequency tick in kHz with decimal precision chosen from [stepHz].
String formatFrequencyKhz(double hz, {required double stepHz}) {
  if (hz <= 0.001) return '0 kHz';
  final khz = hz / 1000.0;
  final needsTwoDecimals = stepHz < 100 || (stepHz % 100).abs() > 0.001;
  if (!needsTwoDecimals) {
    if (stepHz >= 1000 && (khz - khz.roundToDouble()).abs() < 0.001) {
      return '${khz.round()} kHz';
    }
    final oneDecimal = khz.toStringAsFixed(1);
    return oneDecimal.endsWith('.0') ? '${khz.round()} kHz' : '$oneDecimal kHz';
  }
  final twoDecimals = khz.toStringAsFixed(2);
  if (twoDecimals.endsWith('.00')) return '${khz.round()} kHz';
  if (twoDecimals.endsWith('0')) return '${khz.toStringAsFixed(1)} kHz';
  return '$twoDecimals kHz';
}

/// Formats a hover readout frequency in kHz with two decimal places.
String formatHoverFrequencyKhz(double hz) {
  final khz = (hz / 1000.0).clamp(0.0, double.infinity);
  return '${khz.toStringAsFixed(2)} kHz';
}

/// Formats an uncalibrated hover readout as a percentage of the plot height.
String formatHoverRelativePercent(double fraction) {
  return '${(fraction.clamp(0.0, 1.0) * 100).round()}%';
}

/// Formats a time axis tick as `m:ss`, `m:ss.d`, `m:ss.dd`, `m:ss.ddd`, or `h:mm:ss`.
String formatTimeAxis(double seconds, {required double stepSeconds}) {
  final clamped = math.max(0.0, seconds);
  String pad2(int value) => value.toString().padLeft(2, '0');
  if (stepSeconds < 0.01) {
    final millis = (clamped * 1000).round();
    final totalSecs = millis ~/ 1000;
    final remMillis = (millis % 1000).toString().padLeft(3, '0');
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '$mins:${pad2(secs)}.$remMillis';
  }
  if (stepSeconds < 0.1) {
    final centis = (clamped * 100).round();
    final totalSecs = centis ~/ 100;
    final remCentis = pad2(centis % 100);
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '$mins:${pad2(secs)}.$remCentis';
  }
  if (stepSeconds < 1.0) {
    final tenths = (clamped * 10).round();
    final totalSecs = tenths ~/ 10;
    final remTenths = tenths % 10;
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '$mins:${pad2(secs)}.$remTenths';
  }
  final totalSecs = clamped.round();
  final hours = totalSecs ~/ 3600;
  final mins = (totalSecs % 3600) ~/ 60;
  final secs = totalSecs % 60;
  if (hours > 0) {
    return '$hours:${pad2(mins)}:${pad2(secs)}';
  }
  return '$mins:${pad2(secs)}';
}

/// Formats a hover readout timestamp with tenths of a second.
String formatHoverTime(double seconds) {
  final clamped = math.max(0.0, seconds);
  final tenths = (clamped * 10).round();
  final totalSecs = tenths ~/ 10;
  final remTenths = tenths % 10;
  final hours = totalSecs ~/ 3600;
  final mins = (totalSecs % 3600) ~/ 60;
  final secs = totalSecs % 60;
  String pad2(int value) => value.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${pad2(mins)}:${pad2(secs)}.$remTenths';
  }
  return '$mins:${pad2(secs)}.$remTenths';
}

double _pickCleanStep(double range, int targetTickCount, List<double> steps) {
  if (range <= 0) return steps.last;
  final rough = range / math.max(1, targetTickCount);
  for (final step in steps) {
    if (step >= rough - 1e-9) return step;
  }
  return steps.last;
}

List<SpectrogramAxisTick> _buildRelativePercentTicks({
  required double startFraction,
  required double endFraction,
  required bool invertAxis,
}) {
  final minPct = invertAxis
      ? (1.0 - endFraction) * 100.0
      : startFraction * 100.0;
  final maxPct = invertAxis
      ? (1.0 - startFraction) * 100.0
      : endFraction * 100.0;
  final visibleRange = maxPct - minPct;
  if (visibleRange <= 0) return const [];

  const candidateSteps = <double>[0.5, 1, 2, 2.5, 5, 10, 25];
  final step = _pickCleanStep(visibleRange, 4, candidateSteps);
  final epsilon = step * 1e-4;
  final firstTick = (minPct / step).ceil() * step;
  final ticks = <SpectrogramAxisTick>[];
  for (var pct = firstTick; pct <= maxPct + epsilon; pct += step) {
    if (pct < minPct - epsilon) continue;
    final fraction = invertAxis
        ? ((maxPct - pct) / visibleRange).clamp(0.0, 1.0)
        : ((pct - minPct) / visibleRange).clamp(0.0, 1.0);
    final isWhole = (pct - pct.roundToDouble()).abs() < 0.001;
    final label = isWhole
        ? '${pct.round()}%'
        : '${pct.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}%';
    ticks.add(SpectrogramAxisTick(fraction: fraction, label: label));
  }
  return ticks;
}

/// Builds clean kHz-labeled frequency axis ticks for the visible [viewport],
/// or relative percentage ticks when [maxFreqHz] is unknown.
List<SpectrogramAxisTick> buildFrequencyTicks({
  required double? maxFreqHz,
  required SpectrogramViewport viewport,
  int targetTickCount = 9,
}) {
  if (maxFreqHz == null || !maxFreqHz.isFinite || maxFreqHz <= 0) {
    return _buildRelativePercentTicks(
      startFraction: viewport.vStart,
      endFraction: viewport.vEnd,
      invertAxis: true,
    );
  }
  final maxHz = (1.0 - viewport.vStart) * maxFreqHz;
  final minHz = (1.0 - viewport.vEnd) * maxFreqHz;
  final visibleRange = maxHz - minHz;
  if (visibleRange <= 0) return const [];

  const candidateSteps = <double>[
    50,
    100,
    200,
    250,
    500,
    1000,
    2000,
    4000,
    5000,
    10000,
  ];
  final step = _pickCleanStep(visibleRange, targetTickCount, candidateSteps);
  final epsilon = math.min(0.01, step * 1e-4);
  final firstTick = (minHz / step).ceil() * step;
  final ticks = <SpectrogramAxisTick>[];
  for (var hz = firstTick; hz <= maxHz + epsilon; hz += step) {
    if (hz < minHz - epsilon) continue;
    final fraction = ((maxHz - hz) / visibleRange).clamp(0.0, 1.0);
    ticks.add(
      SpectrogramAxisTick(
        fraction: fraction,
        label: formatFrequencyKhz(hz, stepHz: step),
      ),
    );
  }
  return ticks;
}

/// Builds clean time axis ticks for the visible [viewport].
List<SpectrogramAxisTick> buildTimeTicks({
  required double? durationSeconds,
  required SpectrogramViewport viewport,
  int targetTickCount = 8,
}) {
  if (durationSeconds == null ||
      !durationSeconds.isFinite ||
      durationSeconds <= 0) {
    return _buildRelativePercentTicks(
      startFraction: viewport.uStart,
      endFraction: viewport.uEnd,
      invertAxis: false,
    );
  }

  final minSec = viewport.uStart * durationSeconds;
  final maxSec = viewport.uEnd * durationSeconds;
  final visibleRange = maxSec - minSec;
  if (visibleRange <= 0) return const [];

  const candidateSteps = <double>[
    0.005,
    0.01,
    0.02,
    0.05,
    0.1,
    0.2,
    0.5,
    1,
    2,
    5,
    10,
    15,
    30,
    60,
    120,
    300,
    600,
  ];
  final step = _pickCleanStep(visibleRange, targetTickCount, candidateSteps);
  final epsilon = step * 1e-4;
  final firstTick = (minSec / step).ceil() * step;
  final ticks = <SpectrogramAxisTick>[];
  for (var sec = firstTick; sec <= maxSec + epsilon; sec += step) {
    if (sec < minSec - epsilon) continue;
    final fraction = ((sec - minSec) / visibleRange).clamp(0.0, 1.0);
    ticks.add(
      SpectrogramAxisTick(
        fraction: fraction,
        label: formatTimeAxis(sec, stepSeconds: step),
      ),
    );
  }
  return ticks;
}
