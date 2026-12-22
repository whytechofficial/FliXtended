import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

import 'common.dart';

/// Holds an ephemeral Play v2 ECDH P-256 + HKDF-SHA256 crypto session.
class PlayV2CryptoSession {
  const PlayV2CryptoSession({
    required this.kid,
    required this.site,
    required this.aesKey,
    required this.signKey,
    required this.expiresAt,
  });

  final String kid;
  final String site;
  final Uint8List aesKey;
  final Uint8List signKey;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

/// Kanchipuram (MovieBox / aoneroom) direct multi-audio provider — Play v2.
///
/// Display name: **Kanchipuram**
/// Caption: "Movies & Series | Multi-audio dubs | Hindi · Tamil · Telugu · Malayalam · Kannada"
///
/// Protocol (Dec 22, 2026 rework):
/// - Legacy `/subject/play` is dead (403 `PLAY_V2_REQUIRED`) and is NEVER called.
/// - Discovers the rotating player domain via
///   `GET /wefeed-h5api-bff/media-player/get-domain` (cached 300s).
/// - Bootstraps a guest JWT via ranking-list `X-Client-Token` → `x-user.token`
///   presented as `Authorization: Bearer <token>`, failing over across
///   [defaultIdentities] (`h5.aoneroom.com`, `movieboxapp.in`, `h5.inmoviebox.com`).
///   `moviebox.ph` is never used.
/// - Establishes an ephemeral ECDH P-256 crypto session via
///   `POST /wefeed-h5api-bff/play/crypto/session` (TTL 1800s, IP-bound),
///   derives AES-256-GCM + HMAC-SHA256 keys via HKDF-SHA256, signs
///   `GET /wefeed-h5api-bff/subject/play/v2` requests, and decrypts payloads.
/// - Searches with `POST /subject/search` body `{"keyword":"..."}` ONLY; on
///   miss, falls back to NetMirror resolve (`/api/aoneroom/resolve`) and plays
///   directly without letting `/detail` 404s gate play.
/// - Guest quality cap is 480p; labels returned qualities honestly as returned.
class Kanchipuram {
  static const defaultApiHosts = <String>[
    'https://h5-api.aoneroom.com',
  ];

  /// Alias kept for callers referencing the previous constant name.
  static const defaultHosts = defaultApiHosts;

  static const defaultHostIdentities = <String>[
    'h5.aoneroom.com',
    'movieboxapp.in',
    'h5.inmoviebox.com',
  ];

  static const defaultPlayerDomainFallback = 'https://mzfi.me';
  static const defaultResolveHost = 'https://net78.cc';
  static const defaultTimezone = 'Asia/Kolkata';
  static const defaultRequestLang = 'en';

  static const _maxDubs = 6;
  static const _timeout = Duration(seconds: 20);
  static const _playerDomainTtl = Duration(seconds: 300);
  static const _cryptoSessionTtl = Duration(seconds: 1800);
  static const _tokenTtl = Duration(hours: 6);
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36';
  static const _playSignVersion = '1';
  static const _genericError = 'Unable to play from Kanchipuram right now';

  static const _priorityLanOrder = <String>[
    'hi',
    'ta',
    'te',
    'ml',
    'kn',
    'en',
  ];

  static const _lanNames = <String, String>{
    'hi': 'Hindi',
    'ta': 'Tamil',
    'te': 'Telugu',
    'ml': 'Malayalam',
    'kn': 'Kannada',
    'bn': 'Bengali',
    'mr': 'Marathi',
    'gu': 'Gujarati',
    'pa': 'Punjabi',
    'ur': 'Urdu',
    'en': 'English',
    'ja': 'Japanese',
    'ko': 'Korean',
    'zh': 'Chinese',
    'es': 'Spanish',
    'fr': 'French',
    'de': 'German',
    'ru': 'Russian',
    'ar': 'Arabic',
    'pt': 'Portuguese',
    'it': 'Italian',
  };

  static final Random _rng = Random.secure();

  static List<String> _apiHosts = List<String>.of(defaultApiHosts);
  static List<String> _identities = List<String>.of(defaultHostIdentities);
  static String _playerDomainFallback = defaultPlayerDomainFallback;
  static String _resolveHost = defaultResolveHost;
  static String _timezone = defaultTimezone;
  static String _requestLang = defaultRequestLang;
  static bool _enabled = true;

  static ({String domain, DateTime fetchedAt})? _cachedPlayerDomain;
  static ({String token, String identity, DateTime fetchedAt})? _cachedJwt;
  static PlayV2CryptoSession? _cachedCryptoSession;
  static String? _cachedFingerprint;

  /// Optional test hook overriding the jittered backoff delay on HTTP 429.
  @visibleForTesting
  static Duration Function(int seed)? retryDelayOverride;

  /// Optional test hook overriding clock for cache TTL tests.
  @visibleForTesting
  static DateTime Function()? nowOverride;

  static DateTime _now() => nowOverride?.call() ?? DateTime.now();

  static List<String> get configuredHosts => List<String>.unmodifiable(_apiHosts);
  static List<String> get configuredIdentities =>
      List<String>.unmodifiable(_identities);
  static String get playerDomainFallback => _playerDomainFallback;
  static String get resolveHost => _resolveHost;
  static String get timezone => _timezone;
  static String get requestLang => _requestLang;
  static bool get enabled => _enabled;

  static String get _clientInfo => jsonEncode(<String, String>{
        'timezone': _timezone,
      });

  /// Updates Remote Config–controlled hosts, identities, headers, and switch.
  static void configure({
    List<String>? hosts,
    List<String>? identities,
    String? playerDomainFallback,
    String? resolveHost,
    String? timezone,
    String? requestLang,
    bool? enabled,
  }) {
    if (hosts != null) {
      final cleaned = hosts
          .map(_normalizeHost)
          .where((h) => h.isNotEmpty)
          .toSet()
          .toList(growable: false);
      if (cleaned.isNotEmpty) _apiHosts = cleaned;
    }
    if (identities != null) {
      final cleaned = identities
          .map(_normalizeIdentity)
          .where((h) => h.isNotEmpty && !h.contains('moviebox.ph'))
          .toSet()
          .toList(growable: false);
      if (cleaned.isNotEmpty) _identities = cleaned;
    }
    if (playerDomainFallback != null) {
      final norm = _normalizeHost(playerDomainFallback);
      if (norm.isNotEmpty) _playerDomainFallback = norm;
    }
    if (resolveHost != null) {
      final norm = _normalizeHost(resolveHost);
      if (norm.isNotEmpty) _resolveHost = norm;
    }
    if (timezone != null && timezone.trim().isNotEmpty) {
      _timezone = timezone.trim();
    }
    if (requestLang != null && requestLang.trim().isNotEmpty) {
      _requestLang = requestLang.trim();
    }
    if (enabled != null) {
      _enabled = enabled;
    }
  }

  /// Clears all cached sessions, JWTs, and discovered player domain.
  static void clearSession() {
    _cachedPlayerDomain = null;
    _cachedJwt = null;
    _cachedCryptoSession = null;
  }

  /// Parses a Remote Config host list supplied as JSON array or CSV.
  static List<String> parseHostList(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map(_normalizeHost)
            .where((h) => h.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {}
    return trimmed
        .split(RegExp(r'[\s,]+'))
        .map(_normalizeHost)
        .where((h) => h.isNotEmpty)
        .toList(growable: false);
  }

  /// Parses a Remote Config hostname list (identities without scheme).
  static List<String> parseIdentityList(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map(_normalizeIdentity)
            .where((h) => h.isNotEmpty && !h.contains('moviebox.ph'))
            .toList(growable: false);
      }
    } catch (_) {}
    return trimmed
        .split(RegExp(r'[\s,]+'))
        .map(_normalizeIdentity)
        .where((h) => h.isNotEmpty && !h.contains('moviebox.ph'))
        .toList(growable: false);
  }

  static String _normalizeHost(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return '';
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      value = 'https://$value';
    }
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      return '';
    }
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  }

  static String _normalizeIdentity(String raw) {
    var value = raw.trim().toLowerCase();
    value = value.replaceFirst(RegExp(r'^https?://'), '');
    final slash = value.indexOf('/');
    if (slash >= 0) value = value.substring(0, slash);
    return value.trim();
  }

  // ---------------------------------------------------------------------------
  // Play v2 cryptography (ECDH P-256 + HKDF-SHA256 + HMAC-SHA256 + AES-256-GCM)
  // ---------------------------------------------------------------------------

  static String _b64UrlEncode(Uint8List bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  static Uint8List _b64UrlDecode(String value) {
    final normalized = base64Url.normalize(value.trim());
    return Uint8List.fromList(base64Url.decode(normalized));
  }

  static FortunaRandom _secureRandom() {
    final seed = Uint8List.fromList(
      List<int>.generate(32, (_) => _rng.nextInt(256)),
    );
    return FortunaRandom()..seed(KeyParameter(seed));
  }

  /// Generates an ephemeral ECDH P-256 (prime256v1) keypair and returns the
  /// uncompressed 65-byte SEC1 public point encoded as base64url (no padding).
  static ({
    ECPrivateKey privateKey,
    ECPublicKey publicKey,
    String publicKeyB64Url,
  }) generateEcdhP256KeyPair() {
    final domain = ECDomainParameters('prime256v1');
    final generator = ECKeyGenerator()
      ..init(
        ParametersWithRandom(
          ECKeyGeneratorParameters(domain),
          _secureRandom(),
        ),
      );
    final pair = generator.generateKeyPair();
    final priv = pair.privateKey as ECPrivateKey;
    final pub = pair.publicKey as ECPublicKey;
    final encoded = Uint8List.fromList(pub.Q!.getEncoded(false));
    return (
      privateKey: priv,
      publicKey: pub,
      publicKeyB64Url: _b64UrlEncode(encoded),
    );
  }

  /// Computes the 32-byte raw ECDH P-256 shared secret (x-coordinate).
  static Uint8List computeEcdhSharedSecret({
    required ECPrivateKey privateKey,
    required String serverPublicKeyB64Url,
  }) {
    final domain = ECDomainParameters('prime256v1');
    final serverBytes = _b64UrlDecode(serverPublicKeyB64Url);
    final serverPoint = domain.curve.decodePoint(serverBytes);
    if (serverPoint == null) {
      throw const FormatException('Invalid server P-256 public key');
    }
    final serverPub = ECPublicKey(serverPoint, domain);
    final agreement = ECDHBasicAgreement()..init(privateKey);
    final secret = agreement.calculateAgreement(serverPub);
    final out = Uint8List(32);
    var v = secret;
    for (var i = 31; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v = v >> 8;
    }
    return out;
  }

  /// RFC 5869 HKDF-SHA256 using `package:crypto`.
  static Uint8List hkdfSha256({
    required Uint8List ikm,
    required Uint8List salt,
    required Uint8List info,
    int length = 32,
  }) {
    final effectiveSalt = salt.isEmpty ? Uint8List(32) : salt;
    final prk = crypto.Hmac(crypto.sha256, effectiveSalt).convert(ikm).bytes;
    final result = BytesBuilder(copy: false);
    List<int> prev = const <int>[];
    var counter = 1;
    while (result.length < length) {
      final input = BytesBuilder(copy: false)
        ..add(prev)
        ..add(info)
        ..addByte(counter);
      prev = crypto.Hmac(crypto.sha256, prk).convert(input.takeBytes()).bytes;
      result.add(prev);
      counter++;
    }
    return Uint8List.fromList(result.takeBytes().sublist(0, length));
  }

  /// Wire encoding for HKDF info labels: JSON UTF-8 array matching spec
  /// `["wefeed-play",1,kid,site]` and `["wefeed-play-sign",1,kid,site]`.
  /// Reported in final report for cross-check against Vision's probe.
  static Uint8List encodeHkdfInfo(String label, String kid, String site) =>
      Uint8List.fromList(utf8.encode(jsonEncode(<Object>[label, 1, kid, site])));

  /// Wire encoding for AES-256-GCM AAD: JSON UTF-8 array `[1,kid,site,request_id]`.
  static Uint8List encodePlayV2Aad({
    required String kid,
    required String site,
    required String requestId,
  }) =>
      Uint8List.fromList(utf8.encode(jsonEncode(<Object>[1, kid, site, requestId])));

  /// Derives AES-256-GCM and HMAC-SHA256 keys from the ECDH shared secret.
  static ({Uint8List aesKey, Uint8List signKey}) derivePlayV2Keys({
    required Uint8List sharedSecret,
    required Uint8List salt,
    required String kid,
    required String site,
  }) {
    final aesKey = hkdfSha256(
      ikm: sharedSecret,
      salt: salt,
      info: encodeHkdfInfo('wefeed-play', kid, site),
      length: 32,
    );
    final signKey = hkdfSha256(
      ikm: sharedSecret,
      salt: salt,
      info: encodeHkdfInfo('wefeed-play-sign', kid, site),
      length: 32,
    );
    return (aesKey: aesKey, signKey: signKey);
  }

  /// Canonical request string signed with HMAC-SHA256 for Play v2 headers.
  static String buildPlayV2CanonicalString({
    required String method,
    required String pathAndQuery,
    required String requestId,
    required String timestamp,
    required String kid,
    required String fingerprint,
  }) =>
      <String>[
        method.toUpperCase(),
        pathAndQuery,
        kid,
        requestId,
        timestamp,
        _playSignVersion,
        fingerprint,
      ].join('\n');

  /// Computes base64url HMAC-SHA256 signature over [canonical].
  static String signPlayV2Request({
    required Uint8List signKey,
    required String canonical,
  }) {
    final mac = crypto.Hmac(crypto.sha256, signKey)
        .convert(utf8.encode(canonical))
        .bytes;
    return _b64UrlEncode(Uint8List.fromList(mac));
  }

  static String _randomIdHex(int byteLength) {
    final bytes = List<int>.generate(byteLength, (_) => _rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _fingerprint() =>
      _cachedFingerprint ??= _randomIdHex(16);

  /// Builds signed Play v2 request headers for a single request.
  static Map<String, String> buildPlayV2Headers({
    required PlayV2CryptoSession session,
    required String method,
    required String pathAndQuery,
    String? requestId,
    String? timestamp,
    String? fingerprint,
  }) {
    final reqId = requestId ?? _randomIdHex(16);
    final ts = timestamp ??
        (_now().millisecondsSinceEpoch ~/ 1000).toString();
    final fp = fingerprint ?? _fingerprint();
    final canonical = buildPlayV2CanonicalString(
      method: method,
      pathAndQuery: pathAndQuery,
      requestId: reqId,
      timestamp: ts,
      kid: session.kid,
      fingerprint: fp,
    );
    final signature = signPlayV2Request(
      signKey: session.signKey,
      canonical: canonical,
    );
    return <String, String>{
      'X-Play-Key-Id': session.kid,
      'X-Play-Request-Id': reqId,
      'X-Play-Sign-Version': _playSignVersion,
      'X-Play-Timestamp': ts,
      'X-Play-Signature': signature,
      'X-Play-Fingerprint': fp,
    };
  }

  /// Encrypts plaintext using AES-256-GCM (used by unit tests with fixed vectors).
  @visibleForTesting
  static ({String ivB64Url, String ciphertextB64Url}) encryptPlayV2ForTest({
    required Uint8List aesKey,
    required Uint8List iv,
    required Uint8List aad,
    required String plaintext,
  }) {
    final cipher = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(aesKey), 128, iv, aad));
    final input = Uint8List.fromList(utf8.encode(plaintext));
    final out = cipher.process(input);
    return (
      ivB64Url: _b64UrlEncode(iv),
      ciphertextB64Url: _b64UrlEncode(out),
    );
  }

  /// Decrypts an AES-256-GCM encrypted Play v2 payload with AAD
  /// `[1,kid,site,request_id]`. Supports common envelope layouts (`iv`/`nonce`,
  /// `ciphertext`/`data`/`payload`, optional separate `tag`).
  static Map<String, dynamic>? decryptPlayV2Payload({
    required PlayV2CryptoSession session,
    required String requestId,
    required Object? payload,
  }) {
    if (payload == null) return null;
    Map<String, dynamic>? envelope;
    if (payload is Map<String, dynamic>) {
      envelope = payload;
    } else if (payload is String) {
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map<String, dynamic>) envelope = decoded;
      } catch (_) {}
    }
    if (envelope == null) return null;

    final ivRaw = (envelope['iv'] ?? envelope['nonce'])?.toString().trim() ?? '';
    final ctRaw = (envelope['ciphertext'] ??
            envelope['cipherText'] ??
            envelope['payload'] ??
            envelope['data'])
        ?.toString()
        .trim() ??
        '';
    final tagRaw = envelope['tag']?.toString().trim() ?? '';
    if (ivRaw.isEmpty || ctRaw.isEmpty) {
      // If the response already contains unencrypted streams, allow it through.
      if (envelope['streams'] is List ||
          envelope['hls'] is List ||
          envelope['dash'] is List) {
        return envelope;
      }
      return null;
    }

    try {
      final iv = _b64UrlDecode(ivRaw);
      final ctBytes = _b64UrlDecode(ctRaw);
      final input = tagRaw.isNotEmpty
          ? Uint8List.fromList(<int>[...ctBytes, ..._b64UrlDecode(tagRaw)])
          : ctBytes;
      final aad = encodePlayV2Aad(
        kid: session.kid,
        site: session.site,
        requestId: requestId,
      );
      final cipher = GCMBlockCipher(AESEngine())
        ..init(false, AEADParameters(KeyParameter(session.aesKey), 128, iv, aad));
      final plainBytes = cipher.process(input);
      final decoded = jsonDecode(utf8.decode(plainBytes));
      if (decoded is Map<String, dynamic>) {
        final data = decoded['data'];
        if (data is Map<String, dynamic>) return data;
        return decoded;
      }
    } catch (e) {
      debugPrint('[Kanchipuram] play/v2 decrypt failed: $e');
    }
    return null;
  }

  /// Creates (or returns cached) Play v2 ECDH session.
  static Future<PlayV2CryptoSession?> _ensureCryptoSession(
    String apiHost, {
    bool forceRefresh = false,
    http.Client? client,
  }) async {
    if (!forceRefresh &&
        _cachedCryptoSession != null &&
        !_cachedCryptoSession!.isExpired) {
      return _cachedCryptoSession;
    }
    final pair = generateEcdhP256KeyPair();
    final uri = Uri.parse('$apiHost/wefeed-h5api-bff/play/crypto/session');
    final jwt = await _ensureGuestJwt(apiHost, client: client);
    final headers = _bffHeaders(jwt: jwt, jsonBody: true);
    final body = jsonEncode(<String, Object>{
      'v': 1,
      'client_public_key': pair.publicKeyB64Url,
    });
    final res = await _sendWith429Retry(
      () => client != null
          ? client.post(uri, headers: headers, body: body)
          : http.post(uri, headers: headers, body: body),
      step: 'crypto_session',
    );
    if (res == null || res.statusCode != 200) {
      debugPrint(
        '[Kanchipuram] crypto_session failed status=${res?.statusCode ?? 'err'}',
      );
      return null;
    }
    try {
      final obj = jsonDecode(utf8.decode(res.bodyBytes));
      final data = obj is Map<String, dynamic>
          ? (obj['data'] is Map<String, dynamic>
              ? obj['data'] as Map<String, dynamic>
              : obj)
          : null;
      if (data == null) return null;
      final kid = data['kid']?.toString().trim() ?? '';
      final saltRaw = data['salt']?.toString().trim() ?? '';
      final serverPub = data['server_public_key']?.toString().trim() ?? '';
      final site = data['site']?.toString().trim() ?? '';
      final ttlSec = (data['ttl'] as num?)?.toInt() ??
          _cryptoSessionTtl.inSeconds;
      if (kid.isEmpty || saltRaw.isEmpty || serverPub.isEmpty) {
        debugPrint('[Kanchipuram] crypto_session missing fields');
        return null;
      }
      final secret = computeEcdhSharedSecret(
        privateKey: pair.privateKey,
        serverPublicKeyB64Url: serverPub,
      );
      final salt = _b64UrlDecode(saltRaw);
      final keys = derivePlayV2Keys(
        sharedSecret: secret,
        salt: salt,
        kid: kid,
        site: site,
      );
      final session = PlayV2CryptoSession(
        kid: kid,
        site: site,
        aesKey: keys.aesKey,
        signKey: keys.signKey,
        expiresAt: _now().add(Duration(seconds: ttlSec.clamp(60, 1800))),
      );
      _cachedCryptoSession = session;
      return session;
    } catch (e) {
      debugPrint('[Kanchipuram] crypto_session parse/derive failed: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // HTTP helper (429 / connection reset single jittered retry)
  // ---------------------------------------------------------------------------

  static Future<http.Response?> _sendWith429Retry(
    Future<http.Response> Function() send, {
    required String step,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await send().timeout(_timeout);
        if (res.statusCode == 429 && attempt == 0) {
          debugPrint('[Kanchipuram] $step HTTP 429 — retrying once with backoff');
          final delay = retryDelayOverride != null
              ? retryDelayOverride!(0)
              : Duration(milliseconds: 350 + _rng.nextInt(450));
          if (delay > Duration.zero) await Future<void>.delayed(delay);
          continue;
        }
        return res;
      } catch (e) {
        final msg = e.toString().toLowerCase();
        final isReset = msg.contains('connection reset') ||
            msg.contains('socketexception') ||
            msg.contains('clientexception');
        if (isReset && attempt == 0) {
          debugPrint('[Kanchipuram] $step connection reset — retrying once');
          final delay = retryDelayOverride != null
              ? retryDelayOverride!(1)
              : Duration(milliseconds: 300 + _rng.nextInt(400));
          if (delay > Duration.zero) await Future<void>.delayed(delay);
          continue;
        }
        debugPrint('[Kanchipuram] $step network error: ${e.runtimeType}');
        return null;
      }
    }
    return null;
  }

  static Map<String, String> _bffHeaders({
    String? jwt,
    String? playerOrigin,
    String? referer,
    bool jsonBody = false,
  }) {
    return <String, String>{
      'User-Agent': _userAgent,
      'Accept': 'application/json',
      if (jsonBody) 'Content-Type': 'application/json',
      'x-client-info': _clientInfo,
      'x-request-lang': _requestLang,
      if (jwt != null && jwt.isNotEmpty) 'Authorization': 'Bearer $jwt',
      if (playerOrigin != null && playerOrigin.isNotEmpty)
        'Origin': playerOrigin,
      if (referer != null && referer.isNotEmpty) 'Referer': referer,
    };
  }

  // ---------------------------------------------------------------------------
  // Player-domain discovery (cached 300s)
  // ---------------------------------------------------------------------------

  static Future<String> discoverPlayerDomain(
    String apiHost, {
    bool forceRefresh = false,
    http.Client? client,
  }) async {
    final cached = _cachedPlayerDomain;
    if (!forceRefresh &&
        cached != null &&
        _now().difference(cached.fetchedAt) < _playerDomainTtl) {
      return cached.domain;
    }
    final uri = Uri.parse('$apiHost/wefeed-h5api-bff/media-player/get-domain');
    final jwt = await _ensureGuestJwt(apiHost, client: client);
    final res = await _sendWith429Retry(
      () => client != null
          ? client.get(uri, headers: _bffHeaders(jwt: jwt))
          : http.get(uri, headers: _bffHeaders(jwt: jwt)),
      step: 'get_domain',
    );
    if (res != null && res.statusCode == 200) {
      try {
        final obj = jsonDecode(utf8.decode(res.bodyBytes));
        String? raw;
        if (obj is Map<String, dynamic>) {
          final data = obj['data'];
          if (data is String) {
            raw = data;
          } else if (data is Map<String, dynamic>) {
            raw = (data['domain'] ?? data['url'] ?? data['host'])?.toString();
          } else {
            raw = (obj['domain'] ?? obj['url'] ?? obj['host'])?.toString();
          }
        }
        final normalized = raw != null ? _normalizeHost(raw) : '';
        if (normalized.isNotEmpty) {
          _cachedPlayerDomain = (domain: normalized, fetchedAt: _now());
          debugPrint('[Kanchipuram] discovered player domain host=${Uri.parse(normalized).host}');
          return normalized;
        }
      } catch (_) {}
    }
    debugPrint('[Kanchipuram] get-domain fallback used');
    _cachedPlayerDomain = (domain: _playerDomainFallback, fetchedAt: _now());
    return _playerDomainFallback;
  }

  static String _buildPlayerReferer({
    required String playerDomain,
    required String detailPath,
    required String subjectId,
    required bool isTv,
  }) {
    final typePath = isTv ? '/tv/detail' : '/movie/detail';
    return '$playerDomain/movies/$detailPath?id=$subjectId&type=$typePath';
  }

  // ---------------------------------------------------------------------------
  // Identity / JWT bootstrap via ranking-list → X-Client-Token → x-user.token
  // ---------------------------------------------------------------------------

  static String? _extractTokenFromXUser(String? xUser) {
    if (xUser == null || xUser.isEmpty) return null;
    try {
      final decoded = jsonDecode(xUser);
      if (decoded is Map<String, dynamic>) {
        final t = decoded['token']?.toString().trim();
        if (t != null && t.isNotEmpty) return t;
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> _ensureGuestJwt(
    String apiHost, {
    bool forceRefresh = false,
    http.Client? client,
  }) async {
    final cached = _cachedJwt;
    if (!forceRefresh &&
        cached != null &&
        _now().difference(cached.fetchedAt) < _tokenTtl) {
      return cached.token;
    }

    for (final identity in _identities) {
      try {
        // Step 1: ranking-list bootstrap to obtain X-Client-Token.
        final rankUri = Uri.parse(
          '$apiHost/wefeed-h5api-bff/subject/ranking-list',
        ).replace(queryParameters: <String, String>{'host': identity});
        final rankRes = await _sendWith429Retry(
          () => client != null
              ? client.get(rankUri, headers: _bffHeaders())
              : http.get(rankUri, headers: _bffHeaders()),
          step: 'jwt_ranking_list',
        );
        if (rankRes == null) continue;

        final directToken = _extractTokenFromXUser(rankRes.headers['x-user']);
        if (directToken != null) {
          _cachedJwt = (
            token: directToken,
            identity: identity,
            fetchedAt: _now(),
          );
          return directToken;
        }

        final clientToken = rankRes.headers['x-client-token']?.trim();
        // Step 2: exchange/present X-Client-Token at /home?host={identity}.
        final homeUri = Uri.parse('$apiHost/wefeed-h5api-bff/home')
            .replace(queryParameters: <String, String>{'host': identity});
        final homeHeaders = <String, String>{
          ..._bffHeaders(),
          if (clientToken != null && clientToken.isNotEmpty)
            'X-Client-Token': clientToken,
        };
        final homeRes = await _sendWith429Retry(
          () => client != null
              ? client.get(homeUri, headers: homeHeaders)
              : http.get(homeUri, headers: homeHeaders),
          step: 'jwt_home_exchange',
        );
        if (homeRes == null) continue;

        var token = _extractTokenFromXUser(homeRes.headers['x-user']);
        if (token == null) {
          final cookie = homeRes.headers['set-cookie'];
          final m = cookie != null
              ? RegExp(r'token=([^;\s]+)').firstMatch(cookie)
              : null;
          if (m != null) token = m.group(1);
        }
        if (token == null && clientToken != null && clientToken.isNotEmpty) {
          // If the server only issues X-Client-Token, treat it as fallback JWT.
          token = clientToken;
        }
        if (token != null && token.isNotEmpty) {
          _cachedJwt = (
            token: token,
            identity: identity,
            fetchedAt: _now(),
          );
          return token;
        }
      } catch (e) {
        debugPrint('[Kanchipuram] jwt bootstrap failed for $identity: $e');
      }
    }
    debugPrint('[Kanchipuram] jwt bootstrap exhausted all identities');
    return null;
  }

  // ---------------------------------------------------------------------------
  // Search + matching + dub parsing
  // ---------------------------------------------------------------------------

  static final RegExp _suffixTagRegex = RegExp(
    r'\s*\[(?:hindi|tamil|telugu|malayalam|kannada|bengali|marathi|punjabi|gujarati|english|korean|japanese|chinese|spanish|french|cam|hdcam|ts|dub|dubbed|org|original)[^\]]*\]',
    caseSensitive: false,
  );

  /// Strips trailing `[Language]` and `[CAM]` tags while preserving the
  /// extracted language label if present.
  static ({String cleanTitle, String? dubLanguage}) stripSuffixTags(
    String rawTitle,
  ) {
    String? lang;
    for (final m in _suffixTagRegex.allMatches(rawTitle)) {
      final inner = m.group(0)!.replaceAll(RegExp(r'[\[\]]'), '').trim().toLowerCase();
      if (inner == 'cam' || inner == 'hdcam' || inner == 'ts') continue;
      for (final entry in _lanNames.entries) {
        if (inner.contains(entry.value.toLowerCase()) || inner == entry.key) {
          lang ??= entry.value;
          break;
        }
      }
    }
    final cleaned = rawTitle
        .replaceAll(_suffixTagRegex, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return (cleanTitle: cleaned, dubLanguage: lang);
  }

  static String _normalizeTitle(String value) => stripSuffixTags(value)
      .cleanTitle
      .toLowerCase()
      .replaceAll(RegExp(r'\([^)]*\)'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static String _stripPunctuation(String value) => value
      .replaceAll(RegExp(r'[^a-zA-Z0-9\s]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _formatDubLabel(Map<String, dynamic> dub) {
    if (dub['original'] == true) return 'Original';
    final code = dub['lanCode']?.toString().trim().toLowerCase() ?? '';
    if (_lanNames.containsKey(code)) return _lanNames[code]!;
    final raw = dub['lanName']?.toString().trim() ?? '';
    final cleaned = raw
        .replaceAll(RegExp(r'\s+dub\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+audio\b', caseSensitive: false), '')
        .trim();
    return cleaned.isNotEmpty ? cleaned : 'Dub';
  }

  static int _dubSortPriority({
    required bool isOriginal,
    required String lanCode,
  }) {
    if (isOriginal) return -1;
    final idx = _priorityLanOrder.indexOf(lanCode.toLowerCase());
    return idx >= 0 ? idx : _priorityLanOrder.length;
  }

  /// Pure parser for `data.subject.dubs[]`. Keeps only audio tracks
  /// (`type == 0`), drops subtitle-only entries (`type == 1`), puts Original
  /// first, orders `hi/ta/te/ml/kn/en`, and caps at [_maxDubs].
  static List<
      ({
        String label,
        String lanCode,
        String sid,
        String dp,
        bool isOriginal,
      })> parseDubs(Object? rawDubs) {
    if (rawDubs is! List) return const [];
    final items = <({
      String label,
      String lanCode,
      String sid,
      String dp,
      bool isOriginal,
      int priority,
    })>[];
    final seen = <String>{};
    for (final entry in rawDubs.whereType<Map<String, dynamic>>()) {
      final type = (entry['type'] as num?)?.toInt();
      if (type != null && type != 0) continue;
      final lanName = entry['lanName']?.toString().toLowerCase() ?? '';
      if (lanName.contains(' sub')) continue;
      final sid = entry['subjectId']?.toString().trim() ?? '';
      final dp = entry['detailPath']?.toString().trim() ?? '';
      if (sid.isEmpty || dp.isEmpty) continue;
      if (!seen.add('$sid|$dp')) continue;
      final isOriginal = entry['original'] == true;
      final lanCode = entry['lanCode']?.toString().trim().toLowerCase() ?? '';
      items.add((
        label: _formatDubLabel(entry),
        lanCode: lanCode,
        sid: sid,
        dp: dp,
        isOriginal: isOriginal,
        priority: _dubSortPriority(isOriginal: isOriginal, lanCode: lanCode),
      ));
    }
    items.sort((a, b) => a.priority.compareTo(b.priority));
    return items
        .take(_maxDubs)
        .map((e) => (
              label: e.label,
              lanCode: e.lanCode,
              sid: e.sid,
              dp: e.dp,
              isOriginal: e.isOriginal,
            ))
        .toList(growable: false);
  }

  /// Strictly filters and ranks search items:
  /// - Accepts `subjectType` 1 (movie) / 2 (series) matching [isTv]
  /// - ALWAYS rejects `subjectType` 6 (music)
  /// - Strips `[Language]` and `[CAM]` tags before exact normalized title match
  /// - Requires year within ±1 when both are known
  static List<Map<String, dynamic>> pickMatchingSubjects(
    List<Map<String, dynamic>> items, {
    required String title,
    required bool isTv,
    int? releaseYear,
  }) {
    final target = _normalizeTitle(title);
    if (target.isEmpty) return const <Map<String, dynamic>>[];
    final expectedType = isTv ? 2 : 1;

    final matches = <({Map<String, dynamic> item, int score})>[];
    for (final item in items) {
      final st = (item['subjectType'] as num?)?.toInt();
      if (st == 6) continue; // Music — always reject.
      if (st != null && st != expectedType) continue;
      final rawTitle = item['title']?.toString() ?? '';
      final candidate = _normalizeTitle(rawTitle);
      if (candidate.isEmpty || candidate != target) continue;

      final releaseDate = item['releaseDate']?.toString() ?? '';
      final year = releaseDate.length >= 4
          ? int.tryParse(releaseDate.substring(0, 4))
          : null;
      var score = 10;
      if (releaseYear != null && year != null) {
        final diff = (year - releaseYear).abs();
        if (diff == 0) {
          score += 5;
        } else if (diff == 1) {
          score += 3;
        } else {
          continue;
        }
      }
      if (!rawTitle.contains('[')) score += 2;
      if (item['hasResource'] == true) score += 1;
      matches.add((item: item, score: score));
    }
    matches.sort((a, b) => b.score.compareTo(a.score));
    return matches.map((m) => m.item).toList(growable: false);
  }

  /// Picks the single best matching search result for [title].
  static Map<String, dynamic>? pickBestMatch(
    List<Map<String, dynamic>> items, {
    required String title,
    required bool isTv,
    int? releaseYear,
  }) {
    final list = pickMatchingSubjects(
      items,
      title: title,
      isTv: isTv,
      releaseYear: releaseYear,
    );
    return list.isEmpty ? null : list.first;
  }

  /// Generates de-duplicated title variants for search/resolve fallback.
  static List<String> buildTitleVariants({
    required String title,
    String? originalTitle,
    List<String> alternativeTitles = const <String>[],
  }) {
    final variants = <String>[];
    void add(String? v) {
      final t = v?.trim() ?? '';
      if (t.isNotEmpty && !variants.contains(t)) variants.add(t);
    }

    add(title);
    add(_stripPunctuation(title));
    if (originalTitle != null) {
      add(originalTitle);
      add(_stripPunctuation(originalTitle));
    }
    for (final alt in alternativeTitles) {
      add(alt);
      add(_stripPunctuation(alt));
    }
    return variants;
  }

  /// Searches using `POST /subject/search` with body `{"keyword":"..."}` ONLY
  /// (never sends `page`/`perPage`/`subjectType`).
  static Future<({String host, List<Map<String, dynamic>> items})?> _search({
    required String keyword,
    required List<String> hosts,
    http.Client? client,
  }) async {
    final body = jsonEncode(<String, Object>{'keyword': keyword});
    for (final host in hosts) {
      var jwt = await _ensureGuestJwt(host, client: client);
      for (var authAttempt = 0; authAttempt < 2; authAttempt++) {
        final uri = Uri.parse('$host/wefeed-h5api-bff/subject/search');
        final res = await _sendWith429Retry(
          () => client != null
              ? client.post(uri, headers: _bffHeaders(jwt: jwt, jsonBody: true), body: body)
              : http.post(uri, headers: _bffHeaders(jwt: jwt, jsonBody: true), body: body),
          step: 'search',
        );
        if (res == null) break;
        if ((res.statusCode == 401 || res.statusCode == 403) && authAttempt == 0) {
          debugPrint('[Kanchipuram] search ${res.statusCode} — refreshing JWT once');
          jwt = await _ensureGuestJwt(host, forceRefresh: true, client: client);
          continue;
        }
        if (res.statusCode != 200) {
          debugPrint('[Kanchipuram] search failed status=${res.statusCode}');
          break;
        }
        try {
          final obj = jsonDecode(utf8.decode(res.bodyBytes));
          if (obj is! Map<String, dynamic> || obj['code'] != 0) break;
          final data = obj['data'];
          final rawItems = data is Map<String, dynamic> ? data['items'] : null;
          if (rawItems is! List) break;
          return (
            host: host,
            items: rawItems.whereType<Map<String, dynamic>>().toList(growable: false),
          );
        } catch (e) {
          debugPrint('[Kanchipuram] search parse error: $e');
          break;
        }
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>?> _fetchDetail({
    required String detailPath,
    required String apiHost,
    http.Client? client,
  }) async {
    final jwt = await _ensureGuestJwt(apiHost, client: client);
    final uri = Uri.parse('$apiHost/wefeed-h5api-bff/detail')
        .replace(queryParameters: <String, String>{'detailPath': detailPath});
    final res = await _sendWith429Retry(
      () => client != null
          ? client.get(uri, headers: _bffHeaders(jwt: jwt))
          : http.get(uri, headers: _bffHeaders(jwt: jwt)),
      step: 'detail',
    );
    if (res == null || res.statusCode != 200) return null;
    try {
      final obj = jsonDecode(utf8.decode(res.bodyBytes));
      if (obj is Map<String, dynamic> && obj['code'] == 0) {
        final data = obj['data'];
        if (data is Map<String, dynamic>) return data;
      }
    } catch (_) {}
    return null;
  }

  /// Calls NetMirror's `/api/aoneroom/resolve` endpoint for search-miss fallback.
  /// Shared with Nalanda (Fix 2b).
  static Future<List<({String label, String lanCode, String sid, String dp, bool isOriginal})>>
      resolveAoneroomDubs({
    required String title,
    required bool isTv,
    int? releaseYear,
    String? resolveHostOverride,
    http.Client? client,
  }) async {
    final base = _normalizeHost(resolveHostOverride ?? _resolveHost);
    if (base.isEmpty) return const [];
    final params = <String, String>{
      'type': isTv ? 'tv' : 'movie',
      'title': title.trim(),
      if (releaseYear != null && releaseYear > 0) 'year': '$releaseYear',
    };
    final uri = Uri.parse('$base/api/aoneroom/resolve')
        .replace(queryParameters: params);
    final res = await _sendWith429Retry(
      () => client != null
          ? client.get(uri, headers: const {'User-Agent': _userAgent, 'Accept': 'application/json'})
          : http.get(uri, headers: const {'User-Agent': _userAgent, 'Accept': 'application/json'}),
      step: 'resolve',
    );
    if (res == null || res.statusCode != 200) {
      debugPrint('[Kanchipuram] resolve miss status=${res?.statusCode ?? 'err'}');
      return const [];
    }
    try {
      final obj = jsonDecode(utf8.decode(res.bodyBytes));
      final rawList = <Map<String, dynamic>>[];
      if (obj is Map<String, dynamic>) {
        for (final key in ['dubs', 'subjects', 'results', 'items', 'data']) {
          final v = obj[key];
          if (v is List && v.isNotEmpty) {
            rawList.addAll(v.whereType<Map<String, dynamic>>());
            break;
          }
        }
        if (rawList.isEmpty) {
          final sid = (obj['sid'] ?? obj['subjectId'])?.toString().trim() ?? '';
          final dp = (obj['dp'] ?? obj['detailPath'])?.toString().trim() ?? '';
          if (sid.isNotEmpty && dp.isNotEmpty) {
            rawList.add(obj);
          }
        }
      } else if (obj is List) {
        rawList.addAll(obj.whereType<Map<String, dynamic>>());
      }
      final parsed = <({
        String label,
        String lanCode,
        String sid,
        String dp,
        bool isOriginal,
        int priority,
      })>[];
      final seen = <String>{};
      for (final item in rawList) {
        final sid =
            (item['sid'] ?? item['subjectId'] ?? item['id'])?.toString().trim() ??
                '';
        final dp = (item['dp'] ?? item['detailPath'] ?? item['path'])
                ?.toString()
                .trim() ??
            '';
        if (sid.isEmpty || dp.isEmpty || !seen.add('$sid|$dp')) continue;
        final rawLang = (item['language'] ??
                item['lang'] ??
                item['lanName'] ??
                item['label'] ??
                item['audio'] ??
                item['name'] ??
                '')
            .toString()
            .trim();
        final lanCode =
            (item['lanCode'] ?? item['code'] ?? '').toString().trim().toLowerCase();
        final isOriginal = item['isOriginal'] == true ||
            item['original'] == true ||
            rawLang.toLowerCase().contains('original');
        final label = isOriginal
            ? 'Original'
            : (rawLang.isNotEmpty ? rawLang : (_lanNames[lanCode] ?? 'Dub'));
        parsed.add((
          label: label,
          lanCode: lanCode,
          sid: sid,
          dp: dp,
          isOriginal: isOriginal,
          priority: _dubSortPriority(isOriginal: isOriginal, lanCode: lanCode),
        ));
      }
      parsed.sort((a, b) => a.priority.compareTo(b.priority));
      return parsed
          .take(_maxDubs)
          .map((e) => (
                label: e.label,
                lanCode: e.lanCode,
                sid: e.sid,
                dp: e.dp,
                isOriginal: e.isOriginal,
              ))
          .toList(growable: false);
    } catch (e) {
      debugPrint('[Kanchipuram] resolve parse error: $e');
      return const [];
    }
  }

  /// Calls `GET /wefeed-h5api-bff/subject/play/v2` with signed headers and
  /// decrypts the AES-256-GCM response payload. Retries once on:
  /// - play auth failure (fresh crypto session + JWT)
  /// - play 403 or 200-with-empty-streams (rediscovered player domain)
  static Future<({String playerDomain, Map<String, dynamic> data})?>
      _fetchPlayV2({
    required String apiHost,
    required String sid,
    required String dp,
    required bool isTv,
    required int season,
    required int episode,
    http.Client? client,
  }) async {
    var domainRediscovered = false;
    var sessionRefreshed = false;
    var jwtRefreshed = false;

    for (var attempt = 0; attempt < 3; attempt++) {
      final playerDomain = await discoverPlayerDomain(
        apiHost,
        forceRefresh: domainRediscovered && attempt > 0,
        client: client,
      );
      final jwt = await _ensureGuestJwt(
        apiHost,
        forceRefresh: jwtRefreshed && attempt > 0,
        client: client,
      );
      final session = await _ensureCryptoSession(
        apiHost,
        forceRefresh: sessionRefreshed && attempt > 0,
        client: client,
      );
      if (session == null) {
        debugPrint('[Kanchipuram] play/v2 aborted: no crypto session');
        return null;
      }

      final uri = Uri.parse('$apiHost/wefeed-h5api-bff/subject/play/v2').replace(
        queryParameters: <String, String>{
          'subjectId': sid,
          'se': '$season',
          'ep': '$episode',
          'detailPath': dp,
          'streamSignType': '1',
        },
      );
      final pathAndQuery = '${uri.path}?${uri.query}';
      final signedHeaders = buildPlayV2Headers(
        session: session,
        method: 'GET',
        pathAndQuery: pathAndQuery,
      );
      final requestId = signedHeaders['X-Play-Request-Id']!;
      final referer = _buildPlayerReferer(
        playerDomain: playerDomain,
        detailPath: dp,
        subjectId: sid,
        isTv: isTv,
      );
      final headers = <String, String>{
        ..._bffHeaders(jwt: jwt, playerOrigin: playerDomain, referer: referer),
        ...signedHeaders,
      };

      final res = await _sendWith429Retry(
        () => client != null
            ? client.get(uri, headers: headers)
            : http.get(uri, headers: headers),
        step: 'play_v2',
      );
      if (res == null) return null;

      if (res.statusCode == 401 && !jwtRefreshed) {
        debugPrint('[Kanchipuram] play/v2 401 — refreshing JWT + session once');
        jwtRefreshed = true;
        sessionRefreshed = true;
        continue;
      }
      if (res.statusCode == 403) {
        if (!domainRediscovered) {
          debugPrint('[Kanchipuram] play/v2 403 — rediscovering player domain once');
          domainRediscovered = true;
          sessionRefreshed = true;
          continue;
        }
        debugPrint('[Kanchipuram] play/v2 403 after rediscovery');
        return null;
      }
      if (res.statusCode != 200) {
        debugPrint('[Kanchipuram] play/v2 failed status=${res.statusCode}');
        return null;
      }

      Map<String, dynamic>? obj;
      try {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is Map<String, dynamic>) obj = decoded;
      } catch (e) {
        debugPrint('[Kanchipuram] play/v2 invalid JSON: $e');
        return null;
      }
      if (obj == null) return null;

      final encryptedPayload = obj['data'] ?? obj['payload'] ?? obj;
      final data = decryptPlayV2Payload(
        session: session,
        requestId: requestId,
        payload: encryptedPayload,
      );
      if (data == null) {
        if (!sessionRefreshed) {
          debugPrint('[Kanchipuram] play/v2 decrypt failed — rotating session once');
          sessionRefreshed = true;
          continue;
        }
        debugPrint('[Kanchipuram] play/v2 decrypt failed after session rotation');
        return null;
      }

      final streams = data['streams'];
      final hls = data['hls'];
      final dash = data['dash'];
      final hasAny = (streams is List && streams.isNotEmpty) ||
          (hls is List && hls.isNotEmpty) ||
          (dash is List && dash.isNotEmpty);
      if (!hasAny) {
        if (!domainRediscovered) {
          debugPrint('[Kanchipuram] play/v2 empty streams — rediscovering domain once');
          domainRediscovered = true;
          continue;
        }
        debugPrint('[Kanchipuram] play/v2 empty streams after rediscovery');
        return null;
      }
      return (playerDomain: playerDomain, data: data);
    }
    return null;
  }

  static Future<List<RegularSubtitleLinks>> _fetchCaptions({
    required String apiHost,
    required String playerDomain,
    required String sid,
    required String dp,
    required String streamId,
    required bool isTv,
    http.Client? client,
  }) async {
    if (streamId.isEmpty) return const <RegularSubtitleLinks>[];
    try {
      final jwt = await _ensureGuestJwt(apiHost, client: client);
      final referer = _buildPlayerReferer(
        playerDomain: playerDomain,
        detailPath: dp,
        subjectId: sid,
        isTv: isTv,
      );
      final uri = Uri.parse('$apiHost/wefeed-h5api-bff/subject/caption').replace(
        queryParameters: <String, String>{
          'format': 'MP4',
          'id': streamId,
          'subjectId': sid,
        },
      );
      final res = await _sendWith429Retry(
        () => client != null
            ? client.get(
                uri,
                headers: _bffHeaders(
                  jwt: jwt,
                  playerOrigin: playerDomain,
                  referer: referer,
                ),
              )
            : http.get(
                uri,
                headers: _bffHeaders(
                  jwt: jwt,
                  playerOrigin: playerDomain,
                  referer: referer,
                ),
              ),
        step: 'caption',
      );
      if (res == null || res.statusCode != 200) return const <RegularSubtitleLinks>[];
      final obj = jsonDecode(utf8.decode(res.bodyBytes));
      final captions = obj is Map<String, dynamic> &&
              obj['data'] is Map<String, dynamic>
          ? (obj['data'] as Map<String, dynamic>)['captions']
          : null;
      if (captions is! List) return const <RegularSubtitleLinks>[];
      final out = <RegularSubtitleLinks>[];
      for (final c in captions.whereType<Map<String, dynamic>>()) {
        final url = c['url']?.toString().trim() ?? '';
        if (url.isEmpty) continue;
        final lanName = c['lanName']?.toString().trim() ?? '';
        final lan = c['lan']?.toString().trim() ?? '';
        out.add(
          RegularSubtitleLinks(
            url: url,
            language: lanName.isNotEmpty
                ? lanName
                : (lan.isNotEmpty ? lan : 'Unknown'),
            headers: <String, String>{
              'Referer': '$playerDomain/',
              'Origin': playerDomain,
              'User-Agent': _userAgent,
            },
          ),
        );
      }
      return out;
    } catch (_) {
      return const <RegularSubtitleLinks>[];
    }
  }

  static void _appendLinks({
    required Map<String, dynamic> data,
    required String playerDomain,
    required String serverLabel,
    required List<RegularVideoLinks> out,
    required Set<String> seen,
  }) {
    final headers = <String, String>{
      'Referer': '$playerDomain/',
      'Origin': playerDomain,
      'User-Agent': _userAgent,
    };
    final streams = data['streams'];
    if (streams is List) {
      final sorted = streams.whereType<Map<String, dynamic>>().toList()
        ..sort((a, b) {
          final ra = int.tryParse(a['resolutions']?.toString() ?? '') ?? 0;
          final rb = int.tryParse(b['resolutions']?.toString() ?? '') ?? 0;
          return rb.compareTo(ra);
        });
      for (final s in sorted) {
        final url = s['url']?.toString().trim() ?? '';
        if (url.isEmpty) continue;
        // Honest quality labelling: use exactly what the API returned.
        final res = s['resolutions']?.toString().trim() ?? '';
        final quality = res.isNotEmpty ? '${res}p' : 'Auto';
        if (!seen.add('$serverLabel|$quality')) continue;
        final host = Uri.tryParse(url)?.host ?? '';
        if (host.isNotEmpty) {
          debugPrint('[Kanchipuram] stream host=$host quality=$quality dub=$serverLabel');
        }
        out.add(
          RegularVideoLinks(
            url: url,
            quality: quality,
            server: serverLabel,
            isM3U8: url.contains('.m3u8'),
            isDash: url.contains('.mpd'),
            headers: headers,
          ),
        );
      }
    }
    for (final (key, isHls, isDash) in const <(String, bool, bool)>[
      ('hls', true, false),
      ('dash', false, true),
    ]) {
      final list = data[key];
      if (list is! List) continue;
      for (final entry in list) {
        final url = entry is Map<String, dynamic>
            ? entry['url']?.toString().trim() ?? ''
            : entry?.toString().trim() ?? '';
        if (url.isEmpty) continue;
        final quality = isHls ? 'HLS' : 'DASH';
        if (!seen.add('$serverLabel|$quality')) continue;
        out.add(
          RegularVideoLinks(
            url: url,
            quality: quality,
            server: serverLabel,
            isM3U8: isHls,
            isDash: isDash,
            headers: headers,
          ),
        );
      }
    }
  }

  /// Shared Play v2 playback entry point for resolved dub targets.
  /// Used by both Kanchipuram and Nalanda (Fix 2b) so the Play v2 protocol
  /// lives in a single place.
  static Future<ProviderLoadResult> playDubs({
    required List<({String label, String lanCode, String sid, String dp, bool isOriginal})> dubs,
    required bool isTv,
    int seasonNumber = 0,
    int episodeNumber = 0,
    List<String>? hostsOverride,
    http.Client? client,
  }) async {
    if (dubs.isEmpty) {
      return const ProviderLoadResult(errorMessage: _genericError);
    }
    final hosts = hostsOverride != null && hostsOverride.isNotEmpty
        ? hostsOverride
        : _apiHosts;
    final apiHost = hosts.first;
    final links = <RegularVideoLinks>[];
    final seen = <String>{};
    String? captionDomain;
    String? captionSid;
    String? captionDp;
    String? captionStreamId;

    final playResults = await Future.wait(
      dubs.take(_maxDubs).map((dub) async {
        final play = await _fetchPlayV2(
          apiHost: apiHost,
          sid: dub.sid,
          dp: dub.dp,
          isTv: isTv,
          season: isTv ? seasonNumber : 0,
          episode: isTv ? episodeNumber : 0,
          client: client,
        );
        return (dub: dub, play: play);
      }),
    );

    for (final entry in playResults) {
      final play = entry.play;
      if (play == null) continue;
      _appendLinks(
        data: play.data,
        playerDomain: play.playerDomain,
        serverLabel: entry.dub.label,
        out: links,
        seen: seen,
      );
      if (captionStreamId == null) {
        final streams = play.data['streams'];
        if (streams is List && streams.isNotEmpty && streams.first is Map) {
          final first = streams.first as Map<String, dynamic>;
          final id = first['id']?.toString().trim() ?? '';
          if (id.isNotEmpty) {
            captionDomain = play.playerDomain;
            captionSid = entry.dub.sid;
            captionDp = entry.dub.dp;
            captionStreamId = id;
          }
        }
      }
    }

    if (links.isEmpty) {
      return const ProviderLoadResult(errorMessage: _genericError);
    }

    final subtitles = (captionDomain != null &&
            captionSid != null &&
            captionDp != null &&
            captionStreamId != null)
        ? await _fetchCaptions(
            apiHost: apiHost,
            playerDomain: captionDomain,
            sid: captionSid,
            dp: captionDp,
            streamId: captionStreamId,
            isTv: isTv,
            client: client,
          )
        : const <RegularSubtitleLinks>[];

    return ProviderLoadResult(
      success: true,
      videoLinks: links,
      subtitleLinks: subtitles,
    );
  }

  static Future<ProviderLoadResult> _load({
    required String? title,
    required bool isTv,
    String? originalTitle,
    List<String> alternativeTitles = const <String>[],
    int seasonNumber = 0,
    int episodeNumber = 0,
    int? releaseYear,
    List<String>? hostsOverride,
    String? resolveHostOverride,
    http.Client? client,
  }) async {
    if (!_enabled) {
      return const ProviderLoadResult(
        errorMessage: 'Kanchipuram is temporarily disabled',
      );
    }
    final cleanTitle = title?.trim() ?? '';
    if (cleanTitle.isEmpty) {
      return const ProviderLoadResult(errorMessage: _genericError);
    }
    final hosts = hostsOverride != null && hostsOverride.isNotEmpty
        ? hostsOverride
        : _apiHosts;
    final variants = buildTitleVariants(
      title: cleanTitle,
      originalTitle: originalTitle,
      alternativeTitles: alternativeTitles,
    );

    // 1. Primary search (body keyword-only) across title variants.
    ({String host, List<Map<String, dynamic>> items})? searchHit;
    List<Map<String, dynamic>> matchedSubjects = const [];
    for (final variant in variants) {
      final res = await _search(
        keyword: variant,
        hosts: hosts,
        client: client,
      );
      if (res == null) continue;
      final matches = pickMatchingSubjects(
        res.items,
        title: variant,
        isTv: isTv,
        releaseYear: releaseYear,
      );
      if (matches.isNotEmpty) {
        searchHit = res;
        matchedSubjects = matches;
        break;
      }
    }

    if (matchedSubjects.isNotEmpty && searchHit != null) {
      final primary = matchedSubjects.first;
      final matchSid = primary['subjectId']?.toString().trim() ?? '';
      final matchDp = primary['detailPath']?.toString().trim() ?? '';
      if (matchSid.isNotEmpty && matchDp.isNotEmpty) {
        // Detail enriches dubs but never gates play (Premalu detail 404s).
        final detail = await _fetchDetail(
          detailPath: matchDp,
          apiHost: searchHit.host,
          client: client,
        );
        final subject = detail?['subject'];
        final detailDubs = subject is Map<String, dynamic>
            ? parseDubs(subject['dubs'])
            : const <({String label, String lanCode, String sid, String dp, bool isOriginal})>[];

        // Combine separate per-language subjects from search + detail dubs.
        final targets = <({
          String label,
          String lanCode,
          String sid,
          String dp,
          bool isOriginal,
        })>[];
        final seenTargets = <String>{};
        for (final d in detailDubs) {
          if (seenTargets.add('${d.sid}|${d.dp}')) targets.add(d);
        }
        for (final s in matchedSubjects) {
          final sid = s['subjectId']?.toString().trim() ?? '';
          final dp = s['detailPath']?.toString().trim() ?? '';
          if (sid.isEmpty || dp.isEmpty || !seenTargets.add('$sid|$dp')) continue;
          final stripped = stripSuffixTags(s['title']?.toString() ?? '');
          final isOriginal = stripped.dubLanguage == null;
          final code = _lanNames.entries
                  .where((e) => e.value == stripped.dubLanguage)
                  .map((e) => e.key)
                  .firstOrNull ??
              '';
          targets.add((
            label: isOriginal ? 'Original' : stripped.dubLanguage!,
            lanCode: code,
            sid: sid,
            dp: dp,
            isOriginal: isOriginal,
          ));
        }
        if (targets.isEmpty) {
          targets.add((
            label: 'Original',
            lanCode: '',
            sid: matchSid,
            dp: matchDp,
            isOriginal: true,
          ));
        }
        final played = await playDubs(
          dubs: targets,
          isTv: isTv,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          hostsOverride: <String>[searchHit.host],
          client: client,
        );
        if (played.success) return played;
      }
    } else {
      debugPrint('[Kanchipuram] search empty for "$cleanTitle" — trying resolve');
    }

    // 2. Search-miss fallback: NetMirror /api/aoneroom/resolve → play directly.
    for (final variant in variants) {
      final resolvedDubs = await resolveAoneroomDubs(
        title: variant,
        isTv: isTv,
        releaseYear: releaseYear,
        resolveHostOverride: resolveHostOverride,
        client: client,
      );
      if (resolvedDubs.isEmpty) continue;
      final played = await playDubs(
        dubs: resolvedDubs,
        isTv: isTv,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        hostsOverride: hosts,
        client: client,
      );
      if (played.success) return played;
    }

    debugPrint('[Kanchipuram] resolve miss for "$cleanTitle"');
    return const ProviderLoadResult(errorMessage: _genericError);
  }

  static Future<ProviderLoadResult> loadMovie({
    required int tmdbId,
    String? title,
    String? originalTitle,
    List<String> alternativeTitles = const <String>[],
    int? releaseYear,
    List<String>? hostsOverride,
    String? resolveHostOverride,
    http.Client? client,
  }) =>
      _load(
        title: title,
        isTv: false,
        originalTitle: originalTitle,
        alternativeTitles: alternativeTitles,
        releaseYear: releaseYear,
        hostsOverride: hostsOverride,
        resolveHostOverride: resolveHostOverride,
        client: client,
      );

  static Future<ProviderLoadResult> loadEpisode({
    required int tmdbId,
    required int seasonNumber,
    required int episodeNumber,
    String? title,
    String? originalTitle,
    List<String> alternativeTitles = const <String>[],
    int? releaseYear,
    List<String>? hostsOverride,
    String? resolveHostOverride,
    http.Client? client,
  }) =>
      _load(
        title: title,
        isTv: true,
        originalTitle: originalTitle,
        alternativeTitles: alternativeTitles,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        releaseYear: releaseYear,
        hostsOverride: hostsOverride,
        resolveHostOverride: resolveHostOverride,
        client: client,
      );
}
