import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/api_constants.dart';
import '../constants/app_constants.dart';
import '../functions/tmdb_request.dart';

/// Shared by both presentations and every TMDB entry point. A proxy route is
/// earned by an available network, two failed direct checks and a successful
/// TMDB response through the proxy.
class TmdbConnectivity extends ChangeNotifier {
  TmdbConnectivity({
    http.Client? client,
    Uri Function()? probeUri,
    DateTime Function()? now,
    Future<bool> Function()? hasNetwork,
    this.checkTimeout = const Duration(seconds: 4),
    this.requestTimeout = const Duration(seconds: 12),
  })  : _client = client,
        _probeUri = probeUri ??
            (() => Uri.parse(
                '$TMDB_API_BASE_URL/configuration?api_key=$TMDB_API_KEY')),
        _now = now ?? DateTime.now,
        _hasNetwork = hasNetwork ??
            (() async => (await Connectivity().checkConnectivity())
                .any((result) => result != ConnectivityResult.none));

  static TmdbConnectivity _instance = TmdbConnectivity();
  static TmdbConnectivity get instance => _instance;

  @visibleForTesting
  static set instance(TmdbConnectivity value) => _instance = value;

  /// App configuration can arrive while the initial route check is in flight.
  /// Read it at dispatch time rather than using a screen's captured URL.
  String Function()? proxyUrlSource;

  final http.Client? _client;
  final Uri Function() _probeUri;
  final DateTime Function() _now;
  final Future<bool> Function() _hasNetwork;
  bool? _networkAvailable;
  final Duration checkTimeout;
  final Duration requestTimeout;
  bool _proxyEnabled = false;
  bool _disabledForSession = false;
  bool _disposed = false;
  bool get proxyEnabled => _proxyEnabled;
  DateTime? _lastCheck;
  String? _checkedProxy;
  Uri? _checkedProbe;
  Future<void>? _checking;
  int _generation = 0;
  bool _reachable = false;
  int _checkRevision = 0;

  /// The last route a check concluded, persisted so a restart within the
  /// 5-minute healthy window reuses it instead of re-probing. Beta100:
  /// the in-memory cache died with the process, so every cold start
  /// re-paid the probe sequence before the first content request left.
  static const _persistedProxyKey = 'tmdb_last_route_proxy';
  static const _persistedCheckedAtKey = 'tmdb_last_route_checked_at';
  static const _persistedProxyUrlKey = 'tmdb_last_route_proxy_url';
  static const _persistedVerdictLifetime = Duration(minutes: 5);
  bool _seededFromPersistence = false;

  /// Seeds [_proxyEnabled] (and the check cache) from the persisted
  /// verdict, once. A stale verdict — older than the healthy window — is
  /// ignored and the route is re-probed. Safe to call before
  /// SharedPreferences is ready: no verdict then, and the request fires
  /// immediately on the direct route.
  void _seedFromPersistence() {
    if (_seededFromPersistence) return;
    _seededFromPersistence = true;
    try {
      final prefs = sharedPrefsSingleton;
      final checkedAt = prefs.getInt(_persistedCheckedAtKey);
      if (checkedAt == null) return;
      final checked = DateTime.fromMillisecondsSinceEpoch(checkedAt);
      if (_now().difference(checked) > _persistedVerdictLifetime) return;
      final proxied = prefs.getBool(_persistedProxyKey) ?? false;
      _checkedProxy = prefs.getString(_persistedProxyUrlKey);
      _checkedProbe = _probeUri();
      _lastCheck = checked;
      _reachable = true;
      _setProxy(proxied);
    } catch (_) {
      // No persisted verdict (or preferences not ready yet): the caller
      // sends on the direct route and the check runs as before.
    }
  }

  void _persistVerdict({required bool proxied, required String proxyUrl}) {
    try {
      final prefs = sharedPrefsSingleton;
      unawaited(Future.wait(<Future<void>>[
        prefs.setBool(_persistedProxyKey, proxied),
        prefs.setInt(_persistedCheckedAtKey, _now().millisecondsSinceEpoch),
        prefs.setString(_persistedProxyUrlKey, proxyUrl),
      ]));
    } catch (_) {}
  }

  void _clearPersistedVerdict() {
    try {
      final prefs = sharedPrefsSingleton;
      unawaited(Future.wait(<Future<void>>[
        prefs.remove(_persistedProxyKey),
        prefs.remove(_persistedCheckedAtKey),
        prefs.remove(_persistedProxyUrlKey),
      ]));
    } catch (_) {}
  }

  /// True once a route check has concluded — this launch, or a persisted
  /// verdict seeded from the last one. The first attempt then runs on a
  /// verified route with the full request timeout (see [get]).
  bool get hasCachedVerdict => _lastCheck != null;

  /// Losing the network also invalidates a check already in flight, so its
  /// earlier proxy response cannot enable a route after disconnection.
  void updateNetworkAvailability(bool available) {
    if (_disposed) return;
    _networkAvailable = available;
    _generation++;
    _lastCheck = null;
    if (!available) {
      _reachable = false;
      _setProxy(false);
      // The persisted verdict was for the old network; a restart must
      // re-probe instead of reusing it.
      _clearPersistedVerdict();
    }
  }

  Future<bool> _hasUsableNetwork() async {
    if (_networkAvailable == false) return false;
    try {
      return await _hasNetwork().timeout(checkTimeout);
    } catch (_) {
      // Unknown network state must never authorize paid proxy usage.
      return false;
    }
  }

  void disableForSession() {
    _disabledForSession = true;
    _generation++;
    _setProxy(false);
    // The user turned the proxy off for this session; a restart must
    // re-probe instead of seeding the old proxy-on verdict.
    _clearPersistedVerdict();
  }

  void _setProxy(bool enabled) {
    if (_disposed || enabled == _proxyEnabled) return;
    _proxyEnabled = enabled;
    notifyListeners();
  }

  /// Startup, resume, reconnection and request failures share one check. Failed
  /// checks cool down for 30 seconds; healthy routes are rechecked after 5 min.
  Future<void> check(String proxyUrl, {bool networkChanged = false}) async {
    if (_disposed || _disabledForSession) return;
    _seedFromPersistence();
    proxyUrl = proxyUrlSource?.call() ?? proxyUrl;
    if (networkChanged) {
      _generation++;
      _lastCheck = null;
    }
    final pending = _checking;
    if (pending != null) {
      await pending;
      await check(proxyUrl);
      return;
    }
    final age = _lastCheck == null ? null : _now().difference(_lastCheck!);
    final lifetime =
        _reachable ? const Duration(minutes: 5) : const Duration(seconds: 30);
    if (_checkedProxy == proxyUrl &&
        _checkedProbe == _probeUri() &&
        age != null &&
        age < lifetime) {
      return;
    }

    final generation = _generation;
    final future = _check(proxyUrl, generation);
    _checking = future;
    try {
      await future;
    } finally {
      _checking = null;
    }
  }

  Future<void> _check(String proxyUrl, int generation) async {
    final direct = _probeUri();
    var reachable = false;
    var useProxy = false;
    if (await _hasUsableNetwork()) {
      reachable = await _probe(direct);
      if (!reachable &&
          !_disabledForSession &&
          _validProxy(proxyUrl) &&
          await _hasUsableNetwork() &&
          generation == _generation) {
        final proxyWorks = await _probe(
            tmdbRequestUri(direct.toString(), true, proxyUrl),
            requireSuccess: true);
        if (proxyWorks &&
            !_disabledForSession &&
            generation == _generation &&
            await _hasUsableNetwork()) {
          // Option 1 (Nov 8, 2026): trust the backup proxy once it has
          // proved it works — no extra direct re-probe. That re-probe was
          // a wasted round trip on exactly the path a Jio user hits when
          // the direct road is blocked. If direct was only a transient
          // blip, the route is rechecked after the 5-minute healthy cache
          // ('active proxy periodically retries direct access' test).
          reachable = true;
          useProxy = true;
        }
      }
    }
    if (_disposed || generation != _generation || _disabledForSession) return;
    _checkRevision++;
    _reachable = reachable;
    _checkedProxy = proxyUrl;
    _checkedProbe = direct;
    _lastCheck = _now();
    _setProxy(useProxy);
    if (reachable) {
      _persistVerdict(proxied: useProxy, proxyUrl: proxyUrl);
    } else {
      // No route works: a restart must not seed this as a verdict.
      _clearPersistedVerdict();
    }
  }

  bool _validProxy(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  Future<bool> _probe(Uri uri, {bool requireSuccess = false}) async {
    try {
      final response = await _send(uri, timeout: checkTimeout);
      final body = jsonDecode(response.body);
      // A TMDB error (bad key, missing record or rate limit) proves the host is
      // reachable too. An ISP's HTML block page does not.
      return body is Map<String, dynamic> &&
          ((response.statusCode == 200 && body['images'] is Map) ||
              (!requireSuccess &&
                  body['success'] == false &&
                  body['status_code'] is num));
    } catch (_) {
      return false;
    }
  }

  Future<http.Response> _send(Uri uri,
      {required Duration timeout, http.Client? client}) async {
    final sender = client ?? _client ?? http.Client();
    try {
      return await sender.get(uri).timeout(timeout);
    } finally {
      if (client == null && _client == null) sender.close();
    }
  }

  /// Automatically retry the interrupted request once after a route check.
  /// Never carry a caller's stale proxy flag across an automatic route change.
  Future<http.Response> get(String url, String proxyUrl,
      {http.Client? client, Duration? timeout}) {
    // The optimistic first attempt — no cached verdict yet — fails fast on
    // the check timeout, so a dead worker falls over to the backup proxy
    // in ~4s instead of hanging on the 12s request timeout. The retry, if
    // any, runs on a verified route with the full timeout. An explicit
    // caller timeout always wins.
    var firstAttempt = true;
    return route<http.Response>(
      proxyUrl,
      (proxied, proxyUrl) {
        final attemptTimeout = timeout ??
            (firstAttempt && !hasCachedVerdict
                ? checkTimeout
                : requestTimeout);
        firstAttempt = false;
        return _send(
            tmdbRequestUri(tmdbUrlWithAdultFlag(url), proxied, proxyUrl),
            client: client, timeout: attemptTimeout);
      },
      blocked: (response) => looksBlocked(response.statusCode, response.body),
      routeFailure: (error) =>
          error is IOException ||
          error is TimeoutException ||
          error is http.ClientException,
    );
  }

  /// [get] for any transport: [send] makes the request on the route it is
  /// given. A [blocked] result or a [routeFailure] error checks the route and
  /// sends once more when the route changed or TMDB is still reachable.
  Future<T> route<T>(
    String proxyUrl,
    Future<T> Function(bool proxied, String proxyUrl) send, {
    required bool Function(T result) blocked,
    required bool Function(Object error) routeFailure,
  }) async {
    _seedFromPersistence();
    proxyUrl = proxyUrlSource?.call() ?? proxyUrl;
    // Beta100: await the check before sending only when the proxy is
    // already known-on. While the startup check is still in flight — or
    // no verdict exists yet — the request fires immediately on the
    // last-known route (default direct to the worker) instead of parking
    // behind the probe sequence, and the failure path below re-checks and
    // retries once when that route turns out wrong.
    if (_proxyEnabled) {
      await check(proxyUrl);
      // Config can arrive while the check runs; send on the fresh URL.
      proxyUrl = proxyUrlSource?.call() ?? proxyUrl;
    }
    final proxied = _proxyEnabled;
    final checkRevision = _checkRevision;
    late T response;
    Object? failure;
    StackTrace? failureStack;
    try {
      response = await send(proxied, proxyUrl);
      if (!blocked(response)) return response;
    } catch (error, stack) {
      if (!routeFailure(error)) rethrow;
      failure = error;
      failureStack = stack;
    }

    // A user switching the proxy off wins over checks already in flight.
    if (!_disabledForSession) {
      // Don't fan out fresh probes for concurrent failures or repeated offline
      // requests. A healthy route's first failure invalidates its cached check.
      if (_reachable && _checking == null && checkRevision == _checkRevision) {
        _lastCheck = null;
      }
      await check(proxyUrl);
      proxyUrl = proxyUrlSource?.call() ?? proxyUrl;
      if (_proxyEnabled != proxied || _reachable) {
        return send(_proxyEnabled, proxyUrl);
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
    return response;
  }

  /// [body] is the raw text, or JSON a transport such as Dio already decoded.
  static bool looksBlocked(int statusCode, Object? body) {
    // Don't spend proxy traffic on ordinary API errors or server failures.
    if (statusCode == 429) return false;
    if (statusCode >= 500) {
      return body is String && body.trimLeft().startsWith('<');
    }
    if (body is String) {
      try {
        body = jsonDecode(body);
      } on FormatException {
        // A successful HTTP connection can still be a filtering/block page.
      }
    }
    if (body is Map &&
        (statusCode < 400 ||
            (body['success'] == false && body['status_code'] is num))) {
      return false;
    }
    return statusCode < 400 || statusCode == 403 || statusCode == 451;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
