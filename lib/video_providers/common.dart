import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

class RegularVideoLinks {
  String? url;
  String? quality;
  String? server;
  bool? isM3U8;
  bool? isDash;
  Map<String, String>? headers;
  String? sizeToken;

  /// Optional ISO 639 code for shared-mux MPEG-TS streams (e.g. Castle/Hampi).
  /// Passed to BetterPlayerDataSource / StreamDownloadStore so the TS PID
  /// filter keeps only this audio language. Null leaves playback unwrapped.
  String? muxedAudioLanguage;

  /// Ordered ISO 639 codes matching PMT audio track order when PMT omits 0x0A descriptors.
  List<String>? muxedAudioOrder;

  String? get effectiveMuxedAudioSpec {
    final lang = muxedAudioLanguage?.trim();
    if (lang == null || lang.isEmpty) return null;
    final order = muxedAudioOrder;
    if (order == null || order.isEmpty) return lang;
    return '$lang|${order.join(',')}';
  }

  RegularVideoLinks({
    this.url,
    this.quality = 'unknown quality',
    this.server,
    this.isM3U8,
    this.isDash,
    this.headers,
    this.sizeToken,
    this.muxedAudioLanguage,
    this.muxedAudioOrder,
  });

  RegularVideoLinks.fromJson(Map<String, dynamic> json) {
    url = json['url'];
    server = json['server']?.toString();
    if (json.containsKey('quality')) {
      quality = json['quality'];
    } else {
      quality = 'unknown quality';
    }
    isM3U8 = json['isM3U8'];
    isDash = json['isDASH'];
    sizeToken = json['sizeToken']?.toString();
    final rawHeaders = json['headers'];
    if (rawHeaders is Map) {
      headers = {
        for (final entry in rawHeaders.entries)
          if (entry.value is String)
            entry.key.toString(): entry.value as String,
      };
    }
  }
}

/// Shared structured diagnostic logging and safe error classification for
/// direct stream providers (Somnath, Kanchipuram, Nalanda).
///
/// Logs hostnames, HTTP statuses, error classes, and step names only — NEVER
/// full URLs, query parameters, tokens, or secrets.
abstract final class ProviderDiag {
  /// Permanent beta diagnostic surface (never flipped off via static const).
  static bool get showBetaProviderDiagnostics => true;

  static String _cachedNetworkLabel = 'unknown';

  static String get currentNetworkLabel => _cachedNetworkLabel;

  /// Resolves current transport type via `connectivity_plus` without failing in unit tests.
  static Future<String> refreshNetworkLabel() async {
    try {
      final results = await Connectivity().checkConnectivity();
      final labels = results
          .where((r) => r != ConnectivityResult.none)
          .map((r) => r.name)
          .toSet()
          .toList()
        ..sort();
      _cachedNetworkLabel = labels.isEmpty ? 'none' : labels.join('+');
    } catch (_) {
      // Keep existing cached label when plugin channel is unavailable (e.g. VM unit tests).
    }
    return _cachedNetworkLabel;
  }

  /// Optional test hook capturing every emitted `[ProviderDiag]` line.
  @visibleForTesting
  static void Function(String line)? logSink;

  /// Extracts hostname only from a URL or bare host string; never returns
  /// paths, query strings, or tokens.
  static String hostOnly(String? raw) {
    if (raw == null) return '-';
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '-';
    final withScheme =
        trimmed.startsWith('http://') || trimmed.startsWith('https://')
            ? trimmed
            : 'https://$trimmed';
    final host = Uri.tryParse(withScheme)?.host.trim() ?? '';
    return host.isEmpty ? '-' : host;
  }

  /// Classifies a thrown transport/runtime error into a short safe label.
  static String classifyError(Object error) {
    final msg = error.toString().toLowerCase();
    if (msg.contains('failed host lookup') ||
        msg.contains('no address associated') ||
        msg.contains('name or service not known') ||
        msg.contains('temporary failure in name resolution') ||
        msg.contains('dns')) {
      return 'DNS';
    }
    if (msg.contains('handshake') ||
        msg.contains('certificate') ||
        msg.contains('tls') ||
        msg.contains('ssl') ||
        msg.contains('x509')) {
      return 'TLS';
    }
    if (msg.contains('connection reset') ||
        msg.contains('connection closed') ||
        msg.contains('broken pipe') ||
        msg.contains('econnreset') ||
        msg.contains('connection aborted')) {
      return 'connect-reset';
    }
    if (msg.contains('timeout') || error.runtimeType.toString().contains('Timeout')) {
      return 'timeout';
    }
    return error.runtimeType.toString();
  }

  /// Classifies an HTTP status code into a short safe class label.
  static String classifyStatus(int? status) {
    if (status == null) return '-';
    if (status == 429) return '429';
    if (status >= 500) return 'HTTP 5xx';
    if (status >= 400) return 'HTTP 4xx';
    return 'HTTP $status';
  }

  /// True only for HTTP 429 (single jittered retry policy).
  static bool isRetryableStatus(int status) => status == 429;

  /// True only for connection reset / aborted errors (single jittered retry).
  static bool isRetryableError(Object error) =>
      classifyError(error) == 'connect-reset';

  /// Emits a `[ProviderDiag]` line containing only safe metadata.
  static void log({
    required String provider,
    required String step,
    String? host,
    int? status,
    String? errorClass,
    int elapsedMs = 0,
    String? detail,
  }) {
    final safeHost = host == null ? '-' : hostOnly(host);
    final safeStatus = status?.toString() ?? '-';
    final safeErr = errorClass ?? (status != null && status >= 400 ? classifyStatus(status) : '-');
    final suffix = (detail != null && detail.trim().isNotEmpty) ? ' ${detail.trim()}' : '';
    final line =
        '[ProviderDiag] provider=$provider step=$step host=$safeHost status=$safeStatus err=$safeErr ms=$elapsedMs$suffix';
    logSink?.call(line);
    debugPrint(line);
  }
}

/// Metadata captured for a provider load/switch/playback exit.
class ProviderDiagMeta {
  const ProviderDiagMeta({
    required this.status,
    required this.stage,
    this.elapsedMs = 0,
    this.exceptionClass,
  });

  final String status;
  final String stage;
  final int elapsedMs;
  final String? exceptionClass;
}

/// Pure formatter for the clipboard diagnostic payload on mobile & TV.
///
/// Always includes provider+code, status/stage/elapsed, title/year/tmdb,
/// version, network placeholder, and either the verbatim sanitized diagnostic
/// or an honest `diag: missing stage=... exception=...` line. Never returns a
/// bare generic literal or leaks URLs/tokens.
String buildProviderDiagCopy({
  required String providerName,
  required String providerCode,
  required String status,
  required String stage,
  int? elapsedMs,
  String? title,
  int? year,
  int? tmdbId,
  String version = '4.5.0+177',
  String? network,
  String? diagnostic,
  String? exceptionClass,
  bool diagGate = true,
}) {
  String sanitize(String raw) {
    var out = raw.trim();
    out = out.replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '<url>');
    out = out.replaceAll(
      RegExp(
        r'\b(cookie|authorization|token|bearer)\s*[:=]\s*\S+',
        caseSensitive: false,
      ),
      r'$1=<redacted>',
    );
    return out.trim();
  }

  final safeTitle = (title != null && title.trim().isNotEmpty)
      ? title.trim()
      : '-';
  final safeYear = year != null && year > 0 ? year.toString() : '-';
  final safeTmdb = tmdbId != null && tmdbId > 0 ? tmdbId.toString() : '-';
  final elapsedPart = elapsedMs != null ? ' elapsed=${elapsedMs}ms' : '';
  final resolvedNetwork = (network != null && network.trim().isNotEmpty)
      ? network.trim()
      : ProviderDiag.currentNetworkLabel;
  final rawDiag = diagnostic != null ? sanitize(diagnostic) : '';
  final diagLine = rawDiag.isNotEmpty
      ? 'diag: $rawDiag'
      : 'diag: missing stage=$stage exception=${exceptionClass ?? 'none'} hasDiag=false gate=$diagGate';

  return <String>[
    'provider: $providerName ($providerCode)',
    'status: $status stage=$stage$elapsedPart gate=$diagGate',
    'title: $safeTitle ($safeYear) tmdb=$safeTmdb',
    'version: $version',
    'network: $resolvedNetwork',
    diagLine,
  ].join('\n');
}

/// Pure formatter for `PlatformException` / playback setup errors without leaking URLs/tokens.
String formatPlaybackSetupError({
  required String errorText,
  String? peCode,
  String? peMessage,
  Object? peDetails,
  required String url,
  Map<String, String>? headers,
  String? formatLabel,
  String? proxyDiag,
}) {
  final detailsStr = peDetails?.toString() ?? '';
  final combined = '${peMessage ?? ''} $detailsStr $errorText';
  final httpMatch = RegExp(
    r'(?:response\s*code|http|status)\s*[:=]?\s*(\d{3})',
    caseSensitive: false,
  ).firstMatch(combined);

  String? peErrorCode;
  if (peDetails is Map && peDetails['errorCode'] != null) {
    peErrorCode = peDetails['errorCode'].toString().trim();
  } else {
    final codeMatch = RegExp(
      r'errorCode\s*[:=]\s*(-?\d+)',
      caseSensitive: false,
    ).firstMatch(combined);
    if (codeMatch != null) {
      peErrorCode = codeMatch.group(1);
    }
  }

  final parsedUri = Uri.tryParse(url.trim());
  final cdnHost = ProviderDiag.hostOnly(url);
  final lower = url.toLowerCase();
  final fmt = (formatLabel != null && formatLabel.isNotEmpty)
      ? formatLabel
      : (lower.contains('.m3u8')
          ? 'hls'
          : (lower.contains('.mpd')
              ? 'dash'
              : (lower.contains('.mp4') ? 'mp4' : 'unknown')));
  final hasCookie = headers != null &&
      headers.keys.any((k) => k.toLowerCase() == 'cookie') &&
      (headers.entries
              .where((e) => e.key.toLowerCase() == 'cookie')
              .firstOrNull
              ?.value
              .trim()
              .isNotEmpty ==
          true);
  final qKeys = parsedUri != null && parsedUri.queryParameters.isNotEmpty
      ? (parsedUri.queryParameters.keys.toList()..sort()).join(',')
      : 'none';

  final parts = <String>[
    if (peCode != null && peCode.trim().isNotEmpty) 'pe_code=${peCode.trim()}',
    if (peErrorCode != null && peErrorCode.isNotEmpty)
      'pe_error_code=$peErrorCode',
    if (httpMatch != null) 'pe_http=${httpMatch.group(1)}',
    'cdn_host=$cdnHost',
    'fmt=$fmt',
    'sign=${hasCookie ? 'yes' : 'no'}',
    'query_keys=$qKeys',
    if (proxyDiag != null && proxyDiag.trim().isNotEmpty) proxyDiag.trim(),
  ];
  return parts.join(' ');
}

/// Pure formatter for Live TV channel clipboard diagnostics on mobile & TV.
String buildLiveTvDiagCopy({
  required String channelName,
  required String channelId,
  required String sourceName,
  required String status,
  required String stage,
  String? mediaType,
  String? host,
  int? elapsedMs,
  String version = '4.5.0+177',
  String? network,
  String? diagnostic,
  String? exceptionClass,
  bool diagGate = true,
}) {
  final metaParts = <String>[
    if (mediaType != null && mediaType.trim().isNotEmpty) 'fmt=${mediaType.trim()}',
    if (host != null && host.trim().isNotEmpty) 'host=${host.trim()}',
  ];
  final combinedDiag = <String>[
    if (diagnostic != null && diagnostic.trim().isNotEmpty) diagnostic.trim(),
    if (metaParts.isNotEmpty) metaParts.join(' '),
  ].join(' ');
  return buildProviderDiagCopy(
    providerName: sourceName,
    providerCode: 'live_tv:$channelId',
    status: status,
    stage: stage,
    elapsedMs: elapsedMs,
    title: channelName,
    version: version,
    network: network,
    diagnostic: combinedDiag.isNotEmpty ? combinedDiag : null,
    exceptionClass: exceptionClass,
    diagGate: diagGate,
  );
}

/// The normalized result returned by every in-app stream provider.
///
/// Keeping this independent of a specific provider lets the player use direct
/// sources (such as VixSrc) and scraper API sources through the same contract.
class ProviderLoadResult {
  const ProviderLoadResult({
    this.videoLinks,
    this.subtitleLinks,
    this.success = false,
    this.errorMessage,
    this.diagnostic,
  });

  final List<RegularVideoLinks>? videoLinks;
  final List<RegularSubtitleLinks>? subtitleLinks;
  final bool success;
  final String? errorMessage;

  /// Short safe failure diagnostic (provider, step, host/status/class only —
  /// never URLs, queries, or tokens) surfaced on beta builds.
  final String? diagnostic;
}

class RegularSubtitleLinks {
  String? url;
  String? language;
  Map<String, String>? headers;
  // Pre-downloaded subtitle file content. When set, the player uses it
  // directly instead of fetching [url], which avoids proxy/header issues.
  String? content;

  RegularSubtitleLinks({this.language, this.url, this.headers, this.content});

  RegularSubtitleLinks.fromJson(Map<String, dynamic> json) {
    url = json['url'] ?? json['file'];
    language = json['lang'] ?? json['label'];
    final rawHeaders = json['headers'];
    if (rawHeaders is Map) {
      headers = {
        for (final entry in rawHeaders.entries)
          if (entry.value is String)
            entry.key.toString(): entry.value as String,
      };
    }
  }
}

/// Dramacool/Viewasian provider

/// Dramacool/Viewasian search
class DCVASearch {
  int? currentPage;
  bool? hasNextPage;
  List<DCVASearchEntry>? results;

  DCVASearch.fromJson(Map<String, dynamic> json) {
    currentPage = json['currentPage'];
    hasNextPage = json['hasNextPage'];
    if (json['results'] != null) {
      results = [];
      json['results'].forEach((v) {
        results!.add(DCVASearchEntry.fromJson(v));
      });
    }
  }
}

class DCVASearchEntry {
  DCVASearchEntry({
    required this.id,
    required this.title,
  });

  String? id;
  String? title;

  DCVASearchEntry.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    title = json['title'];
  }
}

class DCVAInfo {
  String? id;
  String? title;
  String? releaseDate;
  String? message;
  List<DCVAInfoEntries>? episodes;

  DCVAInfo.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    title = json['title'];
    releaseDate = json['releaseDate'];
    if (json.containsKey('message')) {
      message = json['message'];
    }
    if (json['episodes'] != null) {
      episodes = [];
      json['episodes'].forEach((v) {
        episodes!.add(DCVAInfoEntries.fromJson(v));
      });
    }
  }
}

class DCVAInfoEntries {
  String? id;
  String? title;
  String? url;
  String? subType;
  String? episode;

  DCVAInfoEntries.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    title = json['title'];
    url = json['url'];
    episode = json['episode'].toString();
    subType = json['subType'];
  }
}

class DCVAStreamSources {
  DCVAStreamSources(
      {required this.videoLinks,
      required this.videoSubtitles,
      required this.messageExists});

  List<DCVAVideoLinks>? videoLinks;
  List<DCVASubLinks>? videoSubtitles;

  bool? messageExists;

  DCVAStreamSources.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('sources') && json['sources'] != null) {
      videoLinks = [];
      json['sources'].forEach((v) {
        videoLinks!.add(DCVAVideoLinks.fromJson(v));
      });
    }
    if (json.containsKey('subtitles') && json['subtitles'] != null) {
      videoSubtitles = [];
      json['subtitles'].forEach((v) {
        videoSubtitles!.add(DCVASubLinks.fromJson(v));
      });
    }
    if (json.containsKey('message')) {
      messageExists = true;
    }
  }
}

class DCVAVideoLinks extends RegularVideoLinks {
  DCVAVideoLinks.fromJson(super.json) : super.fromJson();
}

class DCVASubLinks extends RegularSubtitleLinks {
  DCVASubLinks.fromJson(super.json) : super.fromJson();
}
