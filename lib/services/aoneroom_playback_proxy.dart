import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Returns true when [url] should be routed through [AoneroomPlaybackProxy].
///
/// Matches real provider codeNames (`direct:kanchipuram`, `direct:netmirror`,
/// `kanchipuram`, `nalanda`) OR Aoneroom/Hakunaymatata/Macdn CDN hosts,
/// while leaving HLS (`.m3u8`) and already-proxied `127.0.0.1` URLs direct.
bool shouldProxyAoneroomSource({
  String? providerCode,
  required String url,
}) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  if (AoneroomPlaybackProxy.instance.isProxyUrl(trimmed)) return false;

  final lower = trimmed.toLowerCase();
  if (lower.contains('.m3u8') || uri.path.toLowerCase().contains('.m3u8')) {
    return false;
  }

  final rawCode = (providerCode ?? '').trim().toLowerCase();
  final bareCode = rawCode.startsWith('direct:')
      ? rawCode.substring('direct:'.length)
      : rawCode;
  if (bareCode == 'kanchipuram' ||
      bareCode == 'nalanda' ||
      bareCode == 'netmirror') {
    return true;
  }

  final host = uri.host.toLowerCase();
  return host == 'hakunaymatata.com' ||
      host.endsWith('.hakunaymatata.com') ||
      host == 'aoneroom.com' ||
      host.endsWith('.aoneroom.com') ||
      host.contains('macdn');
}

class _ProxyTarget {
  _ProxyTarget({
    required this.upstreamUrl,
    required this.userAgent,
  }) : host = Uri.tryParse(upstreamUrl)?.host ?? '-';

  final String upstreamUrl;
  final String userAgent;
  final String host;
  String refererTry = '-';
  String cdnStatus = '-';
  String rangeUsed = 'no';
  int activeRequests = 0;
}

/// Loopback HTTP proxy for Kanchipuram/Nalanda/Aoneroom MP4 CDN playback.
///
/// Mirrors Miku's loopback proxy strategy:
/// - No Cookie sent by default.
/// - Referer ladder: `123movienow.cc` -> `h5.aoneroom.com` -> `none` (omitted)
///   on 401/403/429 or per-attempt network exception/timeout.
/// - Forwards `Range`; converts incoming `HEAD` to upstream `GET` (suppressing body).
/// - Sends `Accept-Encoding: identity` upstream and uses a strict response header whitelist.
/// - Exposes `.mp4` suffix proxy URLs and safe diagnostics (`proxy=on`, `referer_try`, `cdn_status`, `host`, `range`).
class AoneroomPlaybackProxy {
  AoneroomPlaybackProxy._({http.Client Function()? clientFactory})
      : _clientFactory = clientFactory;

  @visibleForTesting
  factory AoneroomPlaybackProxy.forTest({
    http.Client Function()? clientFactory,
  }) =>
      AoneroomPlaybackProxy._(clientFactory: clientFactory);

  static final AoneroomPlaybackProxy instance = AoneroomPlaybackProxy._();

  static const String _defaultUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static const List<({String? referer, String label})> _refererLadder = [
    (referer: 'https://123movienow.cc/', label: '123mn'),
    (referer: 'https://h5.aoneroom.com/', label: 'h5'),
    (referer: null, label: 'none'),
  ];

  final http.Client Function()? _clientFactory;
  HttpServer? _server;
  Future<HttpServer>? _starting;
  final Map<String, _ProxyTarget> _targets = <String, _ProxyTarget>{};
  int _nextId = 0;

  Future<HttpServer> _ensureServer() async {
    final existing = _server;
    if (existing != null) return existing;
    final inflight = _starting;
    if (inflight != null) return inflight;
    final fut = () async {
      try {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        _server = server;
        server.listen(_handleRequest, onError: (_) {});
        return server;
      } finally {
        _starting = null;
      }
    }();
    _starting = fut;
    return fut;
  }

  Future<String> registerUrl(
    String upstreamUrl, {
    String? userAgent,
  }) async {
    final server = await _ensureServer();
    final id = 's${++_nextId}';
    _targets[id] = _ProxyTarget(
      upstreamUrl: upstreamUrl,
      userAgent: (userAgent != null && userAgent.trim().isNotEmpty)
          ? userAgent.trim()
          : _defaultUa,
    );
    if (_targets.length > 64) {
      final evictKey = _targets.keys.firstWhere(
        (k) => k != id && (_targets[k]?.activeRequests ?? 0) == 0,
        orElse: () => '',
      );
      if (evictKey.isNotEmpty) {
        _targets.remove(evictKey);
      }
    }
    return 'http://127.0.0.1:${server.port}/stream/$id/video.mp4';
  }

  String? _extractStreamId(Uri? uri, {bool requireLoopbackHost = true}) {
    if (uri == null) return null;
    if (requireLoopbackHost && uri.host != '127.0.0.1') return null;
    final segs = uri.pathSegments;
    if (segs.length == 2 && segs[0] == 'stream') {
      return segs[1];
    }
    if (segs.length == 3 && segs[0] == 'stream' && segs[2] == 'video.mp4') {
      return segs[1];
    }
    return null;
  }

  bool isProxyUrl(String url) => _extractStreamId(Uri.tryParse(url)) != null;

  String? originalUrlForProxyUrl(String url) {
    final id = _extractStreamId(Uri.tryParse(url));
    if (id == null) return null;
    return _targets[id]?.upstreamUrl;
  }

  String? diagForProxyUrl(String url) {
    final id = _extractStreamId(Uri.tryParse(url));
    if (id == null) return null;
    final target = _targets[id];
    if (target == null) return null;
    return 'proxy=on referer_try=${target.refererTry} '
        'cdn_status=${target.cdnStatus} host=${target.host} '
        'range=${target.rangeUsed}';
  }

  Future<void> close() async {
    final srv = _server;
    _server = null;
    _starting = null;
    _targets.clear();
    await srv?.close(force: true);
  }

  Future<void> _boundedDrain(Stream<List<int>> stream) async {
    final sub = stream.listen((_) {}, onError: (_) {}, cancelOnError: true);
    try {
      await sub.asFuture<void>().timeout(const Duration(milliseconds: 500));
    } catch (_) {
    } finally {
      await sub.cancel().catchError((_) {});
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final id = _extractStreamId(request.uri, requireLoopbackHost: false);
    if (id == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final target = _targets[id];
    if (target == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    target.activeRequests++;
    final isHead = request.method.toUpperCase() == 'HEAD';
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    target.rangeUsed =
        (rangeHeader != null && rangeHeader.trim().isNotEmpty) ? 'yes' : 'no';

    final tryLabels = <String>[];
    final statusLabels = <String>[];
    final client = _clientFactory?.call() ?? http.Client();
    http.StreamedResponse? finalRes;

    try {
      for (var i = 0; i < _refererLadder.length; i++) {
        final step = _refererLadder[i];
        tryLabels.add(step.label);

        final req = http.Request('GET', Uri.parse(target.upstreamUrl));
        req.followRedirects = true;
        req.headers['User-Agent'] = target.userAgent;
        req.headers['Accept-Encoding'] = 'identity';
        if (step.referer != null) {
          req.headers['Referer'] = step.referer!;
        }
        if (rangeHeader != null && rangeHeader.trim().isNotEmpty) {
          req.headers['Range'] = rangeHeader.trim();
        }
        // Deliberately NO Cookie header by default.

        try {
          final res =
              await client.send(req).timeout(const Duration(seconds: 12));
          statusLabels.add('${res.statusCode}');

          final shouldRetry = i + 1 < _refererLadder.length &&
              (res.statusCode == 401 ||
                  res.statusCode == 403 ||
                  res.statusCode == 429);
          if (shouldRetry) {
            await _boundedDrain(res.stream);
            continue;
          }
          finalRes = res;
          break;
        } catch (_) {
          statusLabels.add('err');
          if (i + 1 < _refererLadder.length) {
            continue;
          }
          rethrow;
        }
      }

      target.refererTry = tryLabels.join('->');
      target.cdnStatus = statusLabels.join('->');

      if (finalRes == null) {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
        return;
      }

      request.response.statusCode = finalRes.statusCode;

      // Strict response header whitelist (never copy Content-Encoding).
      final upstreamCt = finalRes.headers['content-type']?.trim() ?? '';
      final normalizedCt = (upstreamCt.isEmpty ||
              upstreamCt.toLowerCase().contains('octet-stream'))
          ? 'video/mp4'
          : upstreamCt;
      request.response.headers.set(HttpHeaders.contentTypeHeader, normalizedCt);

      final acceptRanges = finalRes.headers['accept-ranges']?.trim();
      request.response.headers.set(
        HttpHeaders.acceptRangesHeader,
        (acceptRanges != null && acceptRanges.isNotEmpty)
            ? acceptRanges
            : 'bytes',
      );

      final contentEncoding =
          finalRes.headers['content-encoding']?.trim().toLowerCase() ?? '';
      final isCompressed =
          contentEncoding.isNotEmpty && contentEncoding != 'identity';

      final contentRange = finalRes.headers['content-range']?.trim();
      if (!isCompressed &&
          contentRange != null &&
          contentRange.toLowerCase().startsWith('bytes ')) {
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          contentRange,
        );
      }

      final contentLength = finalRes.headers['content-length']?.trim();
      if (!isCompressed &&
          contentLength != null &&
          contentLength.isNotEmpty) {
        final parsedLen = int.tryParse(contentLength);
        if (parsedLen != null && parsedLen >= 0) {
          request.response.contentLength = parsedLen;
        }
      }
      request.response.headers.set(HttpHeaders.connectionHeader, 'close');

      if (isHead) {
        await _boundedDrain(finalRes.stream);
        await request.response.close();
      } else {
        await finalRes.stream.pipe(request.response);
      }
    } catch (_) {
      if (tryLabels.isNotEmpty) target.refererTry = tryLabels.join('->');
      if (statusLabels.isEmpty) statusLabels.add('err');
      target.cdnStatus = statusLabels.join('->');
      try {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      } catch (_) {}
    } finally {
      target.activeRequests--;
      client.close();
    }
  }

  @visibleForTesting
  Future<void> closeForTest() async {
    final s = _server;
    _server = null;
    _starting = null;
    _targets.clear();
    if (s != null) {
      await s.close(force: true);
    }
  }
}
