import 'package:flutter/foundation.dart' show immutable;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../constants.dart';
import 'http_download_support.dart';
import 'http_source_support.dart';

@immutable
class GitHubReleaseAsset {
  const GitHubReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
    this.sha256,
  });

  final String name;
  final Uri downloadUrl;
  final int size;
  final String? sha256;

  bool get hasSha256 => sha256 != null && sha256!.isNotEmpty;
}

@immutable
class GitHubRelease {
  const GitHubRelease({
    required this.tagName,
    required this.htmlUrl,
    required this.body,
    required this.assets,
  });

  final String tagName;
  final Uri htmlUrl;
  final String body;
  final List<GitHubReleaseAsset> assets;
}

/// Shared client and strict parser for GitHub Releases API responses.
abstract final class GitHubReleaseSupport {
  static final RegExp _sha256DigestPattern = RegExp(
    r'^sha256:([0-9a-fA-F]{64})$',
  );

  /// Validates a release asset filename to prevent path traversal.
  static String? sanitizeAssetFileName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') return null;
    if (trimmed.contains('/') || trimmed.contains(r'\')) return null;
    if (p.basename(trimmed) != trimmed) return null;
    if (AppConstants.invalidFilenameChars.hasMatch(trimmed)) return null;
    return trimmed;
  }

  /// Parses a GitHub release JSON payload into [GitHubRelease], skipping
  /// drafts, malformed tags, unsafe filenames, and untrusted asset URLs.
  static GitHubRelease? parseReleaseJson(
    Map<String, dynamic> json, {
    required Uri fallbackHtmlUrl,
    required bool Function(Uri uri) isTrustedUri,
  }) {
    if (json['draft'] == true) return null;
    final tagName = json['tag_name'];
    if (tagName is! String || tagName.trim().isEmpty) return null;

    final rawHtmlUrl = json['html_url'];
    final parsedHtmlUrl = rawHtmlUrl is String
        ? Uri.tryParse(rawHtmlUrl)
        : null;
    final htmlUrl = parsedHtmlUrl != null && isTrustedUri(parsedHtmlUrl)
        ? parsedHtmlUrl
        : fallbackHtmlUrl;

    final rawAssets = json['assets'];
    final assets = <GitHubReleaseAsset>[];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        if (item is! Map<String, dynamic>) continue;
        final state = item['state'];
        if (state is String && state != 'uploaded') continue;
        final rawName = item['name'];
        final rawUrl = item['browser_download_url'];
        final rawSize = item['size'];
        if (rawName is! String || rawUrl is! String || rawSize is! int) {
          continue;
        }
        if (rawSize <= 0) continue;
        final safeName = sanitizeAssetFileName(rawName);
        if (safeName == null) continue;
        final uri = Uri.tryParse(rawUrl);
        if (uri == null || !isTrustedUri(uri)) continue;

        String? sha256Hex;
        final digest = item['digest'];
        if (digest is String) {
          final match = _sha256DigestPattern.firstMatch(digest.trim());
          sha256Hex = match?.group(1)?.toLowerCase();
        }
        assets.add(
          GitHubReleaseAsset(
            name: safeName,
            downloadUrl: uri,
            size: rawSize,
            sha256: sha256Hex,
          ),
        );
      }
    }

    final rawBody = json['body'];
    return GitHubRelease(
      tagName: tagName,
      htmlUrl: htmlUrl,
      body: rawBody is String ? rawBody : '',
      assets: List.unmodifiable(assets),
    );
  }

  /// Fetches and parses the latest GitHub Release at [apiUri].
  ///
  /// Throws [DownloadException] on transport, rate-limit, safety, timeout, or
  /// cancellation failures; returns `null` when the payload is invalid JSON or
  /// represents a draft/incomplete release.
  static Future<GitHubRelease?> fetchLatestRelease({
    required http.Client client,
    required Uri apiUri,
    required Uri fallbackHtmlUrl,
    required bool Function(Uri uri) isTrustedUri,
    required Duration timeout,
    int maxBytes = AppConstants.updateApiMaxBytes,
    int maxRedirects = AppConstants.httpMaxRedirects,
    DateTime Function()? clock,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const DownloadException(DownloadErrorKind.cancelled);
    }
    final result = await HttpSourceSupport.fetchBoundedHttps(
      client,
      apiUri,
      maxBytes: maxBytes,
      timeout: timeout,
      clock: clock,
      maxRedirects: maxRedirects,
      headers: const {
        'Accept': AppConstants.githubApiAcceptHeader,
        'X-GitHub-Api-Version': AppConstants.githubApiVersionHeader,
        'User-Agent': AppConstants.appUserAgent,
      },
      validateUri: (target, _, _) => isTrustedUri(target),
      swallowStreamErrors: true,
      swallowSendErrors: true,
      isCancelled: () => cancelToken?.isCancelled ?? false,
      cancelFuture: cancelToken?.cancelled,
    );

    if (cancelToken?.isCancelled == true) {
      throw const DownloadException(DownloadErrorKind.cancelled);
    }

    switch (result) {
      case BoundedFetchHttpError(
        :final statusCode,
        :final retryAfterHeader,
        :final rateLimitRemainingHeader,
      ):
        throw HttpDownloadSupport.httpErrorToException(
          statusCode,
          retryAfterHeader: retryAfterHeader,
          rateLimitRemainingHeader: rateLimitRemainingHeader,
        );
      case BoundedFetchRejected(:final reason):
        throw HttpDownloadSupport.rejectedFailureToException(reason);
      case BoundedFetchSuccess(:final bytes):
        final json = HttpSourceSupport.tryDecodeJsonObject(bytes);
        if (json == null) return null;
        return parseReleaseJson(
          json,
          fallbackHtmlUrl: fallbackHtmlUrl,
          isTrustedUri: isTrustedUri,
        );
    }
  }
}
