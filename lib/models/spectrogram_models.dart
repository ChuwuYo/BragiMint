import 'dart:typed_data';

import '../constants.dart';
import 'audio_probe_info.dart';

/// File size and modification timestamp snapshot used to invalidate stale caches.
class SpectrogramFileFingerprint {
  const SpectrogramFileFingerprint({
    required this.sizeBytes,
    required this.modifiedMicros,
  });

  final int sizeBytes;
  final int modifiedMicros;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SpectrogramFileFingerprint &&
        other.sizeBytes == sizeBytes &&
        other.modifiedMicros == modifiedMicros;
  }

  @override
  int get hashCode => Object.hash(sizeBytes, modifiedMicros);
}

/// View parameters that affect spectrogram image rendering.
class SpectrogramViewOptions {
  const SpectrogramViewOptions({
    this.palette = AppConstants.defaultSpectrogramColorPalette,
    this.frequencyRange = AppConstants.defaultSpectrogramFrequencyRange,
  });

  final SpectrogramColorPalette palette;
  final SpectrogramFrequencyRange frequencyRange;

  /// Resolves the upper frequency bound in Hz for FFmpeg `showspectrumpic`.
  /// Returns `0` to indicate the input stream's Nyquist frequency.
  int stopFrequencyHz({int? sampleRate}) {
    final targetHz = switch (frequencyRange) {
      SpectrogramFrequencyRange.full => 0,
      SpectrogramFrequencyRange.upTo24k => 24000,
      SpectrogramFrequencyRange.upTo20k => 20000,
      SpectrogramFrequencyRange.upTo16k => 16000,
    };
    if (targetHz == 0) return 0;
    if (sampleRate != null && sampleRate > 0 && targetHz >= sampleRate ~/ 2) {
      return 0;
    }
    return targetHz;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SpectrogramViewOptions &&
        other.palette == palette &&
        other.frequencyRange == frequencyRange;
  }

  @override
  int get hashCode => Object.hash(palette, frequencyRange);
}

/// Rendered spectrogram image bytes and associated metadata snapshot.
class SpectrogramResult {
  const SpectrogramResult({
    required this.filePath,
    required this.options,
    required this.fingerprint,
    required this.pngBytes,
    required this.generatedAt,
    this.probeInfo,
  });

  final String filePath;
  final SpectrogramViewOptions options;
  final SpectrogramFileFingerprint fingerprint;
  final Uint8List pngBytes;
  final AudioProbeInfo? probeInfo;
  final DateTime generatedAt;
}

/// Structured error thrown by spectrogram generation.
class SpectrogramException implements Exception {
  const SpectrogramException(this.kind, {this.detail});

  final SpectrogramErrorKind kind;
  final String? detail;

  @override
  String toString() => detail == null || detail!.isEmpty
      ? 'SpectrogramException($kind)'
      : 'SpectrogramException($kind: $detail)';
}

/// Item representing an imported audio track in the spectrogram list view.
class SpectrogramTrackItem {
  const SpectrogramTrackItem({
    required this.filePath,
    required this.fileName,
    required this.extension,
    this.probeInfo,
    this.probeFingerprint,
    this.isProbing = false,
    this.probeError,
  });

  final String filePath;
  final String fileName;
  final String extension;
  final AudioProbeInfo? probeInfo;
  final SpectrogramFileFingerprint? probeFingerprint;
  final bool isProbing;
  final String? probeError;

  static const Object _sentinel = Object();

  SpectrogramTrackItem copyWith({
    String? filePath,
    String? fileName,
    String? extension,
    Object? probeInfo = _sentinel,
    Object? probeFingerprint = _sentinel,
    bool? isProbing,
    Object? probeError = _sentinel,
  }) {
    return SpectrogramTrackItem(
      filePath: filePath ?? this.filePath,
      fileName: fileName ?? this.fileName,
      extension: extension ?? this.extension,
      probeInfo: identical(probeInfo, _sentinel)
          ? this.probeInfo
          : probeInfo as AudioProbeInfo?,
      probeFingerprint: identical(probeFingerprint, _sentinel)
          ? this.probeFingerprint
          : probeFingerprint as SpectrogramFileFingerprint?,
      isProbing: isProbing ?? this.isProbing,
      probeError: identical(probeError, _sentinel)
          ? this.probeError
          : probeError as String?,
    );
  }

  /// Formats a duration in seconds as `mm:ss` or `hh:mm:ss`.
  static String? formatDuration(double? seconds) {
    if (seconds == null || !seconds.isFinite || seconds < 0) return null;
    final totalSeconds = seconds.round();
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final secs = totalSeconds % 60;
    String pad2(int value) => value.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${pad2(minutes)}:${pad2(secs)}';
    }
    return '${pad2(minutes)}:${pad2(secs)}';
  }

  /// Formats a sample rate in Hz as `kHz`.
  static String? formatSampleRate(int? sampleRate) {
    if (sampleRate == null || sampleRate <= 0) return null;
    if (sampleRate % 1000 == 0) {
      return '${sampleRate ~/ 1000} kHz';
    }
    return '${(sampleRate / 1000).toStringAsFixed(1)} kHz';
  }

  /// Formats a bit rate in bps as `kbps`.
  static String? formatBitRate(int? bitRate) {
    if (bitRate == null || bitRate <= 0) return null;
    return '${(bitRate / 1000).round()} kbps';
  }
}
