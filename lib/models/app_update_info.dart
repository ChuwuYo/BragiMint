import 'package:flutter/foundation.dart';

/// Semantic version parsed from app constants or GitHub release tags.
///
/// Accepts optional leading `v`/`V` and ignores `+build` metadata when
/// comparing precedence, following SemVer 2.0.0 §10–§11.
@immutable
class AppVersion implements Comparable<AppVersion> {
  const AppVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.prerelease = const [],
  });

  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  static final RegExp _semverPattern = RegExp(
    r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  );
  static final RegExp _digitsOnly = RegExp(r'^\d+$');

  /// Parses [raw] into an [AppVersion], returning `null` if invalid.
  static AppVersion? tryParse(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    final match = _semverPattern.firstMatch(trimmed);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3)!);
    if (major == null || minor == null || patch == null) return null;
    final rawPre = match.group(4);
    final prerelease = rawPre == null || rawPre.isEmpty
        ? const <String>[]
        : rawPre.split('.');
    if (prerelease.any((id) => id.isEmpty)) return null;
    return AppVersion(
      major: major,
      minor: minor,
      patch: patch,
      prerelease: List.unmodifiable(prerelease),
    );
  }

  /// Display string without leading `v` or build metadata.
  String get normalized {
    final base = '$major.$minor.$patch';
    return prerelease.isEmpty ? base : '$base-${prerelease.join('.')}';
  }

  /// Display string prefixed with `v`.
  String get tag => 'v$normalized';

  @override
  int compareTo(AppVersion other) {
    final majorCmp = major.compareTo(other.major);
    if (majorCmp != 0) return majorCmp;
    final minorCmp = minor.compareTo(other.minor);
    if (minorCmp != 0) return minorCmp;
    final patchCmp = patch.compareTo(other.patch);
    if (patchCmp != 0) return patchCmp;

    final thisPre = prerelease;
    final otherPre = other.prerelease;
    if (thisPre.isEmpty && otherPre.isEmpty) return 0;
    if (thisPre.isEmpty) return 1;
    if (otherPre.isEmpty) return -1;

    final minLen = thisPre.length < otherPre.length
        ? thisPre.length
        : otherPre.length;
    for (var i = 0; i < minLen; i++) {
      final a = thisPre[i];
      final b = otherPre[i];
      if (a == b) continue;
      final aNum = _digitsOnly.hasMatch(a) ? int.tryParse(a) : null;
      final bNum = _digitsOnly.hasMatch(b) ? int.tryParse(b) : null;
      if (aNum != null && bNum != null) return aNum.compareTo(bNum);
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return a.compareTo(b);
    }
    return thisPre.length.compareTo(otherPre.length);
  }

  bool isNewerThan(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppVersion &&
          other.major == major &&
          other.minor == minor &&
          other.patch == patch &&
          listEquals(other.prerelease, prerelease);

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, Object.hashAll(prerelease));

  @override
  String toString() => normalized;
}

/// Downloadable release asset exposed by GitHub Releases REST API.
@immutable
class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
    this.sha256,
  });

  final String name;
  final Uri downloadUrl;
  final int size;
  final String? sha256;

  bool get hasSha256 => sha256 != null && sha256!.length == 64;
}

/// Metadata for the latest published release.
@immutable
class AppUpdateRelease {
  const AppUpdateRelease({
    required this.version,
    required this.tagName,
    required this.name,
    required this.body,
    required this.htmlUrl,
    required this.assets,
    this.publishedAt,
    this.isPrerelease = false,
  });

  final AppVersion version;
  final String tagName;
  final String name;
  final String body;
  final Uri htmlUrl;
  final List<UpdateAsset> assets;
  final DateTime? publishedAt;
  final bool isPrerelease;
}
