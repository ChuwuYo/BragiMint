import 'dart:convert';

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/lyric_document.dart';
import 'package:bragimint/services/http_source_support.dart';
import 'package:bragimint/services/lyrics/lyric_parser.dart';
import 'package:bragimint/services/lyrics/lyrics_source.dart';
import 'package:bragimint/services/lyrics/qrc_decryptor.dart';

/// QQ 音乐在线歌词源（支持逐字 QRC 3DES 解密、行级 LRC、翻译与罗马音）。
class QqMusicLyricsSource extends HttpLyricsSource {
  QqMusicLyricsSource({super.client, super.timeout});

  static final Uri _musicuUri = Uri.parse(
    'https://u.y.qq.com/cgi-bin/musicu.fcg',
  );
  static final Uri _lyricDownloadUri = Uri.parse(
    'https://c.y.qq.com/qqmusic/fcgi-bin/lyric_download.fcg',
  );
  static final RegExp _artistSplit = RegExp(r'\s*[/／、]\s*');
  static final RegExp _cdataWrap = RegExp(r'^<!\[CDATA\[([\s\S]*)\]\]>$');
  static final RegExp _albumMidPattern = RegExp(r'^[A-Za-z0-9]+$');

  @override
  LyricSourceId get id => LyricSourceId.qq;

  @override
  Future<({List<LyricCandidate> candidates, LyricSourceIssue? issue})>
  searchWithDiagnostics(
    LyricSearchQuery query, {
    int limit = AppConstants.lyricSearchLimit,
  }) async {
    final keyword = query.keyword;
    if (keyword.isEmpty || limit <= 0) {
      return (candidates: const <LyricCandidate>[], issue: null);
    }

    final deadline = DateTime.now().add(timeout);
    final primaryTimeoutMs = (timeout.inMilliseconds * 0.6).round().clamp(
      1,
      timeout.inMilliseconds > 0 ? timeout.inMilliseconds : 1,
    );
    final primaryTimeout = Duration(milliseconds: primaryTimeoutMs);

    LyricSourceIssue? primaryIssue;
    try {
      final primary = await _searchMusicu(
        keyword,
        limit,
        timeout: primaryTimeout,
      );
      if (primary.candidates.isNotEmpty) return primary;
      primaryIssue = primary.issue;
    } on Object catch (error) {
      primaryIssue = LyricSourceHelpers.issueFromError(error);
    }

    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      return (
        candidates: const <LyricCandidate>[],
        issue:
            primaryIssue ??
            const LyricSourceIssue(
              state: LyricSourceHealthState.timeout,
              message: 'QQ Music search timed out',
              retryable: false,
            ),
      );
    }
    late final ({List<LyricCandidate> candidates, LyricSourceIssue? issue})
    fallback;
    try {
      fallback = await _searchSmartbox(keyword, limit, timeout: remaining);
    } on Object catch (error) {
      fallback = (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.issueFromError(error),
      );
    }
    return LyricSourceHelpers.selectFallbackSearchResult(
      fallback: fallback,
      primaryIssue: primaryIssue,
    );
  }

  Future<({List<LyricCandidate> candidates, LyricSourceIssue? issue})>
  _searchMusicu(String keyword, int limit, {required Duration timeout}) async {
    final payload = jsonEncode({
      'comm': {
        'ct': 20,
        'cv': 1859,
        'uin': '0',
        'format': 'json',
        'platform': 'yqq',
      },
      'req_1': {
        'method': 'DoSearchForQQMusicDesktop',
        'module': 'music.search.SearchCgiService',
        'param': {
          'num_per_page': limit,
          'page_num': 1,
          'query': keyword,
          'search_type': 0,
        },
      },
    });

    final response = await client
        .post(
          _musicuUri,
          headers: const {
            'Referer': 'https://c.y.qq.com/',
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: utf8.encode(payload),
        )
        .timeout(timeout);

    final parsed = LyricSourceHelpers.decodeSearchJsonResponse(
      response,
      sourceLabel: 'QQ Music musicu',
      requestUri: _musicuUri,
    );
    final decoded = parsed.json;
    if (decoded == null) {
      return (candidates: const <LyricCandidate>[], issue: parsed.issue);
    }
    final rootCode = decoded['code'];
    if (rootCode != null) {
      if (rootCode is! num) {
        return (
          candidates: const <LyricCandidate>[],
          issue: LyricSourceHelpers.parseError(
            'QQ Music musicu search returned invalid code payload',
          ),
        );
      }
      if (rootCode != 0) {
        return (
          candidates: const <LyricCandidate>[],
          issue: LyricSourceHelpers.apiError(
            'QQ Music musicu API error $rootCode',
            code: rootCode,
            uri: response.request?.url ?? _musicuUri,
          ),
        );
      }
    }
    final req1 = decoded['req_1'];
    if (req1 is! Map<String, dynamic>) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.parseError(
          'QQ Music musicu search returned invalid req_1 payload',
        ),
      );
    }
    final reqCode = req1['code'];
    if (reqCode is! num) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.parseError(
          'QQ Music musicu search returned invalid req_1.code payload',
        ),
      );
    }
    if (reqCode != 0) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.apiError(
          'QQ Music musicu API error $reqCode',
          code: reqCode,
          uri: response.request?.url ?? _musicuUri,
        ),
      );
    }
    final data = req1['data'];
    if (data is! Map<String, dynamic>) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.parseError(
          'QQ Music musicu search returned invalid data payload',
        ),
      );
    }
    final body = data['body'];
    if (body is! Map<String, dynamic>) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.parseError(
          'QQ Music musicu search returned invalid body payload',
        ),
      );
    }

    final songList =
        (body['song'] is Map<String, dynamic>
            ? (body['song'] as Map<String, dynamic>)['list']
            : null) ??
        body['item_song'];
    if (songList is! List) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.parseError(
          'QQ Music musicu search returned invalid song list payload',
        ),
      );
    }

    final candidates = <LyricCandidate>[];
    for (final item in songList) {
      if (item is! Map<String, dynamic>) continue;
      final songId = item['id'];
      final rawTitle = item['name'] ?? item['title'];
      final title = rawTitle is String ? rawTitle : '';
      if (songId == null || title.trim().isEmpty) continue;

      final artists = <String>[];
      final singers = item['singer'];
      if (singers is List) {
        for (final singer in singers) {
          if (singer is Map<String, dynamic>) {
            final rawName = singer['name'];
            final name = rawName is String ? rawName.trim() : '';
            if (name.isNotEmpty) artists.add(name);
          }
        }
      }

      final rawAlbum = item['album'];
      final albumName = rawAlbum is Map<String, dynamic>
          ? (rawAlbum['name'] ?? rawAlbum['title'])
          : null;
      final album = albumName is String ? albumName.trim() : '';
      final rawAlbumPmid = rawAlbum is Map<String, dynamic>
          ? rawAlbum['pmid']
          : null;
      final rawAlbumMid = rawAlbum is Map<String, dynamic>
          ? rawAlbum['mid']
          : null;
      final albumPmid = rawAlbumPmid is String ? rawAlbumPmid.trim() : '';
      final albumMid = rawAlbumMid is String ? rawAlbumMid.trim() : '';
      final photoId =
          albumPmid.isNotEmpty && _albumMidPattern.hasMatch(albumPmid)
          ? albumPmid
          : (albumMid.isNotEmpty && _albumMidPattern.hasMatch(albumMid)
                ? albumMid
                : '');
      final coverUrl = photoId.isNotEmpty
          ? 'https://y.gtimg.cn/music/photo_new/T002R800x800M000$photoId.jpg'
          : '';
      final coverFallbackUrl = photoId.isNotEmpty
          ? 'https://y.gtimg.cn/music/photo_new/T002R500x500M000$photoId.jpg'
          : '';
      final interval = item['interval'];
      final durationMs = interval is num && interval > 0
          ? (interval * 1000).round()
          : null;
      final rawMid = item['mid'];
      final mid = rawMid is String ? rawMid.trim() : '';
      final extra = <String, String>{
        if (mid.isNotEmpty) 'mid': mid,
        if (coverUrl.isNotEmpty) 'coverUrl': coverUrl,
        if (coverFallbackUrl.isNotEmpty) 'coverFallbackUrl': coverFallbackUrl,
      };

      candidates.add(
        LyricCandidate(
          sourceId: LyricSourceId.qq,
          id: '$songId',
          title: title.trim(),
          artists: List<String>.unmodifiable(artists),
          album: album,
          durationMs: durationMs,
          hasVerbatimHint: true,
          extra: extra.isEmpty ? const {} : extra,
        ),
      );
      if (candidates.length >= limit) break;
    }
    return (candidates: candidates, issue: null);
  }

  Future<({List<LyricCandidate> candidates, LyricSourceIssue? issue})>
  _searchSmartbox(
    String keyword,
    int limit, {
    required Duration timeout,
  }) async {
    final uri = Uri.https('c.y.qq.com', '/splcloud/fcgi-bin/smartbox_new.fcg', {
      'key': keyword,
      'format': 'json',
    });
    final response = await client
        .get(uri, headers: const {'Referer': 'https://y.qq.com/'})
        .timeout(timeout);

    final parsed = LyricSourceHelpers.decodeSearchJsonResponse(
      response,
      sourceLabel: 'QQ Music smartbox',
      requestUri: uri,
    );
    final decoded = parsed.json;
    if (decoded == null) {
      return (candidates: const <LyricCandidate>[], issue: parsed.issue);
    }
    final code = decoded['code'];
    if (code != null) {
      if (code is! num) {
        return (
          candidates: const <LyricCandidate>[],
          issue: LyricSourceHelpers.parseError(
            'QQ Music smartbox search returned invalid code payload',
          ),
        );
      }
      if (code != 0) {
        return (
          candidates: const <LyricCandidate>[],
          issue: LyricSourceHelpers.apiError(
            'QQ Music smartbox API error $code',
            code: code,
            uri: response.request?.url ?? uri,
          ),
        );
      }
    }
    final data = decoded['data'];
    if (data is! Map<String, dynamic>) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.parseError(
          'QQ Music smartbox search returned invalid data payload',
        ),
      );
    }
    final song = data['song'];
    if (song == null && (code == null || code == 0)) {
      return (candidates: const <LyricCandidate>[], issue: null);
    }
    if (song is! Map<String, dynamic>) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.parseError(
          'QQ Music smartbox search returned invalid song payload',
        ),
      );
    }
    final items = song['itemlist'];
    if (items == null && LyricSourceHelpers.isZeroCount(song['count'])) {
      return (candidates: const <LyricCandidate>[], issue: null);
    }
    if (items is! List) {
      return (
        candidates: const <LyricCandidate>[],
        issue: LyricSourceHelpers.parseError(
          'QQ Music smartbox search returned invalid itemlist payload',
        ),
      );
    }

    final candidates = <LyricCandidate>[];
    for (final item in items) {
      if (item is! Map<String, dynamic>) continue;
      final songId = item['id'];
      final rawTitle = item['name'];
      final title = rawTitle is String ? rawTitle : '';
      if (songId == null || title.trim().isEmpty) continue;

      final rawSinger = item['singer'];
      final singerText = rawSinger is String ? rawSinger.trim() : '';
      final artists = singerText.isEmpty
          ? const <String>[]
          : singerText
                .split(_artistSplit)
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
      final rawMid = item['mid'];
      final mid = rawMid is String ? rawMid.trim() : '';

      candidates.add(
        LyricCandidate(
          sourceId: LyricSourceId.qq,
          id: '$songId',
          title: title.trim(),
          artists: List<String>.unmodifiable(artists),
          hasVerbatimHint: true,
          extra: mid.isEmpty ? const {} : {'mid': mid},
        ),
      );
      if (candidates.length >= limit) break;
    }
    return (candidates: candidates, issue: null);
  }

  @override
  Future<LyricDocument?> fetchLyrics(LyricCandidate candidate) async {
    final response = await client
        .post(
          _lyricDownloadUri,
          headers: const {'Referer': 'https://c.y.qq.com/'},
          body: {
            'version': '15',
            'miniversion': '82',
            'lrctype': '4',
            'musicid': candidate.id,
          },
        )
        .timeout(timeout);

    HttpSourceSupport.ensureOk(
      response,
      'QQ Music lyric fetch failed with status ${response.statusCode}',
      _lyricDownloadUri,
    );

    final rawXml = utf8
        .decode(response.bodyBytes, allowMalformed: true)
        .replaceAll('<!--', '')
        .replaceAll('-->', '');

    final origText = _decodeTagPayload(rawXml, 'content');
    if (origText == null) return null;

    final origDoc = LyricParser.parse(origText, source: 'qq');
    if (origDoc.isEmpty) return null;

    final transText = _decodeTagPayload(rawXml, 'contentts');
    final romaText = _decodeTagPayload(rawXml, 'contentroma');

    final transDoc = transText != null
        ? LyricParser.parse(transText, splitInlineTranslation: false)
        : null;
    final romaDoc = romaText != null
        ? LyricParser.parse(romaText, splitInlineTranslation: false)
        : null;

    final merged = LyricParser.mergeTracks(
      original: origDoc,
      translation: transDoc,
      romanization: romaDoc,
    );

    return LyricSourceHelpers.enrichDocumentMetadata(
      merged,
      candidate,
      source: 'qq',
    );
  }

  static String? _decodeTagPayload(String xml, String tagName) {
    final pattern = RegExp(
      '<$tagName\\b[^>]*>([\\s\\S]*?)</$tagName>',
      caseSensitive: false,
    );
    final match = pattern.firstMatch(xml);
    if (match == null) return null;
    var inner = match.group(1)!.trim();
    final cdata = _cdataWrap.firstMatch(inner);
    if (cdata != null) {
      inner = cdata.group(1)!.trim();
    }
    if (inner.isEmpty) return null;
    if (QrcDecryptor.isHex(inner)) {
      try {
        return QrcDecryptor.decryptHex(inner);
      } on FormatException {
        return null;
      }
    }
    return inner;
  }
}
