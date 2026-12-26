import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'common.dart';

/// Holds an ephemeral Play v2 ECDH P-256 + HKDF-SHA256 crypto session.
class PlayV2CryptoSession {
  const PlayV2CryptoSession({
    required this.kid,
    required this.site,
    required this.aesKey,
    required this.signKey,
    required this.expiresAt,
    this.serverTimeSeconds,
    this.createdAt,
  });

  final String kid;
  final String site;
  final Uint8List aesKey;
  final Uint8List signKey;
  final DateTime expiresAt;
  final int? serverTimeSeconds;
  final DateTime? createdAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);

  /// Returns server-time-anchored Unix seconds when session provided `server_time`.
  String timestampSeconds(DateTime now) {
    final base = serverTimeSeconds;
    final start = createdAt;
    if (base != null && start != null) {
      final elapsed = now.difference(start).inSeconds;
      return (base + (elapsed < 0 ? 0 : elapsed)).toString();
    }
    return (now.millisecondsSinceEpoch ~/ 1000).toString();
  }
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
  static const defaultResolveHost = 'https://netmirror.film';
  static const defaultH5WebHost = 'https://h5.aoneroom.com';
  static const defaultTimezone = 'Asia/Kolkata';
  static const defaultRequestLang = 'en';

  static const _maxDubs = 6;
  static const _maxConcurrentAoneroom = 3;
  static const _timeout = Duration(seconds: 8);
  static const _providerBudget = Duration(seconds: 25);
  static const _playerDomainTtl = Duration(seconds: 300);
  static const _cryptoSessionTtl = Duration(seconds: 1800);
  static const _tokenTtl = Duration(hours: 6);
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36';
  static const _mikuChromeUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';
  static const _h5Headers = <String, String>{
    'User-Agent': _mikuChromeUa,
    'Referer': '$defaultH5WebHost/',
    'Accept': 'application/json',
    'X-No-High-Risk-Restrict': '1',
  };
  static Map<String, String> _h5PlayHeaders({
    required String sid,
    required String dp,
  }) =>
      <String, String>{
        'User-Agent': _mikuChromeUa,
        'Referer':
            '$defaultH5WebHost/spa/videoPlayPage/movies/$dp?id=$sid&type=/movie/detail',
        'Accept': 'application/json',
        'X-No-High-Risk-Restrict': '1',
      };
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
  static final Map<String, ({String token, DateTime fetchedAt})> _cachedJwts =
      <String, ({String token, DateTime fetchedAt})>{};
  static PlayV2CryptoSession? _cachedCryptoSession;
  static Future<PlayV2CryptoSession?>? _cryptoSessionInFlight;
  static String? _lastDiag;
  static final Map<String, String> _detailPathCache = <String, String>{};
  static final Map<String,
      List<({String label, String lanCode, String sid, String dp, bool isOriginal})>>
      _standaloneLangSearchCache = <String,
          List<({String label, String lanCode, String sid, String dp, bool isOriginal})>>{};
  static int _inFlightAoneroom = 0;
  static final List<Completer<void>> _aoneroomWaiters = <Completer<void>>[];

  @visibleForTesting
  static Duration? dubGraceTimeoutOverride;

  @visibleForTesting
  static String? get lastDiagForTesting => _lastDiag;

  @visibleForTesting
  static void resetWebCachesForTesting() {
    _detailPathCache.clear();
    _standaloneLangSearchCache.clear();
    dubGraceTimeoutOverride = null;
  }

  static Future<T> _withAoneroomSlot<T>(Future<T> Function() fn) async {
    while (_inFlightAoneroom >= _maxConcurrentAoneroom) {
      final waiter = Completer<void>();
      _aoneroomWaiters.add(waiter);
      await waiter.future;
    }
    _inFlightAoneroom++;
    try {
      return await fn();
    } finally {
      _inFlightAoneroom--;
      if (_aoneroomWaiters.isNotEmpty) {
        final next = _aoneroomWaiters.removeAt(0);
        if (!next.isCompleted) next.complete();
      }
    }
  }

  // Beta 165 Fix 2: MovieBox sign-in removed completely (free account == guest 480p).
  // Legacy sign-in preference keys wiped once per launch so no orphaned token or
  // cookie survives upgrade from Betas 162–164. Unrelated prefs are untouched.
  static const legacySignInPrefKeys = <String>[
    'kanchipuram_user_cookie',
    'kanchipuram_user_token',
    'kanchipuram_verified_auth_token',
    'kanchipuram_user_max_resolution',
    'kanchipuram_user_is_vip',
  ];
  static bool _legacySignInPrefsWiped = false;

  /// Idempotently removes all legacy MovieBox sign-in prefs without touching
  /// unrelated prefs (downloads, watchlist, settings).
  static Future<void> wipeLegacySignInPrefs() async {
    if (_legacySignInPrefsWiped) return;
    _legacySignInPrefsWiped = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in legacySignInPrefKeys) {
        if (prefs.containsKey(key)) {
          await prefs.remove(key);
        }
      }
    } catch (_) {}
  }

  @visibleForTesting
  static void resetLegacyPrefsWipeForTesting() {
    _legacySignInPrefsWiped = false;
  }

  static void _setDiag(String value) {
    _lastDiag = value;
  }

  /// Optional test hook overriding the jittered backoff delay on HTTP 429/reset.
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

  /// Builds the deduplicated identity fallback order:
  /// 1. Discovered player host (e.g. `mzfi.me`)
  /// 2. `movieboxonline.net`
  /// 3. Configured [_identities] (`h5.aoneroom.com`, `movieboxapp.in`, `h5.inmoviebox.com`)
  static List<String> buildIdentityOrder(String playerDomain) {
    final playerHost = _normalizeIdentity(playerDomain);
    final ordered = <String>[];
    void add(String h) {
      final norm = _normalizeIdentity(h);
      if (norm.isNotEmpty &&
          !norm.contains('moviebox.ph') &&
          !ordered.contains(norm)) {
        ordered.add(norm);
      }
    }

    add(playerHost);
    add('movieboxonline.net');
    for (final id in _identities) {
      add(id);
    }
    return ordered;
  }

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
    _cachedJwts.clear();
    _cachedCryptoSession = null;
    _cryptoSessionInFlight = null;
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

  static Uint8List _u32be(int value) {
    final data = ByteData(4)..setUint32(0, value, Endian.big);
    return data.buffer.asUint8List();
  }

  static void _writeLp(BytesBuilder builder, String value) {
    final bytes = utf8.encode(value);
    builder.add(_u32be(bytes.length));
    builder.add(bytes);
  }

  /// Exact binary canonical bytes for Play v2 HMAC-SHA256 signing (Beta 160 Fix 2):
  /// `utf8("wefeed-play-sign-v1") || u32BE(queryCount) ||`
  /// `for each (key, value) sorted by key: lp(key) || lp(value) ||`
  /// `lp(kid) || lp(requestId) || lp("1") || lp(timestampSeconds)`
  /// where `lp(s) = u32BE(utf8len) || utf8(s)`.
  static Uint8List buildPlayV2CanonicalBytes({
    required Map<String, String> queryParams,
    required String kid,
    required String requestId,
    required String timestamp,
  }) {
    final out = BytesBuilder(copy: false);
    out.add(utf8.encode('wefeed-play-sign-v1'));
    final keys = queryParams.keys.toList()..sort();
    out.add(_u32be(keys.length));
    for (final key in keys) {
      _writeLp(out, key);
      _writeLp(out, queryParams[key] ?? '');
    }
    _writeLp(out, kid);
    _writeLp(out, requestId);
    _writeLp(out, _playSignVersion);
    _writeLp(out, timestamp);
    return out.takeBytes();
  }

  /// Computes base64url HMAC-SHA256 signature over binary [canonicalBytes].
  static String signPlayV2Request({
    required Uint8List signKey,
    required Uint8List canonicalBytes,
  }) {
    final mac = crypto.Hmac(crypto.sha256, signKey)
        .convert(canonicalBytes)
        .bytes;
    return _b64UrlEncode(Uint8List.fromList(mac));
  }

  /// Generates `X-Play-Request-Id`: base64url(16 random bytes) → 22 chars.
  static String generatePlayV2RequestId() {
    final bytes = Uint8List.fromList(
      List<int>.generate(16, (_) => _rng.nextInt(256)),
    );
    return _b64UrlEncode(bytes);
  }

  /// Builds the web client's structured `X-Play-Fingerprint`:
  /// `base64url(utf8(jsonEncode({v:1, d:{}, url:<playerDomain>, pId:"spa-mb-videoplay"})))`.
  static String buildPlayV2Fingerprint(String playerDomain) {
    final json = jsonEncode(<String, Object>{
      'v': 1,
      'd': <String, Object>{},
      'url': playerDomain,
      'pId': 'spa-mb-videoplay',
    });
    return _b64UrlEncode(Uint8List.fromList(utf8.encode(json)));
  }

  /// Builds signed Play v2 request headers for a single request.
  static Map<String, String> buildPlayV2Headers({
    required PlayV2CryptoSession session,
    required Map<String, String> queryParams,
    required String playerDomain,
    String? requestId,
    String? timestamp,
    String? fingerprint,
  }) {
    final reqId = requestId ?? generatePlayV2RequestId();
    final ts = timestamp ?? session.timestampSeconds(_now());
    final fp = fingerprint ?? buildPlayV2Fingerprint(playerDomain);
    final canonical = buildPlayV2CanonicalBytes(
      queryParams: queryParams,
      kid: session.kid,
      requestId: reqId,
      timestamp: ts,
    );
    final signature = signPlayV2Request(
      signKey: session.signKey,
      canonicalBytes: canonical,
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
  /// `[1,kid,site,request_id]`. Validates `v == 1`, `kid == session.kid`, and
  /// `request_id == requestId` when present in the envelope.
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

    if (envelope.containsKey('v') && envelope['v'] != 1) {
      ProviderDiag.log(
        provider: 'Kanchipuram',
        step: 'decrypt',
        errorClass: 'parse-reject',
        detail: 'reason=envelope-v-mismatch',
      );
      _setDiag('play-v2 envelope v mismatch');
      return null;
    }
    final envKid = envelope['kid']?.toString().trim();
    if (envKid != null && envKid.isNotEmpty && envKid != session.kid) {
      ProviderDiag.log(
        provider: 'Kanchipuram',
        step: 'decrypt',
        errorClass: 'parse-reject',
        detail: 'reason=envelope-kid-mismatch',
      );
      _setDiag('play-v2 envelope kid mismatch');
      return null;
    }
    final envReqId = envelope['request_id']?.toString().trim();
    if (envReqId != null && envReqId.isNotEmpty && envReqId != requestId) {
      ProviderDiag.log(
        provider: 'Kanchipuram',
        step: 'decrypt',
        errorClass: 'parse-reject',
        detail: 'reason=envelope-reqid-mismatch',
      );
      _setDiag('play-v2 envelope reqId mismatch');
      return null;
    }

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
      ProviderDiag.log(
        provider: 'Kanchipuram',
        step: 'decrypt',
        errorClass: 'parse-reject',
        detail: 'errType=${e.runtimeType}',
      );
      _setDiag('play-v2 decrypt fail');
    }
    return null;
  }

  /// Extracts a short safe reason label (e.g. `SIGNATURE_INVALID`) from an
  /// error JSON response body without ever leaking URLs or tokens.
  static String? _extractErrorReason(http.Response res) {
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        for (final key in ['reason', 'error', 'errorCode', 'message', 'msg']) {
          final raw = decoded[key]?.toString().trim() ?? '';
          if (raw.isEmpty) continue;
          if (raw.toLowerCase().contains('http://') ||
              raw.toLowerCase().contains('https://')) {
            continue;
          }
          final clean = raw.replaceAll(RegExp(r'\s+'), ' ');
          if (clean.toLowerCase() == 'ok') continue;
          return clean.length > 48 ? clean.substring(0, 48) : clean;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Parses the live `POST /wefeed-h5api-bff/play/crypto/session` response:
  /// ```json
  /// {"code":0,"message":"ok","mode":"encrypted","crypto":{
  ///   "status":"ok","v":1,"kid":"<b64url 16 bytes>","site":"mzfi.me",
  ///   "server_public_key":"<b64url>","salt":"<b64url 32 bytes>",
  ///   "expires_at":"1797993533","server_time":"1797991733"}}
  /// ```
  /// Validates `mode == 'encrypted'`, `crypto.status == 'ok'`, `crypto.v == 1`,
  /// 16-byte `kid`, and 32-byte `salt`. Computes TTL from `expires_at - server_time`
  /// clamped to `60..1800` seconds.
  static PlayV2CryptoSession? parseCryptoSessionResponse(
    Object? obj, {
    required ECPrivateKey privateKey,
    DateTime? now,
  }) {
    if (obj is! Map<String, dynamic>) return null;
    final hasCryptoObj = obj['crypto'] is Map<String, dynamic>;
    final cryptoMap = hasCryptoObj
        ? obj['crypto'] as Map<String, dynamic>
        : (obj['data'] is Map<String, dynamic>
            ? obj['data'] as Map<String, dynamic>
            : obj);

    if (hasCryptoObj || obj.containsKey('mode')) {
      final mode = obj['mode']?.toString().trim().toLowerCase() ?? '';
      if (mode != 'encrypted') {
        _setDiag('play-v2 session mode=${mode.isEmpty ? 'missing' : mode}');
        return null;
      }
    }
    if (hasCryptoObj || cryptoMap.containsKey('status')) {
      final status = cryptoMap['status']?.toString().trim().toLowerCase() ?? '';
      if (status != 'ok') {
        _setDiag('play-v2 session status=${status.isEmpty ? 'missing' : status}');
        return null;
      }
    }
    if (hasCryptoObj || cryptoMap.containsKey('v')) {
      final v = (cryptoMap['v'] as num?)?.toInt() ??
          int.tryParse(cryptoMap['v']?.toString() ?? '');
      if (v != 1) {
        _setDiag('play-v2 session v=${v ?? 'missing'}');
        return null;
      }
    }

    final kid = cryptoMap['kid']?.toString().trim() ?? '';
    final saltRaw = cryptoMap['salt']?.toString().trim() ?? '';
    final serverPub = cryptoMap['server_public_key']?.toString().trim() ?? '';
    final site = cryptoMap['site']?.toString().trim() ?? '';
    if (kid.isEmpty || saltRaw.isEmpty || serverPub.isEmpty) {
      _setDiag('play-v2 session missing-fields');
      return null;
    }

    Uint8List kidBytes;
    Uint8List salt;
    try {
      kidBytes = _b64UrlDecode(kid);
      salt = _b64UrlDecode(saltRaw);
    } catch (_) {
      _setDiag('play-v2 session bad-encoding');
      return null;
    }
    if (kidBytes.length != 16) {
      _setDiag('play-v2 session kid-len=${kidBytes.length}');
      return null;
    }
    if (salt.length != 32) {
      _setDiag('play-v2 session salt-len=${salt.length}');
      return null;
    }

    final expiresEpoch = int.tryParse(cryptoMap['expires_at']?.toString() ?? '');
    final serverTimeEpoch =
        int.tryParse(cryptoMap['server_time']?.toString() ?? '');
    final int rawTtlSec;
    if (expiresEpoch != null && serverTimeEpoch != null) {
      rawTtlSec = expiresEpoch - serverTimeEpoch;
    } else {
      rawTtlSec = (cryptoMap['ttl'] as num?)?.toInt() ??
          _cryptoSessionTtl.inSeconds;
    }
    final ttlSec = rawTtlSec.clamp(60, 1800);

    final secret = computeEcdhSharedSecret(
      privateKey: privateKey,
      serverPublicKeyB64Url: serverPub,
    );
    final keys = derivePlayV2Keys(
      sharedSecret: secret,
      salt: salt,
      kid: kid,
      site: site,
    );
    final created = now ?? _now();
    return PlayV2CryptoSession(
      kid: kid,
      site: site,
      aesKey: keys.aesKey,
      signKey: keys.signKey,
      expiresAt: created.add(Duration(seconds: ttlSec)),
      serverTimeSeconds: serverTimeEpoch,
      createdAt: created,
    );
  }

  /// Creates (or returns cached) Play v2 ECDH session.
  /// Sends `Origin: {playerDomain}` + `Referer: {playerDomain}/` so returned
  /// `site` matches the player host.
  static Future<PlayV2CryptoSession?> _ensureCryptoSession(
    String apiHost, {
    required String playerDomain,
    String? jwt,
    bool forceRefresh = false,
    http.Client? client,
  }) async {
    if (!forceRefresh &&
        _cachedCryptoSession != null &&
        !_cachedCryptoSession!.isExpired) {
      return _cachedCryptoSession;
    }
    if (!forceRefresh && _cryptoSessionInFlight != null) {
      return _cryptoSessionInFlight!;
    }
    final future = _fetchCryptoSession(
      apiHost,
      playerDomain: playerDomain,
      jwt: jwt,
      client: client,
    );
    _cryptoSessionInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_cryptoSessionInFlight, future)) {
        _cryptoSessionInFlight = null;
      }
    }
  }

  static Future<PlayV2CryptoSession?> _fetchCryptoSession(
    String apiHost, {
    required String playerDomain,
    String? jwt,
    http.Client? client,
  }) async {
    final pair = generateEcdhP256KeyPair();
    final uri = Uri.parse('$apiHost/wefeed-h5api-bff/play/crypto/session');
    final activeJwt = jwt ??
        await _ensureGuestJwt(
          apiHost,
          identity: _normalizeIdentity(playerDomain),
          client: client,
        );
    final headers = _bffHeaders(
      jwt: activeJwt,
      playerOrigin: playerDomain,
      referer: '$playerDomain/',
      jsonBody: true,
    );
    final body = jsonEncode(<String, Object>{
      'v': 1,
      'client_public_key': pair.publicKeyB64Url,
    });
    final res = await _sendWith429Retry(
      () => client != null
          ? client.post(uri, headers: headers, body: body)
          : http.post(uri, headers: headers, body: body),
      step: 'crypto_session',
      host: apiHost,
    );
    if (res == null || res.statusCode != 200) {
      final reason = res != null ? _extractErrorReason(res) : null;
      final detail = res == null
          ? 'play-v2 session network-error'
          : 'play-v2 session ${res.statusCode}${reason != null ? ' $reason' : ''}';
      _setDiag(detail);
      return null;
    }
    try {
      final obj = jsonDecode(utf8.decode(res.bodyBytes));
      final session = parseCryptoSessionResponse(
        obj,
        privateKey: pair.privateKey,
        now: _now(),
      );
      if (session == null) {
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: 'crypto_session',
          host: apiHost,
          status: 200,
          errorClass: 'parse-reject',
          detail: 'diag=${_lastDiag ?? 'invalid'}',
        );
        _lastDiag ??= 'play-v2 session parse-reject';
        return null;
      }
      _cachedCryptoSession = session;
      return session;
    } catch (e) {
      ProviderDiag.log(
        provider: 'Kanchipuram',
        step: 'crypto_session',
        host: apiHost,
        status: 200,
        errorClass: 'parse-reject',
        detail: 'errType=${e.runtimeType}',
      );
      _setDiag('play-v2 session parse-reject');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // HTTP helper (429 / connection reset single jittered retry)
  // ---------------------------------------------------------------------------

  static Future<http.Response?> _sendWith429Retry(
    Future<http.Response> Function() send, {
    required String step,
    String? host,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final sw = Stopwatch()..start();
      try {
        final res = await _withAoneroomSlot(() => send().timeout(_timeout));
        sw.stop();
        if (ProviderDiag.isRetryableStatus(res.statusCode) && attempt == 0) {
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: step,
            host: host,
            status: res.statusCode,
            errorClass: '429',
            elapsedMs: sw.elapsedMilliseconds,
            detail: 'retry=1',
          );
          final delay = retryDelayOverride != null
              ? retryDelayOverride!(0)
              : Duration(milliseconds: 350 + _rng.nextInt(450));
          if (delay > Duration.zero) await Future<void>.delayed(delay);
          continue;
        }
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: step,
          host: host,
          status: res.statusCode,
          elapsedMs: sw.elapsedMilliseconds,
        );
        return res;
      } catch (e) {
        sw.stop();
        final errClass = ProviderDiag.classifyError(e);
        if (ProviderDiag.isRetryableError(e) && attempt == 0) {
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: step,
            host: host,
            errorClass: errClass,
            elapsedMs: sw.elapsedMilliseconds,
            detail: 'retry=1',
          );
          final delay = retryDelayOverride != null
              ? retryDelayOverride!(1)
              : Duration(milliseconds: 300 + _rng.nextInt(400));
          if (delay > Duration.zero) await Future<void>.delayed(delay);
          continue;
        }
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: step,
          host: host,
          errorClass: errClass,
          elapsedMs: sw.elapsedMilliseconds,
        );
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
    // Do NOT bootstrap a guest JWT before discovering the player domain:
    // the discovered host sets the primary identity order (Beta 160 Fix 3).
    String? existingJwt;
    for (final entry in _cachedJwts.values) {
      if (_now().difference(entry.fetchedAt) < _tokenTtl) {
        existingJwt = entry.token;
        break;
      }
    }
    final res = await _sendWith429Retry(
      () => client != null
          ? client.get(uri, headers: _bffHeaders(jwt: existingJwt))
          : http.get(uri, headers: _bffHeaders(jwt: existingJwt)),
      step: 'player_domain',
      host: apiHost,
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
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: 'player_domain',
            host: normalized,
            status: 200,
            detail: 'cached=300s',
          );
          return normalized;
        }
      } catch (_) {}
    }
    ProviderDiag.log(
      provider: 'Kanchipuram',
      step: 'player_domain',
      host: _playerDomainFallback,
      status: res?.statusCode,
      errorClass: 'fallback',
    );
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
  // Identity / JWT bootstrap per identity via /home?host={identity}
  // (ranking-list now 404s and is dropped; Origin/Referer sent per identity)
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
    String? identity,
    bool forceRefresh = false,
    http.Client? client,
  }) async {
    final candidates = (identity != null && identity.trim().isNotEmpty)
        ? <String>[_normalizeIdentity(identity)]
        : buildIdentityOrder(_cachedPlayerDomain?.domain ?? _playerDomainFallback);

    for (final id in candidates) {
      if (id.isEmpty || id.contains('moviebox.ph')) continue;
      final cached = _cachedJwts[id];
      if (!forceRefresh &&
          cached != null &&
          _now().difference(cached.fetchedAt) < _tokenTtl) {
        return cached.token;
      }
      try {
        final origin = 'https://$id';
        final homeUri = Uri.parse('$apiHost/wefeed-h5api-bff/home')
            .replace(queryParameters: <String, String>{'host': id});
        final homeHeaders = _bffHeaders(
          playerOrigin: origin,
          referer: '$origin/',
        );
        final homeRes = await _sendWith429Retry(
          () => client != null
              ? client.get(homeUri, headers: homeHeaders)
              : http.get(homeUri, headers: homeHeaders),
          step: 'jwt_bootstrap',
          host: id,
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
        if (token == null) {
          final clientToken = homeRes.headers['x-client-token']?.trim();
          if (clientToken != null && clientToken.isNotEmpty) {
            token = clientToken;
          }
        }
        if (token != null && token.isNotEmpty) {
          _cachedJwts[id] = (
            token: token,
            fetchedAt: _now(),
          );
          return token;
        }
      } catch (e) {
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: 'jwt_bootstrap',
          host: id,
          errorClass: ProviderDiag.classifyError(e),
        );
      }
    }
    ProviderDiag.log(
      provider: 'Kanchipuram',
      step: 'jwt_bootstrap',
      host: apiHost,
      errorClass: 'noSource',
      detail: 'identities=${candidates.join(',')}',
    );
    _setDiag('jwt bootstrap fail');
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

  /// Extracts the pre-colon / pre-dash head of a subtitle-bearing title
  /// (e.g. `"Ramayana: Rise of a Legend"` → `"Ramayana"`), or `null` when
  /// the title has no separator or the head is empty/too short.
  static String? extractTitleHead(String title) {
    final trimmed = title.trim();
    final match = RegExp(r'\s*[:\-\u2013\u2014]\s*').firstMatch(trimmed);
    if (match == null) return null;
    final head = trimmed.substring(0, match.start).trim();
    if (head.length < 2 || head.toLowerCase() == trimmed.toLowerCase()) {
      return null;
    }
    return head;
  }

  /// Generates de-duplicated title variants for search/resolve fallback.
  /// Any pre-colon/pre-dash head variant (`Ramayana`) is appended LAST so
  /// full titles always run first (Beta 162 Fix 2).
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
    // Head variant MUST be last (requires detail verification before playing).
    add(extractTitleHead(title));
    if (originalTitle != null) {
      add(extractTitleHead(originalTitle));
    }
    return variants;
  }

  /// Searches using `POST /subject/search` with body `{"keyword":"..."}` ONLY
  /// (never sends `page`/`perPage`/`subjectType`). Sends `Origin` and `Referer`
  /// matching [playerDomain] and uses the guest JWT cached for [identity].
  static Future<({String host, List<Map<String, dynamic>> items})?> _search({
    required String keyword,
    required List<String> hosts,
    required String playerDomain,
    required String identity,
    http.Client? client,
  }) async {
    final body = jsonEncode(<String, Object>{'keyword': keyword});
    final origin = playerDomain;
    final referer = '$playerDomain/';
    for (final host in hosts) {
      var jwt = await _ensureGuestJwt(
        host,
        identity: identity,
        client: client,
      );
      for (var authAttempt = 0; authAttempt < 2; authAttempt++) {
        final uri = Uri.parse('$host/wefeed-h5api-bff/subject/search');
        final res = await _sendWith429Retry(
          () => client != null
              ? client.post(
                  uri,
                  headers: _bffHeaders(
                    jwt: jwt,
                    playerOrigin: origin,
                    referer: referer,
                    jsonBody: true,
                  ),
                  body: body,
                )
              : http.post(
                  uri,
                  headers: _bffHeaders(
                    jwt: jwt,
                    playerOrigin: origin,
                    referer: referer,
                    jsonBody: true,
                  ),
                  body: body,
                ),
          step: 'search',
          host: host,
        );
        if (res == null) {
          _setDiag('search network-error');
          break;
        }
        if ((res.statusCode == 401 || res.statusCode == 403) && authAttempt == 0) {
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: 'search',
            host: host,
            status: res.statusCode,
            detail: 'jwt=refresh id=$identity',
          );
          jwt = await _ensureGuestJwt(
            host,
            identity: identity,
            forceRefresh: true,
            client: client,
          );
          continue;
        }
        if (res.statusCode != 200) {
          final reason = _extractErrorReason(res);
          _setDiag('search ${res.statusCode}${reason != null ? ' $reason' : ''}');
          break;
        }
        try {
          final obj = jsonDecode(utf8.decode(res.bodyBytes));
          if (obj is! Map<String, dynamic> || obj['code'] != 0) {
            ProviderDiag.log(
              provider: 'Kanchipuram',
              step: 'search',
              host: host,
              status: 200,
              errorClass: 'parse-reject',
              detail: 'id=$identity',
            );
            _setDiag('search parse-reject');
            break;
          }
          final data = obj['data'];
          final rawItems = data is Map<String, dynamic> ? data['items'] : null;
          if (rawItems is! List) {
            ProviderDiag.log(
              provider: 'Kanchipuram',
              step: 'search',
              host: host,
              status: 200,
              errorClass: 'empty-streams',
              detail: 'id=$identity',
            );
            _setDiag('search empty');
            break;
          }
          return (
            host: host,
            items: rawItems.whereType<Map<String, dynamic>>().toList(growable: false),
          );
        } catch (e) {
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: 'search',
            host: host,
            status: 200,
            errorClass: 'parse-reject',
            detail: 'errType=${e.runtimeType} id=$identity',
          );
          _setDiag('search parse-reject');
          break;
        }
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>?> _fetchDetail({
    required String detailPath,
    required String apiHost,
    required String playerDomain,
    String? identity,
    http.Client? client,
  }) async {
    final jwt = await _ensureGuestJwt(
      apiHost,
      identity: identity ?? _normalizeIdentity(playerDomain),
      forceRefresh: false,
      client: client,
    );
    final uri = Uri.parse('$apiHost/wefeed-h5api-bff/detail')
        .replace(queryParameters: <String, String>{'detailPath': detailPath});
    final headers = _bffHeaders(
      jwt: jwt,
      playerOrigin: playerDomain,
      referer: '$playerDomain/',
    );
    final res = await _sendWith429Retry(
      () => client != null
          ? client.get(uri, headers: headers)
          : http.get(uri, headers: headers),
      step: 'detail',
      host: apiHost,
    );
    if (res == null) return null;
    if (res.statusCode != 200) return null;
    try {
      final obj = jsonDecode(utf8.decode(res.bodyBytes));
      if (obj is Map<String, dynamic> && obj['code'] == 0) {
        final data = obj['data'];
        if (data is Map<String, dynamic>) return data;
      }
    } catch (_) {}
    return null;
  }

  /// Public authenticated BFF `/detail` fetch used by Nalanda for Fix 2
  /// head-variant verification and resolve dub enrichment.
  static Future<Map<String, dynamic>?> fetchDetailPublic({
    required String detailPath,
    List<String>? hostsOverride,
    http.Client? client,
  }) async {
    final hosts = hostsOverride != null && hostsOverride.isNotEmpty
        ? hostsOverride
        : _apiHosts;
    final apiHost = hosts.first;
    final playerDomain = await discoverPlayerDomain(apiHost, client: client);
    return _fetchDetail(
      detailPath: detailPath,
      apiHost: apiHost,
      playerDomain: playerDomain,
      client: client,
    );
  }

  /// Verifies a pre-colon/pre-dash head-variant hit against its BFF detail
  /// record (Beta 162 Fix 2). Accepts iff:
  /// - normalized detail title == normalized [fullTitle], OR
  /// - normalized detail title starts with normalized [head] AND
  ///   release year within ±1 (when both present) AND
  ///   duration within ±15% of [runtimeMinutes] (when both present).
  static bool verifyHeadMatch({
    required Map<String, dynamic> detail,
    required String fullTitle,
    required String head,
    int? releaseYear,
    int? runtimeMinutes,
  }) {
    final subject = detail['subject'] is Map<String, dynamic>
        ? detail['subject'] as Map<String, dynamic>
        : detail;
    final detailTitle = subject['title']?.toString() ?? '';
    final normDetail = _normalizeTitle(detailTitle);
    final normFull = _normalizeTitle(fullTitle);
    final normHead = _normalizeTitle(head);
    if (normDetail.isEmpty) return false;
    if (normFull.isNotEmpty && normDetail == normFull) return true;
    if (normHead.isEmpty || !normDetail.startsWith(normHead)) return false;

    final relDate = subject['releaseDate']?.toString() ?? '';
    final detailYear =
        relDate.length >= 4 ? int.tryParse(relDate.substring(0, 4)) : null;
    if (releaseYear != null &&
        releaseYear > 0 &&
        detailYear != null &&
        (detailYear - releaseYear).abs() > 1) {
      return false;
    }

    final rawDur = subject['duration'];
    final durNum = rawDur is num
        ? rawDur.toDouble()
        : double.tryParse(rawDur?.toString() ?? '');
    if (runtimeMinutes != null &&
        runtimeMinutes > 0 &&
        durNum != null &&
        durNum > 0) {
      final detailMinutes = durNum > 600 ? durNum / 60.0 : durNum;
      final diffRatio = (detailMinutes - runtimeMinutes).abs() / runtimeMinutes;
      if (diffRatio > 0.15) return false;
    }
    return true;
  }

  /// Shared dub cleaner/deduper/sorter used by Kanchipuram + Nalanda
  /// (Beta 162 Fixes 1 & 2):
  /// - drops subtitle-only entries (`type == 1` or `sub`/`subtitle`/`caption`)
  /// - maps `lanCode` → clean language name
  /// - normalizes `Original Audio` / `isOriginal` → `Original`
  /// - strips ` dub` / ` audio` / ` sub` suffixes
  /// - dedupes same language keeping `Original` first
  /// - orders `Original` first, then `hi/ta/te/ml/kn/en`, caps at 6.
  static List<
      ({
        String label,
        String lanCode,
        String sid,
        String dp,
        bool isOriginal,
      })> cleanAndDedupeDubs(List<Map<String, dynamic>> rawList) {
    final items = <({
      String label,
      String lanCode,
      String sid,
      String dp,
      bool isOriginal,
      int priority,
    })>[];
    final seenTargets = <String>{};
    final langIndex = <String, int>{};

    for (final item in rawList) {
      final type = (item['type'] as num?)?.toInt();
      if (type != null && type != 0) continue;
      final sid =
          (item['sid'] ?? item['subjectId'] ?? item['id'])?.toString().trim() ??
              '';
      final dp = (item['dp'] ?? item['detailPath'] ?? item['path'])
              ?.toString()
              .trim() ??
          '';
      if (sid.isEmpty || dp.isEmpty) continue;
      if (!seenTargets.add('$sid|$dp')) continue;

      final rawLang = (item['language'] ??
              item['lang'] ??
              item['lanName'] ??
              item['label'] ??
              item['audio'] ??
              item['name'] ??
              '')
          .toString()
          .trim();
      final rawLower = rawLang.toLowerCase();
      if (rawLower.contains(' sub') ||
          rawLower.endsWith('sub') ||
          rawLower.contains('subtitle') ||
          rawLower.contains('caption')) {
        continue;
      }

      var lanCode =
          (item['lanCode'] ?? item['code'] ?? '').toString().trim().toLowerCase();
      if (lanCode.length > 2) {
        if (lanCode.contains('-')) lanCode = lanCode.split('-').first;
        if (lanCode.contains('_')) lanCode = lanCode.split('_').first;
      }
      final isOriginal = item['isOriginal'] == true ||
          item['original'] == true ||
          rawLower == 'original' ||
          rawLower.contains('original audio') ||
          rawLower.contains('[original]');

      var cleanedName = rawLang
          .replaceAll(RegExp(r'\s*\[original\]\s*', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'\s*\(original\)\s*', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'\s+(?:dub|dubbed|audio|sub|subtitle)\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (lanCode.isEmpty && cleanedName.isNotEmpty) {
        final lowerCleaned = cleanedName.toLowerCase();
        for (final entry in _lanNames.entries) {
          if (entry.value.toLowerCase() == lowerCleaned) {
            lanCode = entry.key;
            break;
          }
        }
      }
      final mappedName = _lanNames[lanCode];
      final label = isOriginal
          ? 'Original'
          : (mappedName ?? (cleanedName.isNotEmpty ? cleanedName : 'Dub'));

      final dedupeKey = isOriginal
          ? 'orig'
          : (lanCode.isNotEmpty ? lanCode : label.toLowerCase());
      final secondaryKey =
          (lanCode.isNotEmpty ? lanCode : (mappedName?.toLowerCase() ?? ''));

      final record = (
        label: label,
        lanCode: lanCode,
        sid: sid,
        dp: dp,
        isOriginal: isOriginal,
        priority: _dubSortPriority(isOriginal: isOriginal, lanCode: lanCode),
      );

      // If an Original entry carries a known lanCode, suppress non-original dup of that same language.
      if (isOriginal) {
        final existingOrig = langIndex['orig'];
        if (existingOrig != null) continue;
        if (secondaryKey.isNotEmpty && langIndex.containsKey(secondaryKey)) {
          final idx = langIndex[secondaryKey]!;
          items[idx] = record;
          langIndex['orig'] = idx;
          continue;
        }
        final idx = items.length;
        items.add(record);
        langIndex['orig'] = idx;
        if (secondaryKey.isNotEmpty) langIndex[secondaryKey] = idx;
        continue;
      }

      if (langIndex.containsKey(dedupeKey)) {
        continue;
      }
      final idx = items.length;
      items.add(record);
      langIndex[dedupeKey] = idx;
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
      step: 'resolve_fallback',
      host: base,
    );
    if (res == null || res.statusCode != 200) {
      _setDiag(res == null ? 'resolve network-error' : 'resolve ${res.statusCode}');
      return const [];
    }
    try {
      final obj = jsonDecode(utf8.decode(res.bodyBytes));
      final rawList = <Map<String, dynamic>>[];
      if (obj is Map<String, dynamic>) {
        if (obj['ok'] == false) return const [];
        for (final key in ['dubs', 'subjects', 'results', 'items', 'data']) {
          final v = obj[key];
          if (v is List && v.isNotEmpty) {
            rawList.addAll(v.whereType<Map<String, dynamic>>());
            break;
          }
          if (v is Map<String, dynamic>) {
            final nestedSid = (v['sid'] ?? v['subjectId'])?.toString().trim() ?? '';
            final nestedDp = (v['dp'] ?? v['detailPath'])?.toString().trim() ?? '';
            if (nestedSid.isNotEmpty && nestedDp.isNotEmpty) {
              rawList.add(v);
              break;
            }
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
      return cleanAndDedupeDubs(rawList);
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
    int? runtimeMinutes,
    String? identity,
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
      final activeIdentity =
          (identity != null && identity.trim().isNotEmpty)
              ? _normalizeIdentity(identity)
              : _normalizeIdentity(playerDomain);
      final jwt = await _ensureGuestJwt(
        apiHost,
        identity: activeIdentity,
        forceRefresh: jwtRefreshed && attempt > 0,
        client: client,
      );
      final session = await _ensureCryptoSession(
        apiHost,
        playerDomain: playerDomain,
        jwt: jwt,
        forceRefresh: sessionRefreshed && attempt > 0,
        client: client,
      );
      if (session == null) {
        debugPrint('[Kanchipuram] play/v2 aborted: no crypto session');
        return null;
      }

      final queryParams = <String, String>{
        'subjectId': sid,
        'se': '$season',
        'ep': '$episode',
        'detailPath': dp,
        'streamSignType': '1',
      };
      final uri = Uri.parse('$apiHost/wefeed-h5api-bff/subject/play/v2')
          .replace(queryParameters: queryParams);
      final signedHeaders = buildPlayV2Headers(
        session: session,
        queryParams: queryParams,
        playerDomain: playerDomain,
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
        host: apiHost,
      );
      if (res == null) {
        _setDiag('play-v2 network-error');
        return null;
      }

      final errorReason =
          res.statusCode != 200 ? _extractErrorReason(res) : null;
      final reasonSuffix = errorReason != null ? ' $errorReason' : '';

      if (res.statusCode == 401 && !jwtRefreshed) {
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: 'play_v2',
          host: apiHost,
          status: 401,
          detail: 'jwt=refresh$reasonSuffix',
        );
        jwtRefreshed = true;
        sessionRefreshed = true;
        continue;
      }
      if (res.statusCode == 403) {
        if (!domainRediscovered) {
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: 'play_v2',
            host: apiHost,
            status: 403,
            detail: 'domain=rediscover$reasonSuffix',
          );
          domainRediscovered = true;
          sessionRefreshed = true;
          continue;
        }
        _setDiag('play-v2 403$reasonSuffix');
        return null;
      }
      if (res.statusCode != 200) {
        if ((res.statusCode == 400 || res.statusCode == 406) &&
            !sessionRefreshed &&
            errorReason != null) {
          final upper = errorReason.toUpperCase();
          if (upper.contains('SIGNATURE') ||
              upper.contains('SESSION') ||
              upper.contains('EXPIRED') ||
              upper.contains('KEY')) {
            ProviderDiag.log(
              provider: 'Kanchipuram',
              step: 'play_v2',
              host: apiHost,
              status: res.statusCode,
              detail: 'session=rotate reason=$errorReason',
            );
            sessionRefreshed = true;
            continue;
          }
        }
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: 'play_v2',
          host: apiHost,
          status: res.statusCode,
          errorClass: 'HTTP ${res.statusCode}',
          detail: errorReason != null ? 'reason=$errorReason' : null,
        );
        _setDiag('play-v2 ${res.statusCode}$reasonSuffix');
        return null;
      }

      Map<String, dynamic>? obj;
      try {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is Map<String, dynamic>) obj = decoded;
      } catch (e) {
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: 'play_v2',
          host: apiHost,
          status: 200,
          errorClass: 'parse-reject',
          detail: 'errType=${e.runtimeType}',
        );
        _setDiag('play-v2 parse-reject');
        return null;
      }
      if (obj == null) {
        _setDiag('play-v2 parse-reject');
        return null;
      }

      final encryptedPayload = obj['data'] ?? obj['payload'] ?? obj;
      final data = decryptPlayV2Payload(
        session: session,
        requestId: requestId,
        payload: encryptedPayload,
      );
      if (data == null) {
        if (!sessionRefreshed) {
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: 'decrypt',
            host: apiHost,
            status: 200,
            errorClass: 'parse-reject',
            detail: 'session=rotate',
          );
          sessionRefreshed = true;
          continue;
        }
        _lastDiag ??= 'play-v2 decrypt fail';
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
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: 'streams',
            host: apiHost,
            status: 200,
            errorClass: 'empty-streams',
            detail: 'domain=rediscover',
          );
          domainRediscovered = true;
          continue;
        }
        _setDiag('play-v2 empty-streams');
        return null;
      }
      final dummyReason = detectDummyReason(
        data,
        isTv: isTv,
        runtimeMinutes: runtimeMinutes,
      );
      if (dummyReason != null) {
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: 'dummy_guard',
          host: apiHost,
          status: 200,
          errorClass: 'noSource',
          detail: 'kanchi dummy rejected backend=play-v2 $dummyReason',
        );
        _setDiag('kanchi dummy rejected');
        return null;
      }
      return (playerDomain: playerDomain, data: data);
    }
    return null;
  }

  /// Detects dummy/legacy-promo trap play payloads across H5 and Play v2.
  /// Returns a diagnostic reason string when rejected, or `null` when valid.
  @visibleForTesting
  static String? detectDummyReason(
    Map<String, dynamic> data, {
    required bool isTv,
    int? runtimeMinutes,
  }) {
    int? parseExplicitSec(dynamic rawSec, {bool isMs = false}) {
      if (rawSec == null) return null;
      final n = rawSec is num ? rawSec.toInt() : int.tryParse(rawSec.toString().trim());
      if (n == null || n <= 0) return null;
      return isMs ? n ~/ 1000 : n;
    }

    int? durationSec = parseExplicitSec(data['durationSeconds']) ??
        parseExplicitSec(data['duration_seconds']) ??
        parseExplicitSec(data['durationMs'], isMs: true);

    final subject = data['subject'];
    if (durationSec == null && subject is Map<String, dynamic>) {
      durationSec = parseExplicitSec(subject['durationSeconds']) ??
          parseExplicitSec(subject['duration_seconds']) ??
          parseExplicitSec(subject['durationMs'], isMs: true);
    }

    final streams = data['streams'];
    var hasPromoMarker = false;
    if (streams is List) {
      for (final s in streams.whereType<Map<String, dynamic>>()) {
        durationSec ??= parseExplicitSec(s['durationSeconds']) ??
            parseExplicitSec(s['duration_seconds']) ??
            parseExplicitSec(s['durationMs'], isMs: true);
        final url = (s['url'] ?? s['resourceLink'] ?? '').toString().toLowerCase();
        final title = (s['title'] ?? s['name'] ?? '').toString().toLowerCase();
        if (url.contains('discontinued') ||
            url.contains('legacy-promo') ||
            title.contains('discontinued soon') ||
            title.contains('legacy promo')) {
          hasPromoMarker = true;
        }
      }
    }

    final bodyText =
        '${data['title'] ?? ''} ${data['msg'] ?? ''} ${data['message'] ?? ''}'
            .toLowerCase();
    if (bodyText.contains('discontinued soon') ||
        bodyText.contains('legacy promo')) {
      hasPromoMarker = true;
    }

    if (hasPromoMarker && (durationSec == null || durationSec < 300)) {
      return 'shape=legacy-promo dur=${durationSec ?? 0}s';
    }
    if (!isTv && durationSec != null && durationSec < 300) {
      return 'dur=${durationSec}s<300s';
    }
    if (durationSec != null &&
        runtimeMinutes != null &&
        runtimeMinutes > 10) {
      final expectedSec = runtimeMinutes * 60;
      final diffRatio = (durationSec - expectedSec).abs() / expectedSec;
      if (diffRatio > 0.15) {
        return 'dur=${durationSec}s vs runtime=${expectedSec}s';
      }
    }
    return null;
  }

  static Future<({Map<String, dynamic>? data, int? status})> _fetchH5Detail({
    required String sid,
    http.Client? client,
  }) async {
    final uri = Uri.parse('$defaultH5WebHost/wefeed-h5-bff/web/subject/detail')
        .replace(
      queryParameters: <String, String>{
        'subjectId': sid,
      },
    );
    final res = await _sendWith429Retry(
      () => client != null
          ? client.get(uri, headers: _h5Headers)
          : http.get(uri, headers: _h5Headers),
      step: 'h5_detail',
      host: defaultH5WebHost,
    );
    if (res == null) return (data: null, status: null);
    if (res.statusCode != 200) return (data: null, status: res.statusCode);
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final data = decoded['data'];
        if (data is Map<String, dynamic>) return (data: data, status: 200);
        return (data: decoded, status: 200);
      }
    } catch (_) {}
    return (data: null, status: 200);
  }

  static Future<List<RegularSubtitleLinks>> _fetchH5Captions({
    required String sid,
    required String dp,
    required String streamId,
    required String format,
    http.Client? client,
  }) async {
    final uri =
        Uri.parse('$defaultH5WebHost/wefeed-h5-bff/web/subject/caption')
            .replace(
      queryParameters: <String, String>{
        'format': format,
        'id': streamId,
        'subjectId': sid,
        'detail_path': dp,
      },
    );
    final headers = _h5PlayHeaders(sid: sid, dp: dp);
    final res = await _sendWith429Retry(
      () => client != null
          ? client.get(uri, headers: headers)
          : http.get(uri, headers: headers),
      step: 'h5_caption',
      host: defaultH5WebHost,
    );
    if (res == null || res.statusCode != 200) {
      return const <RegularSubtitleLinks>[];
    }
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      final container = decoded is Map<String, dynamic> &&
              decoded['data'] is Map<String, dynamic>
          ? decoded['data'] as Map<String, dynamic>
          : decoded;
      final captions = container is Map<String, dynamic>
          ? container['captions']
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
            headers: headers,
          ),
        );
      }
      return out;
    } catch (_) {
      return const <RegularSubtitleLinks>[];
    }
  }

  static int? _parseIntField(dynamic raw, {bool isMs = false}) {
    if (raw == null) return null;
    final n = raw is num ? raw.toInt() : int.tryParse(raw.toString().trim());
    if (n == null || n < 0) return null;
    return isMs ? n ~/ 1000 : n;
  }

  static String _entryDiagSummary(Map<String, dynamic> item, String url) {
    final res = (item['resolutions'] ?? item['resolution'] ?? '0').toString().trim();
    final size = _parseIntField(item['size']) ?? -1;
    final dur = _parseIntField(item['duration']) ??
        _parseIntField(item['durationSeconds']) ??
        _parseIntField(item['duration_seconds']) ??
        _parseIntField(item['durationMs'], isMs: true) ??
        -1;
    final vip = item['vipLocked'] ?? '-';
    final codec = (item['codecName'] ?? item['format'] ?? '-').toString().trim();
    final parsed = Uri.tryParse(url);
    final host = (parsed?.host ?? '').isNotEmpty ? parsed!.host : '-';
    final segs = parsed?.pathSegments.where((s) => s.isNotEmpty).toList() ?? const <String>[];
    final path1 = segs.isNotEmpty ? '/${segs.first}' : '/';
    return 'res=$res/sz=$size/dur=$dur/vip=$vip/c=$codec/$host$path1';
  }

  static String? _webTrapReason(Map<String, dynamic> item, String url) {
    if (url.isEmpty) return 'empty-url';
    final lowerUrl = url.toLowerCase();
    if (!lowerUrl.startsWith('http://') && !lowerUrl.startsWith('https://')) {
      return 'non-http';
    }
    final parsed = Uri.tryParse(url);
    final path = (parsed?.path ?? url).toLowerCase();
    if (path.contains('/other/')) return 'trap-other';

    final host = (parsed?.host ?? '').toLowerCase();
    final sizeBytes = _parseIntField(item['size']);
    if (sizeBytes != null &&
        sizeBytes > 0 &&
        sizeBytes < 10 * 1024 * 1024 &&
        host.contains('macdn')) {
      return 'trap-macdn-small';
    }

    final durSec = _parseIntField(item['duration']) ??
        _parseIntField(item['durationSeconds']) ??
        _parseIntField(item['duration_seconds']) ??
        _parseIntField(item['durationMs'], isMs: true);
    if (durSec != null &&
        durSec > 0 &&
        durSec <= 30 &&
        (sizeBytes == null || sizeBytes <= 0 || sizeBytes < 10 * 1024 * 1024)) {
      return 'trap-short';
    }

    final itemTitle =
        (item['title'] ?? item['name'] ?? '').toString().toLowerCase();
    if (lowerUrl.contains('discontinued') ||
        lowerUrl.contains('legacy-promo') ||
        itemTitle.contains('discontinued soon') ||
        itemTitle.contains('legacy promo')) {
      return 'trap-promo';
    }
    return null;
  }

  static Future<({String dp, String dpSrc, String detailStatus})>
      _resolveDubDetailPath({
    required String sid,
    required String givenDp,
    String givenSrc = 'given',
    bool forceRefresh = false,
    http.Client? client,
  }) async {
    if (!forceRefresh) {
      final cached = _detailPathCache[sid];
      if (cached != null && cached.isNotEmpty) {
        return (dp: cached, dpSrc: 'cache', detailStatus: 'cached');
      }
    }
    final detailRes = await _fetchH5Detail(sid: sid, client: client);
    final detailStatus = detailRes.status?.toString() ?? 'err';
    final data = detailRes.data;
    final subject = data?['subject'];
    final ownDp = (subject is Map<String, dynamic>
            ? subject['detailPath']?.toString().trim()
            : null) ??
        data?['detailPath']?.toString().trim() ??
        '';
    if (ownDp.isNotEmpty) {
      _detailPathCache[sid] = ownDp;
      return (dp: ownDp, dpSrc: 'detail', detailStatus: detailStatus);
    }
    return (dp: givenDp, dpSrc: givenSrc, detailStatus: detailStatus);
  }

  static Future<({Map<String, dynamic> data, int se, int ep, int status, String source})?>
      _fetchH5PlayOrDownload({
    required String sid,
    required String dp,
    required bool isTv,
    required int season,
    required int episode,
    int? runtimeMinutes,
    bool playOnly = true,
    http.Client? client,
    void Function(String)? onLegDiag,
  }) async {
    final pairs = isTv
        ? <(int, int)>[(season, episode)]
        : const <(int, int)>[(0, 0), (1, 1)];
    final endpoints = playOnly ? const <String>['play'] : const <String>['play', 'download'];
    final headers = _h5PlayHeaders(sid: sid, dp: dp);
    for (final (se, ep) in pairs) {
      final results = await Future.wait(
        endpoints.map((endpoint) async {
          final sw = Stopwatch()..start();
          final uri = Uri.parse(
            '$defaultH5WebHost/wefeed-h5-bff/web/subject/$endpoint',
          ).replace(
            queryParameters: <String, String>{
              'subjectId': sid,
              'se': '$se',
              'ep': '$ep',
              'detail_path': dp,
            },
          );
          final res = await _sendWith429Retry(
            () => client != null
                ? client.get(uri, headers: headers)
                : http.get(uri, headers: headers),
            step: 'h5_$endpoint',
            host: defaultH5WebHost,
          );
          sw.stop();
          final ms = sw.elapsedMilliseconds;
          if (res == null) {
            onLegDiag?.call('h5_$endpoint=(err/-/-/-/${ms}ms)');
            return null;
          }
          if (res.statusCode != 200) {
            onLegDiag?.call('h5_$endpoint=(${res.statusCode}/-/-/-/${ms}ms)');
            return null;
          }
          Map<String, dynamic>? decoded;
          try {
            final raw = jsonDecode(utf8.decode(res.bodyBytes));
            if (raw is Map<String, dynamic>) decoded = raw;
          } catch (_) {
            onLegDiag?.call('h5_$endpoint=(200/parse-err/-/-/${ms}ms)');
            return null;
          }
          if (decoded == null) return null;
          final code = decoded['code'];
          final data = decoded['data'] is Map<String, dynamic>
              ? decoded['data'] as Map<String, dynamic>
              : decoded;
          final rawStreams = data['streams'];
          final rawDownloads = data['downloads'];
          final hls = data['hls'];
          final dash = data['dash'];
          final streamItems = rawStreams is List
              ? rawStreams.whereType<Map<String, dynamic>>().toList()
              : const <Map<String, dynamic>>[];
          final downloadItems = rawDownloads is List
              ? rawDownloads.whereType<Map<String, dynamic>>().toList()
              : const <Map<String, dynamic>>[];
          final hasHlsOrDash = (hls is List && hls.isNotEmpty) ||
              (dash is List && dash.isNotEmpty);
          final nRaw = streamItems.length + downloadItems.length;
          if (nRaw == 0 && !hasHlsOrDash) {
            if (data['limitedCode'] != null ||
                data['hasResource'] == false ||
                (data['resource'] is Map &&
                    (data['resource'] as Map)['hasResource'] == false)) {
              onLegDiag?.call('h5_$endpoint=(200/$code/0/member-gated/${ms}ms)');
              _setDiag('h5 member-gated');
            } else {
              onLegDiag?.call('h5_$endpoint=(200/$code/0/empty/${ms}ms)');
            }
            return null;
          }

          final keepStreams = <Map<String, dynamic>>[];
          final keepDownloads = <Map<String, dynamic>>[];
          final rejectReasons = <String>{};
          final entrySummaries = <String>[];

          void filterList(
            List<Map<String, dynamic>> src,
            List<Map<String, dynamic>> dst,
          ) {
            for (final item in src) {
              final url = (item['resourceLink'] ??
                      item['url'] ??
                      item['sourceUrl'] ??
                      '')
                  .toString()
                  .trim();
              if (entrySummaries.length < 8) {
                entrySummaries.add(_entryDiagSummary(item, url));
              }
              final trap = _webTrapReason(item, url);
              if (trap != null) {
                rejectReasons.add(trap);
                continue;
              }
              dst.add(item);
            }
          }

          filterList(streamItems, keepStreams);
          filterList(downloadItems, keepDownloads);

          final nKeep = keepStreams.length + keepDownloads.length;
          if (nKeep == 0 && !hasHlsOrDash) {
            final rej = rejectReasons.isNotEmpty
                ? rejectReasons.join(',')
                : 'all-filtered';
            final entriesTag = entrySummaries.isNotEmpty
                ? ' entries=[${entrySummaries.join(';')}]'
                : '';
            onLegDiag?.call(
              'h5_$endpoint=(200/$code/0/$rej/${ms}ms)$entriesTag',
            );
            _setDiag('kanchi web trap rejected');
            return null;
          }

          final filteredData = <String, dynamic>{
            ...data,
            'streams': keepStreams,
            'downloads': keepDownloads,
          };
          final dummyReason = detectDummyReason(
            filteredData,
            isTv: isTv,
            runtimeMinutes: runtimeMinutes,
          );
          var runtimeWarn = '';
          if (dummyReason != null) {
            final isRuntimeMismatchOnly = dummyReason.contains(' vs runtime=');
            if (!isRuntimeMismatchOnly) {
              ProviderDiag.log(
                provider: 'Kanchipuram',
                step: 'dummy_guard',
                host: defaultH5WebHost,
                status: 200,
                errorClass: 'noSource',
                detail: 'kanchi dummy rejected backend=web-play $dummyReason',
              );
              onLegDiag?.call('h5_$endpoint=(200/$code/0/dummy/${ms}ms)');
              _setDiag('kanchi dummy rejected');
              return null;
            }
            runtimeWarn = ',runtime-mismatch';
          }
          final rej = rejectReasons.isNotEmpty
              ? '${rejectReasons.join(',')}$runtimeWarn'
              : (runtimeWarn.isNotEmpty ? 'runtime-mismatch' : '-');
          onLegDiag?.call('h5_$endpoint=(200/$code/$nKeep/$rej/${ms}ms)');
          return (
            data: filteredData,
            se: se,
            ep: ep,
            status: 200,
            source: endpoint == 'play' ? 'web-play' : 'web-dl',
          );
        }),
      );
      final valid = results.whereType<
          ({Map<String, dynamic> data, int se, int ep, int status, String source})>().toList();
      if (valid.isNotEmpty) {
        return valid.first;
      }
    }
    return null;
  }

  static Map<String, String> h5CdnHeaders({
    required String sid,
    required String dp,
    String? signCookie,
    bool usePlayPageReferer = false,
  }) =>
      <String, String>{
        'User-Agent': _mikuChromeUa,
        'Referer': usePlayPageReferer
            ? '$defaultH5WebHost/spa/videoPlayPage/movies/$dp?id=$sid&type=/movie/detail'
            : '$defaultH5WebHost/',
        if (signCookie != null && signCookie.isNotEmpty) 'Cookie': signCookie,
      };

  /// Opportunistic `h5-api.aoneroom.com` download leg used alongside Miku web-play.
  /// Uses exact Chrome Pixel 8 UA + videoPlayPage Referer + X-No-High-Risk-Restrict: 1,
  /// with NO Origin, NO Authorization, and no cookies/tokens.
  static Future<({Map<String, dynamic> data, int se, int ep, int status, String source})?>
      fetchH5ApiDownload({
    required String sid,
    required String dp,
    required bool isTv,
    int season = 0,
    int episode = 0,
    int? runtimeMinutes,
    String? hostOverride,
    http.Client? client,
    void Function(String)? onLegDiag,
  }) async {
    final baseHost = (hostOverride ?? defaultApiHosts.first)
        .replaceFirst(RegExp(r'/+$'), '');
    final pairs = isTv
        ? <(int, int)>[(season, episode)]
        : const <(int, int)>[(0, 0), (1, 1)];
    final headers = _h5PlayHeaders(sid: sid, dp: dp);
    const minMovieBytes = 20000000;

    for (final (se, ep) in pairs) {
      final uri =
          Uri.parse('$baseHost/wefeed-h5api-bff/subject/download').replace(
        queryParameters: <String, String>{
          'subjectId': sid,
          'se': '$se',
          'ep': '$ep',
          'detailPath': dp,
        },
      );
      final res = await _sendWith429Retry(
        () => client != null
            ? client.get(uri, headers: headers)
            : http.get(uri, headers: headers),
        step: 'h5_dl',
        host: baseHost,
      );
      if (res == null) {
        onLegDiag?.call('h5_dl=err');
        continue;
      }
      if (res.statusCode != 200) {
        onLegDiag?.call('h5_dl=${res.statusCode}');
        continue;
      }
      Map<String, dynamic>? decoded;
      try {
        final raw = jsonDecode(utf8.decode(res.bodyBytes));
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {
        onLegDiag?.call('h5_dl=parse-err');
        continue;
      }
      if (decoded == null) continue;
      final data = decoded['data'] is Map<String, dynamic>
          ? decoded['data'] as Map<String, dynamic>
          : decoded;

      final dummyReason = detectDummyReason(
        data,
        isTv: isTv,
        runtimeMinutes: runtimeMinutes,
      );
      if (dummyReason != null) {
        ProviderDiag.log(
          provider: 'Kanchipuram',
          step: 'dummy_guard',
          host: baseHost,
          status: 200,
          errorClass: 'noSource',
          detail: 'kanchi dummy rejected backend=h5-dl $dummyReason',
        );
        onLegDiag?.call('h5_dl=dummy');
        _setDiag('kanchi dummy rejected');
        continue;
      }

      final rawDownloads = data['downloads'];
      if (rawDownloads is! List || rawDownloads.isEmpty) {
        onLegDiag?.call('h5_dl=empty');
        continue;
      }

      final downloadItems =
          rawDownloads.whereType<Map<String, dynamic>>().toList();
      final validDownloads = <Map<String, dynamic>>[];
      var hasPromoShape = false;
      final entrySummaries = <String>[];

      for (final item in downloadItems) {
        final url = (item['resourceLink'] ??
                item['url'] ??
                item['sourceUrl'] ??
                '')
            .toString()
            .trim();
        if (entrySummaries.length < 8) {
          entrySummaries.add(_entryDiagSummary(item, url));
        }

        final vip = item['vipLocked'];
        if (vip == true || vip == 1 || vip?.toString().toLowerCase() == 'true') {
          continue;
        }
        if (url.isEmpty) continue;
        final lowerUrl = url.toLowerCase();
        if (!lowerUrl.startsWith('http://') && !lowerUrl.startsWith('https://')) {
          continue;
        }
        final parsedUri = Uri.tryParse(url);
        final path = (parsedUri?.path ?? url).toLowerCase();
        final resStr = (item['resolutions'] ?? item['resolution'] ?? '')
            .toString()
            .trim();
        final resInt = int.tryParse(resStr.replaceAll(RegExp(r'[^0-9]'), ''));
        final durSec = _parseIntField(item['duration']) ??
            _parseIntField(item['durationSeconds']) ??
            _parseIntField(item['duration_seconds']) ??
            _parseIntField(item['durationMs'], isMs: true);

        if ((resInt == null || resInt <= 0) ||
            (durSec != null && durSec > 0 && durSec <= 30) ||
            path.contains('/other/')) {
          hasPromoShape = true;
          continue;
        }

        final itemTitle =
            (item['title'] ?? item['name'] ?? '').toString().toLowerCase();
        if (lowerUrl.contains('discontinued') ||
            lowerUrl.contains('legacy-promo') ||
            itemTitle.contains('discontinued soon') ||
            itemTitle.contains('legacy promo')) {
          hasPromoShape = true;
          continue;
        }

        if (!isTv) {
          final sizeBytes = _parseIntField(item['size']);
          if (sizeBytes != null && sizeBytes > 0 && sizeBytes < minMovieBytes) {
            continue;
          }
        }
        validDownloads.add(item);
      }

      if (validDownloads.isEmpty) {
        final entriesTag = entrySummaries.isNotEmpty
            ? ' dl_entries=[${entrySummaries.join(';')}]'
            : '';
        if (hasPromoShape) {
          onLegDiag?.call('h5_dl=dummy(n=0/raw=${downloadItems.length})$entriesTag');
          _setDiag('kanchi h5_dl dummy promo');
        } else {
          onLegDiag?.call('h5_dl=200(n=0)$entriesTag');
        }
        continue;
      }

      onLegDiag?.call('h5_dl=200(n=${validDownloads.length})');
      final filteredData = <String, dynamic>{
        ...data,
        'downloads': validDownloads,
        'streams': const <dynamic>[],
        'hls': const <dynamic>[],
        'dash': const <dynamic>[],
      };
      return (data: filteredData, se: se, ep: ep, status: 200, source: 'h5-dl');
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
    String? identity,
    http.Client? client,
  }) async {
    if (streamId.isEmpty) return const <RegularSubtitleLinks>[];
    try {
      final jwt = await _ensureGuestJwt(
        apiHost,
        identity: identity ?? _normalizeIdentity(playerDomain),
        client: client,
      );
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
        host: apiHost,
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
    Map<String, String>? headersOverride,
    void Function(bool hasCookie)? onCookieStatus,
    void Function()? onCapBypassed,
  }) {
    final baseHeaders = headersOverride ??
        <String, String>{
          'Referer': '$playerDomain/',
          'Origin': playerDomain,
          'User-Agent': _userAgent,
        };
    final topSignCookie = data['signCookie']?.toString().trim() ?? '';
    final playConfig = data['playConfig'];
    final maxResolution = playConfig is Map<String, dynamic>
        ? ((playConfig['maxResolution'] as num?)?.toInt() ??
            int.tryParse(playConfig['maxResolution']?.toString() ?? ''))
        : null;
    var addedMeasuredStream = false;
    var anyCookie = false;
    final rawStreams = data['streams'];
    final rawDownloads = data['downloads'];
    final combinedStreams = <Map<String, dynamic>>[
      if (rawStreams is List) ...rawStreams.whereType<Map<String, dynamic>>(),
      if (rawDownloads is List) ...rawDownloads.whereType<Map<String, dynamic>>(),
    ];
    if (combinedStreams.isNotEmpty) {
      int resOf(Map<String, dynamic> s) {
        final raw = (s['resolutions'] ?? s['resolution'] ?? '').toString();
        return int.tryParse(raw.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      }

      combinedStreams.sort((a, b) => resOf(b).compareTo(resOf(a)));
      final withinCap = <Map<String, dynamic>>[];
      final overCap = <Map<String, dynamic>>[];
      for (final s in combinedStreams) {
        final url = (s['resourceLink'] ?? s['url'] ?? s['sourceUrl'] ?? '')
            .toString()
            .trim();
        if (url.isEmpty) continue;
        final res = (s['resolutions'] ?? s['resolution'] ?? '').toString().trim();
        final resInt = int.tryParse(res.replaceAll(RegExp(r'[^0-9]'), ''));
        if (maxResolution != null &&
            maxResolution > 0 &&
            resInt != null &&
            resInt > maxResolution) {
          overCap.add(s);
        } else {
          withinCap.add(s);
        }
      }
      final toEmit = withinCap.isNotEmpty
          ? withinCap
          : (overCap.isNotEmpty ? <Map<String, dynamic>>[overCap.last] : const <Map<String, dynamic>>[]);
      if (withinCap.isEmpty && overCap.isNotEmpty) {
        onCapBypassed?.call();
      }

      for (final s in toEmit) {
        final url = (s['resourceLink'] ?? s['url'] ?? s['sourceUrl'] ?? '')
            .toString()
            .trim();
        if (url.isEmpty) continue;
        final res = (s['resolutions'] ?? s['resolution'] ?? '').toString().trim();
        final resInt = int.tryParse(res.replaceAll(RegExp(r'[^0-9]'), ''));
        final quality = res.isNotEmpty
            ? (res.toLowerCase().endsWith('p') ? res : '${res}p')
            : 'Auto';
        if (!seen.add('$serverLabel|$quality')) continue;
        if (resInt != null && resInt > 0) addedMeasuredStream = true;
        final streamSignCookie = s['signCookie']?.toString().trim() ?? '';
        final signCookie =
            topSignCookie.isNotEmpty ? topSignCookie : streamSignCookie;
        if (signCookie.isNotEmpty) anyCookie = true;
        final headers = <String, String>{
          ...baseHeaders,
          if (signCookie.isNotEmpty) 'Cookie': signCookie,
        };
        final host = ProviderDiag.hostOnly(url);
        if (host != '-') {
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: 'streams',
            host: host,
            status: 200,
            detail: 'quality=$quality dub=$serverLabel cookie=${signCookie.isNotEmpty}',
          );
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
    if (!addedMeasuredStream) {
      final fallbackHeaders = <String, String>{
        ...baseHeaders,
        if (topSignCookie.isNotEmpty) 'Cookie': topSignCookie,
      };
      for (final (key, isHls, isDash) in const <(String, bool, bool)>[
        ('hls', true, false),
        ('dash', false, true),
      ]) {
        final list = data[key];
        if (list is! List) continue;
        for (final entry in list) {
          final url = entry is Map<String, dynamic>
              ? (entry['url'] ?? entry['resourceLink'] ?? '').toString().trim()
              : entry?.toString().trim() ?? '';
          if (url.isEmpty) continue;
          final quality = isHls ? 'HLS' : 'DASH';
          if (!seen.add('$serverLabel|$quality')) continue;
          if (topSignCookie.isNotEmpty) anyCookie = true;
          out.add(
            RegularVideoLinks(
              url: url,
              quality: quality,
              server: serverLabel,
              isM3U8: isHls,
              isDash: isDash,
              headers: fallbackHeaders,
            ),
          );
        }
      }
    }
    onCookieStatus?.call(anyCookie);
  }

  static int _maxHeight(List<RegularVideoLinks> links) {
    var best = 0;
    for (final l in links) {
      final h = int.tryParse((l.quality ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      if (h > best) best = h;
    }
    return best;
  }

  static int _dubOrderWeight(
      ({String label, String lanCode, String sid, String dp, bool isOriginal})
          d) {
    if (d.isOriginal) return -1;
    const order = <String>['hi', 'ta', 'te', 'ml', 'kn', 'en'];
    final idx = order.indexOf(d.lanCode.toLowerCase());
    return idx >= 0 ? idx : order.length;
  }

  /// Primary H5 web BFF playback entry point for resolved dub targets.
  static Future<ProviderLoadResult> playDubsH5({
    required List<({String label, String lanCode, String sid, String dp, bool isOriginal})> dubs,
    required bool isTv,
    int seasonNumber = 0,
    int episodeNumber = 0,
    int? runtimeMinutes,
    String? legPrefix,
    String givenDpSource = 'given',
    String enrichLabel = 'none',
    Future<({
      List<({String label, String lanCode, String sid, String dp, bool isOriginal})>
          extraDubs,
      String enrichLabel,
    })>? enrichFuture,
    http.Client? client,
  }) async {
    _lastDiag = null;
    if (dubs.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: 'Kanchipuram: empty dubs',
      );
    }
    final budgetSw = Stopwatch()..start();
    final orderedDubs = dubs.take(_maxDubs).toList()
      ..sort((a, b) => _dubOrderWeight(a).compareTo(_dubOrderWeight(b)));

    final links = <RegularVideoLinks>[];
    final seen = <String>{};
    var anyCdnCookie = false;
    ({String sid, String dp, String streamId, String format})? captionTarget;
    final legNotes = <String>[
      if (legPrefix != null && legPrefix.isNotEmpty) legPrefix,
    ];
    void recordNote(String note) {
      if (!legNotes.contains(note)) legNotes.add(note);
    }

    Future<({
      ({String label, String lanCode, String sid, String dp, bool isOriginal}) dub,
      String dp,
      ({Map<String, dynamic> data, int se, int ep, int status, String source})? play,
    })> resolveDub(
      ({String label, String lanCode, String sid, String dp, bool isOriginal}) dub,
    ) =>
        _withAoneroomSlot(() async {
          final tag = dub.lanCode.isNotEmpty
              ? dub.lanCode
              : (dub.isOriginal ? 'orig' : dub.label);
          void recordDubNote(String note) => recordNote('$tag:$note');

          final cachedDp = _detailPathCache[dub.sid];
          var activeDp =
              (cachedDp != null && cachedDp.isNotEmpty) ? cachedDp : dub.dp;
          final dpSrc =
              (cachedDp != null && cachedDp.isNotEmpty) ? 'cache' : givenDpSource;
          recordDubNote('dp_src=$dpSrc');

          var play = await _fetchH5PlayOrDownload(
            sid: dub.sid,
            dp: activeDp,
            isTv: isTv,
            season: isTv ? seasonNumber : 0,
            episode: isTv ? episodeNumber : 0,
            runtimeMinutes: runtimeMinutes,
            playOnly: true,
            client: client,
            onLegDiag: recordDubNote,
          );

          // Detail fetch ONLY on play empty/404 retry.
          if (play == null &&
              dub.sid.isNotEmpty &&
              budgetSw.elapsed < _providerBudget) {
            final resolvedDp = await _resolveDubDetailPath(
              sid: dub.sid,
              givenDp: dub.dp,
              givenSrc: givenDpSource,
              client: client,
            );
            recordDubNote('h5_detail=${resolvedDp.detailStatus}');
            if (resolvedDp.dp.isNotEmpty && resolvedDp.dp != activeDp) {
              activeDp = resolvedDp.dp;
              recordDubNote('dp_src=${resolvedDp.dpSrc}');
              play = await _fetchH5PlayOrDownload(
                sid: dub.sid,
                dp: activeDp,
                isTv: isTv,
                season: isTv ? seasonNumber : 0,
                episode: isTv ? episodeNumber : 0,
                runtimeMinutes: runtimeMinutes,
                playOnly: true,
                client: client,
                onLegDiag: recordDubNote,
              );
            }
          }

          // h5_dl ONLY when that dub's play is empty/failed (never opportunistic).
          if (play == null && budgetSw.elapsed < _providerBudget) {
            play = await fetchH5ApiDownload(
              sid: dub.sid,
              dp: activeDp,
              isTv: isTv,
              season: isTv ? seasonNumber : 0,
              episode: isTv ? episodeNumber : 0,
              runtimeMinutes: runtimeMinutes,
              client: client,
              onLegDiag: recordDubNote,
            );
          }
          return (dub: dub, dp: activeDp, play: play);
        });

    String? winningBackend;
    void collectEntry(
      ({
        ({String label, String lanCode, String sid, String dp, bool isOriginal}) dub,
        String dp,
        ({Map<String, dynamic> data, int se, int ep, int status, String source})? play,
      }) entry,
    ) {
      final play = entry.play;
      if (play == null) return;
      winningBackend ??= play.source;
      recordNote('cdn_ref=h5');
      _appendLinks(
        data: play.data,
        playerDomain: defaultH5WebHost,
        serverLabel: entry.dub.label,
        out: links,
        seen: seen,
        headersOverride: h5CdnHeaders(sid: entry.dub.sid, dp: entry.dp),
        onCookieStatus: (hasCookie) {
          if (hasCookie) anyCdnCookie = true;
        },
        onCapBypassed: () => recordNote('cap_bypassed=1'),
      );
      if (captionTarget == null) {
        final streams = play.data['streams'];
        final downloads = play.data['downloads'];
        final first =
            streams is List && streams.isNotEmpty && streams.first is Map
                ? streams.first as Map<String, dynamic>
                : (downloads is List &&
                        downloads.isNotEmpty &&
                        downloads.first is Map
                    ? downloads.first as Map<String, dynamic>
                    : null);
        final streamId = first?['id']?.toString().trim() ?? '';
        final format = (first?['format']?.toString().trim() ?? '').isNotEmpty
            ? first!['format'].toString().trim()
            : 'MP4';
        captionTarget = (
          sid: entry.dub.sid,
          dp: entry.dp,
          streamId: streamId,
          format: format,
        );
      }
    }

    var effectiveEnrich = enrichLabel;
    final completedBySid = <String, ({
      ({String label, String lanCode, String sid, String dp, bool isOriginal}) dub,
      String dp,
      ({Map<String, dynamic> data, int se, int ep, int status, String source})? play,
    })>{};
    final inFlightDubs = <String, Future<void>>{};

    Future<void> launchDub(
      ({String label, String lanCode, String sid, String dp, bool isOriginal}) d,
    ) {
      final f = resolveDub(d).then((entry) {
        completedBySid[d.sid] = entry;
      }, onError: (_) {});
      inFlightDubs[d.sid] = f;
      return f;
    }

    // Start all initial dubs immediately through the <=3 semaphore.
    for (final d in orderedDubs) {
      launchDub(d);
    }

    // Await Original first, concurrently with optional standalone enrichment.
    final firstFuture = inFlightDubs[orderedDubs.first.sid]!;
    if (enrichFuture != null) {
      final graceLimit = dubGraceTimeoutOverride ?? const Duration(seconds: 8);
      final remainingBudget = _providerBudget - budgetSw.elapsed;
      final enrichCap =
          graceLimit < remainingBudget ? graceLimit : remainingBudget;
      final (__, enriched) = await (
        firstFuture,
        enrichFuture.timeout(
          enrichCap > Duration.zero ? enrichCap : Duration.zero,
          onTimeout: () => (
            extraDubs: const <({
              String label,
              String lanCode,
              String sid,
              String dp,
              bool isOriginal,
            })>[],
            enrichLabel: 'timeout',
          ),
        ),
      ).wait;
      effectiveEnrich = enriched.enrichLabel;
      if (enriched.extraDubs.isNotEmpty) {
        final seenSids = orderedDubs.map((d) => d.sid).toSet();
        final seenLangs =
            orderedDubs.map((d) => d.label.toLowerCase()).toSet();
        for (final extra in enriched.extraDubs) {
          if (orderedDubs.length >= _maxDubs) break;
          if (!seenSids.add(extra.sid)) continue;
          final langKey = extra.label.toLowerCase();
          if (!seenLangs.add(langKey)) continue;
          orderedDubs.add(extra);
          launchDub(extra);
        }
        orderedDubs
            .sort((a, b) => _dubOrderWeight(a).compareTo(_dubOrderWeight(b)));
      }
    } else {
      await firstFuture;
    }

    final firstEntry = completedBySid[orderedDubs.first.sid];
    final firstSucceeded = firstEntry?.play != null;

    // Grace-await remaining dubs within bounded deadline so all fast dubs collect.
    final restFutures = [
      for (final d in orderedDubs)
        if (d.sid != orderedDubs.first.sid && inFlightDubs[d.sid] != null)
          inFlightDubs[d.sid]!,
    ];
    if (restFutures.isNotEmpty) {
      final remainingBudget = _providerBudget - budgetSw.elapsed;
      if (remainingBudget > Duration.zero) {
        final defaultGrace =
            dubGraceTimeoutOverride ?? const Duration(seconds: 8);
        final effectiveGrace = firstSucceeded
            ? (defaultGrace < remainingBudget ? defaultGrace : remainingBudget)
            : remainingBudget;
        if (effectiveGrace > Duration.zero) {
          await Future.any<void>([
            Future.wait<void>(restFutures).then((_) {}),
            Future<void>.delayed(effectiveGrace),
          ]);
        }
      }
    }

    // Collect every finished dub in orderedDubs order; count pending.
    var pendingCount = 0;
    for (final d in orderedDubs) {
      final entry = completedBySid[d.sid];
      if (entry == null) {
        pendingCount++;
      } else {
        collectEntry(entry);
      }
    }

    recordNote('cdn_cookie=${anyCdnCookie ? 'yes' : 'no'}');
    final legSummary = legNotes.isNotEmpty ? ' (${legNotes.join(' ')})' : '';
    final targetsTag =
        'targets=${orderedDubs.length}[${orderedDubs.map((d) => d.isOriginal ? 'Original' : (d.lanCode.isNotEmpty ? d.lanCode : d.label)).join(',')}]';
    if (links.isEmpty) {
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic:
            'Kanchipuram: ${_lastDiag ?? 'h5 empty-streams'} $targetsTag dubs=0/${orderedDubs.length} pending=$pendingCount enrich=$effectiveEnrich$legSummary',
      );
    }

    // Captions are non-blocking: fire in background so hanging captions never delay links.
    if (captionTarget != null) {
      unawaited(
        _fetchH5Captions(
          sid: captionTarget!.sid,
          dp: captionTarget!.dp,
          streamId: captionTarget!.streamId,
          format: captionTarget!.format,
          client: client,
        ).then((_) {}, onError: (_) {}),
      );
    }

    final maxH = _maxHeight(links);
    final collectedLangs = <String>[];
    for (final l in links) {
      final s = (l.server ?? '').trim();
      if (s.isNotEmpty && !collectedLangs.contains(s)) {
        collectedLangs.add(s);
      }
    }
    final dubCount = collectedLangs.length;
    final backend = winningBackend ?? 'web-play';
    return ProviderLoadResult(
      success: true,
      videoLinks: links,
      subtitleLinks: const <RegularSubtitleLinks>[],
      diagnostic:
          'Kanchipuram: backend=$backend max=${maxH}p $targetsTag dubs=$dubCount/${orderedDubs.length} langs=[${collectedLangs.join(',')}] pending=$pendingCount enrich=$effectiveEnrich$legSummary',
    );
  }

  /// Shared `h5-api.aoneroom.com` download leg for pre-resolved dub targets (used by Nalanda).
  static Future<ProviderLoadResult> playDubsH5ApiDownload({
    required List<({String label, String lanCode, String sid, String dp, bool isOriginal})> dubs,
    required bool isTv,
    int seasonNumber = 0,
    int episodeNumber = 0,
    int? runtimeMinutes,
    String? hostOverride,
    http.Client? client,
  }) async {
    _lastDiag = null;
    if (dubs.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: 'h5-dl empty dubs',
      );
    }
    final links = <RegularVideoLinks>[];
    final seen = <String>{};
    ({String sid, String dp, String streamId, String format})? captionTarget;
    final legNotes = <String>[];

    final results = await Future.wait(
      dubs.take(_maxDubs).map((dub) async {
        final play = await fetchH5ApiDownload(
          sid: dub.sid,
          dp: dub.dp,
          isTv: isTv,
          season: isTv ? seasonNumber : 0,
          episode: isTv ? episodeNumber : 0,
          runtimeMinutes: runtimeMinutes,
          hostOverride: hostOverride,
          client: client,
          onLegDiag: (note) {
            if (!legNotes.contains(note)) legNotes.add(note);
          },
        );
        return (dub: dub, play: play);
      }),
    );

    for (final entry in results) {
      final play = entry.play;
      if (play == null) continue;
      _appendLinks(
        data: play.data,
        playerDomain: defaultH5WebHost,
        serverLabel: entry.dub.label,
        out: links,
        seen: seen,
        headersOverride: h5CdnHeaders(sid: entry.dub.sid, dp: entry.dub.dp),
      );
      if (captionTarget == null) {
        final downloads = play.data['downloads'];
        final first = downloads is List &&
                downloads.isNotEmpty &&
                downloads.first is Map
            ? downloads.first as Map<String, dynamic>
            : null;
        final streamId = first?['id']?.toString().trim() ?? '';
        final format = (first?['format']?.toString().trim() ?? '').isNotEmpty
            ? first!['format'].toString().trim()
            : 'MP4';
        if (streamId.isNotEmpty) {
          captionTarget = (
            sid: entry.dub.sid,
            dp: entry.dub.dp,
            streamId: streamId,
            format: format,
          );
        }
      }
    }

    final legSummary = legNotes.isNotEmpty ? ' (${legNotes.join(' ')})' : '';
    if (links.isEmpty) {
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: '${_lastDiag ?? 'h5-dl empty'}$legSummary'.trim(),
      );
    }

    final subtitles = captionTarget != null
        ? await _fetchH5Captions(
            sid: captionTarget.sid,
            dp: captionTarget.dp,
            streamId: captionTarget.streamId,
            format: captionTarget.format,
            client: client,
          )
        : const <RegularSubtitleLinks>[];

    final maxH = _maxHeight(links);
    final dubCount = links
        .map((l) => (l.server ?? '').trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .length;
    return ProviderLoadResult(
      success: true,
      videoLinks: links,
      subtitleLinks: subtitles,
      diagnostic: 'backend=h5-dl max=${maxH}p dubs=$dubCount$legSummary',
    );
  }

  /// Play v2 fallback playback entry point for resolved dub targets.
  static Future<ProviderLoadResult> playDubs({
    required List<({String label, String lanCode, String sid, String dp, bool isOriginal})> dubs,
    required bool isTv,
    int seasonNumber = 0,
    int episodeNumber = 0,
    int? runtimeMinutes,
    String? identity,
    List<String>? hostsOverride,
    http.Client? client,
  }) async {
    _lastDiag = null;
    if (dubs.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: 'Kanchipuram: empty dubs',
      );
    }
    await wipeLegacySignInPrefs();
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
          runtimeMinutes: runtimeMinutes,
          identity: identity,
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
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: 'Kanchipuram: ${_lastDiag ?? 'play-v2 empty-streams'}',
      );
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
            identity: identity,
            client: client,
          )
        : const <RegularSubtitleLinks>[];

    final maxH = _maxHeight(links);
    final dubCount =
        links.map((l) => (l.server ?? '').trim()).where((s) => s.isNotEmpty).toSet().length;
    return ProviderLoadResult(
      success: true,
      videoLinks: links,
      subtitleLinks: subtitles,
      diagnostic: 'Kanchipuram: backend=play-v2 max=${maxH}p dubs=$dubCount',
    );
  }

  /// Discovers player domain FIRST, searches across identities in order
  /// (player host → `movieboxonline.net` → configured identities) retrying the
  /// next identity on strict-match miss, enriches dubs via `/detail`, and plays
  /// via shared [playDubs]. Does NOT run the net78 resolve fallback.
  /// Shared by [_load] and Nalanda step (b2) (Beta 160 Fixes 3–4).
  static Future<({bool matched, ProviderLoadResult? result})> searchAndPlay({
    required String title,
    required bool isTv,
    String? originalTitle,
    List<String> alternativeTitles = const <String>[],
    int seasonNumber = 0,
    int episodeNumber = 0,
    int? releaseYear,
    int? runtimeMinutes,
    List<String>? hostsOverride,
    bool skipH5 = false,
    http.Client? client,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return (matched: false, result: null);
    final hosts = hostsOverride != null && hostsOverride.isNotEmpty
        ? hostsOverride
        : _apiHosts;
    final apiHost = hosts.first;
    final variants = buildTitleVariants(
      title: cleanTitle,
      originalTitle: originalTitle,
      alternativeTitles: alternativeTitles,
    );

    final playerDomain = await discoverPlayerDomain(apiHost, client: client);
    final identities = buildIdentityOrder(playerDomain);

    ({String host, List<Map<String, dynamic>> items})? searchHit;
    String? matchedIdentity;
    List<Map<String, dynamic>> matchedSubjects = const [];

    for (final identity in identities) {
      for (final variant in variants) {
        final res = await _search(
          keyword: variant,
          hosts: hosts,
          playerDomain: playerDomain,
          identity: identity,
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
          matchedIdentity = identity;
          matchedSubjects = matches;
          break;
        }
      }
      if (matchedSubjects.isNotEmpty) break;
    }

    if (matchedSubjects.isEmpty || searchHit == null || matchedIdentity == null) {
      ProviderDiag.log(
        provider: 'Kanchipuram',
        step: 'search',
        host: apiHost,
        errorClass: 'noSource',
        detail: 'reason=no-match identities=${identities.join(',')}',
      );
      _lastDiag ??= 'search miss';
      return (matched: false, result: null);
    }

    final primary = matchedSubjects.first;
    final matchSid = primary['subjectId']?.toString().trim() ?? '';
    final matchDp = primary['detailPath']?.toString().trim() ?? '';
    if (matchSid.isEmpty || matchDp.isEmpty) {
      return (matched: false, result: null);
    }

    // Detail enriches dubs but never gates play (Premalu detail 404s).
    final detailFutures = await Future.wait(<Future<Map<String, dynamic>?>>[
      _fetchH5Detail(
        sid: matchSid,
        client: client,
      ).then((r) => r.data),
      _fetchDetail(
        detailPath: matchDp,
        apiHost: searchHit.host,
        playerDomain: playerDomain,
        identity: matchedIdentity,
        client: client,
      ),
    ]);
    final h5Detail = detailFutures[0];
    final v2Detail = detailFutures[1];
    final h5Subject = h5Detail?['subject'];
    final v2Subject = v2Detail?['subject'];
    final detailDubs = h5Subject is Map<String, dynamic> &&
            parseDubs(h5Subject['dubs']).isNotEmpty
        ? parseDubs(h5Subject['dubs'])
        : (v2Subject is Map<String, dynamic>
            ? parseDubs(v2Subject['dubs'])
            : const <({String label, String lanCode, String sid, String dp, bool isOriginal})>[]);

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
    if (!skipH5) {
      final h5Played = await playDubsH5(
        dubs: targets,
        isTv: isTv,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        runtimeMinutes: runtimeMinutes,
        client: client,
      );
      if (h5Played.success) {
        return (matched: true, result: h5Played);
      }
    }
    final played = await playDubs(
      dubs: targets,
      isTv: isTv,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      runtimeMinutes: runtimeMinutes,
      identity: matchedIdentity,
      hostsOverride: <String>[searchHit.host],
      client: client,
    );
    return (matched: true, result: played);
  }

  static Future<({
    List<({String label, String lanCode, String sid, String dp, bool isOriginal})>
        extraDubs,
    String enrichLabel,
  })> _enrichStandaloneTargets({
    required String cleanTitle,
    required bool isTv,
    required int? releaseYear,
    required String matchSid,
    required String apiHost,
    String? resolveHostOverride,
    http.Client? client,
  }) async {
    var anchorRejected = false;
    try {
      final resolved = await resolveAoneroomDubs(
        title: cleanTitle,
        isTv: isTv,
        releaseYear: releaseYear,
        resolveHostOverride: resolveHostOverride,
        client: client,
      );
      if (resolved.isNotEmpty) {
        final hasAnchor = resolved.any((r) => r.sid == matchSid);
        if (hasAnchor) {
          return (extraDubs: resolved, enrichLabel: 'resolve');
        }
        anchorRejected = true;
      }
    } catch (_) {}

    final normTarget = _normalizeTitle(cleanTitle);
    final cacheKey =
        '${isTv ? 'tv' : 'mv'}|$normTarget|${releaseYear ?? 0}|$matchSid';
    final cached = _standaloneLangSearchCache[cacheKey];
    if (cached != null) {
      return (
        extraDubs: cached,
        enrichLabel: cached.isNotEmpty
            ? 'langsearch'
            : (anchorRejected ? 'reject-no-anchor' : 'search'),
      );
    }

    const searchLangs = <String>[
      'Hindi',
      'Tamil',
      'Telugu',
      'Malayalam',
      'Kannada',
    ];
    final expectedType = isTv ? 2 : 1;
    final found = <({
      String label,
      String lanCode,
      String sid,
      String dp,
      bool isOriginal,
    })>[];
    final seenSids = <String>{matchSid};
    final searchHeaders = <String, String>{
      ..._h5Headers,
      'Content-Type': 'application/json',
    };

    final futures = searchLangs.map(
      (lang) => _withAoneroomSlot(() async {
        final uri = Uri.parse('$apiHost/wefeed-h5api-bff/subject/search');
        final body = jsonEncode(<String, dynamic>{
          'keyword': '$cleanTitle $lang',
          'page': 1,
          'perPage': 12,
          'subjectType': expectedType,
        });
        final res = await _sendWith429Retry(
          () => client != null
              ? client.post(uri, headers: searchHeaders, body: body)
              : http.post(uri, headers: searchHeaders, body: body),
          step: 'h5_langsearch_$lang',
          host: apiHost,
        );
        if (res == null || res.statusCode != 200) return null;
        try {
          final decoded = jsonDecode(utf8.decode(res.bodyBytes));
          final data = decoded is Map<String, dynamic> ? decoded['data'] : null;
          final items = data is Map<String, dynamic> ? data['items'] : null;
          if (items is! List) return null;
          for (final item in items.whereType<Map<String, dynamic>>()) {
            final st = (item['subjectType'] as num?)?.toInt();
            if (st == 6) continue;
            if (st != null && st != expectedType) continue;
            final rawTitle = item['title']?.toString() ?? '';
            final stripped = stripSuffixTags(rawTitle);
            if (stripped.dubLanguage != lang) continue;
            if (_normalizeTitle(rawTitle) != normTarget) continue;

            final releaseDate = item['releaseDate']?.toString() ?? '';
            final year = releaseDate.length >= 4
                ? int.tryParse(releaseDate.substring(0, 4))
                : null;
            if (releaseYear != null && year != null) {
              if ((year - releaseYear).abs() > 1) continue;
            }

            final sid = item['subjectId']?.toString().trim() ?? '';
            final dp = item['detailPath']?.toString().trim() ?? '';
            if (sid.isEmpty || dp.isEmpty) continue;
            final code = _lanNames.entries
                    .where((e) => e.value == lang)
                    .map((e) => e.key)
                    .firstOrNull ??
                '';
            return (
              label: lang,
              lanCode: code,
              sid: sid,
              dp: dp,
              isOriginal: false,
            );
          }
        } catch (_) {}
        return null;
      }),
    );

    final results = await Future.wait(futures);
    for (final item in results) {
      if (item != null && seenSids.add(item.sid)) {
        found.add(item);
      }
    }
    _standaloneLangSearchCache[cacheKey] = found;
    return (
      extraDubs: found,
      enrichLabel: found.isNotEmpty
          ? 'langsearch'
          : (anchorRejected ? 'reject-no-anchor' : 'search'),
    );
  }

  /// Standalone H5 search-by-title → H5 detail (subjectId only) → H5 play/download.
  /// Completely independent of Play v2 get-domain / home / JWT identity flow.
  static Future<({bool matched, ProviderLoadResult? result, String legDiag})>
      _searchH5AndPlay({
    required String title,
    required bool isTv,
    String? originalTitle,
    List<String> alternativeTitles = const <String>[],
    int seasonNumber = 0,
    int episodeNumber = 0,
    int? releaseYear,
    int? runtimeMinutes,
    List<String>? hostsOverride,
    String? resolveHostOverride,
    http.Client? client,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      return (matched: false, result: null, legDiag: 'h5_search=skip');
    }
    final hosts = hostsOverride != null && hostsOverride.isNotEmpty
        ? hostsOverride
        : _apiHosts;
    final apiHost = hosts.first;
    final variants = buildTitleVariants(
      title: cleanTitle,
      originalTitle: originalTitle,
      alternativeTitles: alternativeTitles,
    );

    List<Map<String, dynamic>> matchedSubjects = const [];
    var lastSearchStatus = 'none';
    for (final variant in variants) {
      final uri = Uri.parse('$apiHost/wefeed-h5api-bff/subject/search');
      final body = jsonEncode(<String, dynamic>{
        'keyword': variant,
        'page': 1,
        'perPage': 24,
        'subjectType': isTv ? 2 : 1,
      });
      final searchHeaders = <String, String>{
        ..._h5Headers,
        'Content-Type': 'application/json',
      };
      final res = await _sendWith429Retry(
        () => client != null
            ? client.post(uri, headers: searchHeaders, body: body)
            : http.post(uri, headers: searchHeaders, body: body),
        step: 'h5_search',
        host: apiHost,
      );
      if (res == null) {
        lastSearchStatus = 'err';
        continue;
      }
      lastSearchStatus = '${res.statusCode}';
      if (res.statusCode != 200) continue;
      try {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        final data = decoded is Map<String, dynamic> ? decoded['data'] : null;
        final items = data is Map<String, dynamic> ? data['items'] : null;
        if (items is List) {
          final parsed = items.whereType<Map<String, dynamic>>().toList();
          final matches = pickMatchingSubjects(
            parsed,
            title: variant,
            isTv: isTv,
            releaseYear: releaseYear,
          );
          if (matches.isNotEmpty) {
            matchedSubjects = matches;
            break;
          }
        }
      } catch (_) {}
    }

    if (matchedSubjects.isEmpty) {
      return (
        matched: false,
        result: null,
        legDiag: 'h5_search=$lastSearchStatus(no-match)',
      );
    }

    final primary = matchedSubjects.first;
    final matchSid = primary['subjectId']?.toString().trim() ?? '';
    final matchDp = primary['detailPath']?.toString().trim() ?? '';
    if (matchSid.isEmpty || matchDp.isEmpty) {
      return (
        matched: false,
        result: null,
        legDiag: 'h5_search=$lastSearchStatus(bad-item)',
      );
    }

    final targets = <({
      String label,
      String lanCode,
      String sid,
      String dp,
      bool isOriginal,
    })>[];
    final seenTargets = <String>{};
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

    final legPrefix = 'h5_search=$lastSearchStatus dp_src=search';
    final enrichFuture = targets.length < 2
        ? _enrichStandaloneTargets(
            cleanTitle: cleanTitle,
            isTv: isTv,
            releaseYear: releaseYear,
            matchSid: matchSid,
            apiHost: apiHost,
            resolveHostOverride: resolveHostOverride,
            client: client,
          )
        : null;
    final h5Played = await playDubsH5(
      dubs: targets,
      isTv: isTv,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      runtimeMinutes: runtimeMinutes,
      legPrefix: legPrefix,
      givenDpSource: 'search',
      enrichLabel: targets.length >= 2 ? 'search' : 'none',
      enrichFuture: enrichFuture,
      client: client,
    );
    return (
      matched: true,
      result: h5Played,
      legDiag: h5Played.diagnostic ?? legPrefix,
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
    int? runtimeMinutes,
    List<String>? hostsOverride,
    String? resolveHostOverride,
    http.Client? client,
  }) async {
    _lastDiag = null;
    if (!_enabled) {
      return const ProviderLoadResult(
        errorMessage: 'Kanchipuram is temporarily disabled',
        diagnostic: 'Kanchipuram: disabled',
      );
    }
    final cleanTitle = title?.trim() ?? '';
    if (cleanTitle.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: 'Kanchipuram: missing title',
      );
    }
    final budgetSw = Stopwatch()..start();
    await wipeLegacySignInPrefs();
    final hosts = hostsOverride != null && hostsOverride.isNotEmpty
        ? hostsOverride
        : _apiHosts;
    final variants = buildTitleVariants(
      title: cleanTitle,
      originalTitle: originalTitle,
      alternativeTitles: alternativeTitles,
    );
    final heads = <String>{
      if (extractTitleHead(cleanTitle) != null)
        _normalizeTitle(extractTitleHead(cleanTitle)!),
      if (originalTitle != null && extractTitleHead(originalTitle) != null)
        _normalizeTitle(extractTitleHead(originalTitle)!),
    };

    // 0. ONE web-play round: standalone H5 search → H5 play-first (detail only on 404/empty).
    final h5Standalone = await _searchH5AndPlay(
      title: cleanTitle,
      isTv: isTv,
      originalTitle: originalTitle,
      alternativeTitles: alternativeTitles,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      releaseYear: releaseYear,
      runtimeMinutes: runtimeMinutes,
      hostsOverride: hosts,
      resolveHostOverride: resolveHostOverride,
      client: client,
    );
    if (h5Standalone.matched &&
        h5Standalone.result != null &&
        h5Standalone.result!.success) {
      return h5Standalone.result!;
    }
    var webRoundRan = h5Standalone.matched;
    final h5Diag = (h5Standalone.legDiag.isNotEmpty
            ? h5Standalone.legDiag
            : (h5Standalone.result?.diagnostic ?? ''))
        .replaceFirst(RegExp(r'^Kanchipuram:\s*'), '')
        .trim();
    String mergeDiag(String baseDiag) {
      if (h5Diag.isEmpty) return baseDiag;
      if (baseDiag.contains(h5Diag)) return baseDiag;
      return '$baseDiag | h5_leg=[$h5Diag]';
    }

    if (budgetSw.elapsed >= _providerBudget) {
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: mergeDiag('Kanchipuram: budget=25s-exceeded'),
      );
    }

    // 1. Play v2 identity-ordered fallback (only if web round failed; never re-runs H5).
    final searched = await searchAndPlay(
      title: cleanTitle,
      isTv: isTv,
      originalTitle: originalTitle,
      alternativeTitles: alternativeTitles,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      releaseYear: releaseYear,
      runtimeMinutes: runtimeMinutes,
      hostsOverride: hosts,
      skipH5: webRoundRan,
      client: client,
    );
    if (searched.matched &&
        searched.result != null &&
        searched.result!.success) {
      final res = searched.result!;
      final baseDiag = res.diagnostic ?? 'Kanchipuram: backend=play-v2';
      return ProviderLoadResult(
        success: true,
        videoLinks: res.videoLinks,
        subtitleLinks: res.subtitleLinks,
        diagnostic: mergeDiag(
          webRoundRan ? '$baseDiag play_v2_fallback=yes' : baseDiag,
        ),
      );
    }
    final playV2Diag = (searched.result?.diagnostic ?? '')
        .replaceFirst(RegExp(r'^Kanchipuram:\s*'), '')
        .trim();

    if (budgetSw.elapsed >= _providerBudget) {
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: mergeDiag('Kanchipuram: budget=25s-exceeded | play_v2=[$playV2Diag]'),
      );
    }

    // 2. Search-miss fallback: NetMirror /api/aoneroom/resolve → guard + enrich → play.
    for (final variant in variants) {
      if (budgetSw.elapsed >= _providerBudget) break;
      var resolvedDubs = await resolveAoneroomDubs(
        title: variant,
        isTv: isTv,
        releaseYear: releaseYear,
        resolveHostOverride: resolveHostOverride,
        client: client,
      );
      if (resolvedDubs.isEmpty) continue;

      final isHeadVariant = heads.contains(_normalizeTitle(variant)) &&
          _normalizeTitle(variant) != _normalizeTitle(cleanTitle) &&
          (originalTitle == null ||
              _normalizeTitle(variant) != _normalizeTitle(originalTitle));
      Map<String, dynamic>? detail;
      if (isHeadVariant || resolvedDubs.length <= 1) {
        detail = await fetchDetailPublic(
          detailPath: resolvedDubs.first.dp,
          hostsOverride: hosts,
          client: client,
        );
      }
      if (isHeadVariant) {
        if (detail == null ||
            !verifyHeadMatch(
              detail: detail,
              fullTitle: cleanTitle,
              head: variant,
              releaseYear: releaseYear,
              runtimeMinutes: runtimeMinutes,
            )) {
          ProviderDiag.log(
            provider: 'Kanchipuram',
            step: 'resolve_head_guard',
            host: resolveHostOverride ?? _resolveHost,
            errorClass: 'mismatch',
            detail: detail == null ? 'reason=detail-fail' : 'reason=guard-reject',
          );
          continue;
        }
      }
      if (resolvedDubs.length <= 1 && detail != null) {
        final subject = detail['subject'] is Map<String, dynamic>
            ? detail['subject'] as Map<String, dynamic>
            : detail;
        final rawDetailDubs = subject['dubs'];
        if (rawDetailDubs is List) {
          final enriched = cleanAndDedupeDubs(
            rawDetailDubs.whereType<Map<String, dynamic>>().toList(),
          );
          if (enriched.isNotEmpty) {
            resolvedDubs = enriched;
          }
        }
      }

      ProviderLoadResult played;
      var backend = 'h5';
      if (!webRoundRan) {
        webRoundRan = true;
        played = await playDubsH5(
          dubs: resolvedDubs,
          isTv: isTv,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          runtimeMinutes: runtimeMinutes,
          client: client,
        );
      } else {
        played = const ProviderLoadResult(
          errorMessage: _genericError,
          diagnostic: 'Kanchipuram: web-round-already-failed',
        );
      }
      if (!played.success && budgetSw.elapsed < _providerBudget) {
        played = await playDubs(
          dubs: resolvedDubs,
          isTv: isTv,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          runtimeMinutes: runtimeMinutes,
          hostsOverride: hosts,
          client: client,
        );
        backend = 'play-v2';
      }
      final stepLabel = isHeadVariant ? 'resolve head ok' : 'resolve ok';
      if (played.success) {
        final maxH = _maxHeight(played.videoLinks ?? const <RegularVideoLinks>[]);
        return ProviderLoadResult(
          success: true,
          videoLinks: played.videoLinks,
          subtitleLinks: played.subtitleLinks,
          diagnostic: mergeDiag(
            'Kanchipuram: $stepLabel backend=$backend max=${maxH}p dubs=${resolvedDubs.length}'
            '${backend == 'play-v2' ? ' play_v2_fallback=yes' : ''}',
          ),
        );
      }
      final baseFail =
          played.diagnostic ?? 'Kanchipuram: ${_lastDiag ?? 'play-v2 fail'}';
      final withPlayV2 = playV2Diag.isNotEmpty && !baseFail.contains(playV2Diag)
          ? '$baseFail | play_v2=[$playV2Diag]'
          : baseFail;
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: mergeDiag(withPlayV2),
      );
    }

    ProviderDiag.log(
      provider: 'Kanchipuram',
      step: 'resolve_fallback',
      host: resolveHostOverride ?? _resolveHost,
      errorClass: 'noSource',
      detail: 'reason=miss',
    );
    final missBase = playV2Diag.isNotEmpty
        ? 'Kanchipuram: ${_lastDiag ?? 'resolve miss'} | play_v2=[$playV2Diag]'
        : 'Kanchipuram: ${_lastDiag ?? 'resolve miss'}';
    return ProviderLoadResult(
      errorMessage: _genericError,
      diagnostic: mergeDiag(missBase),
    );
  }

  static Future<ProviderLoadResult> loadMovie({
    required int tmdbId,
    String? title,
    String? originalTitle,
    List<String> alternativeTitles = const <String>[],
    int? releaseYear,
    int? runtimeMinutes,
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
        runtimeMinutes: runtimeMinutes,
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
    int? runtimeMinutes,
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
        runtimeMinutes: runtimeMinutes,
        hostsOverride: hostsOverride,
        resolveHostOverride: resolveHostOverride,
        client: client,
      );
}
