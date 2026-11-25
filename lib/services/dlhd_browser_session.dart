import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'live_tv_journey_log.dart';

/// Navigates the headless browser to [url]. Injected so tests can stand in
/// a fake browser; the Live TV screens wire it to their WebView.
typedef DlhdBrowserLoad = Future<void> Function(String url);

/// Reads the DLHD page ticket (`window.TICKET`) from the loaded embed page,
/// or null when the page has not solved its challenge yet. Injected so
/// tests can stand in a fake browser; the Live TV screens wire it to
/// their WebView.
typedef DlhdBrowserReadTicket = Future<String?> Function();

/// Reads the DLHD embed page's loader constants (SRC/EDGE/CHANNEL) from
/// the loaded embed page, as a small JSON object
/// `{"src": ..., "edge": ..., "channel": ...}`, or null when the page has
/// not loaded them yet. Injected so tests can stand in a fake browser;
/// the Live TV screens wire it to their WebView.
///
/// Beta103: the read is a ~150-byte JSON, never the page's ~658 KB
/// `outerHTML`. The constants sit in the last ~1,050 bytes of that
/// document (offsets 99.8–99.9%), and the giant outerHTML return never
/// came back usable across the JS-evaluation bridge — beta102 polled it
/// for its full 10 s on every channel and the fast path died
/// `embed-html-timeout` 5/5 without ever reaching the token step. His
/// bridge reads the same three constants from the page (never a giant
/// outerHTML read); this mirrors that.
typedef DlhdBrowserReadLoaderConfig = Future<String?> Function();

/// What [DlhdTicketSource.readLoaderConfig] found in the browser: the
/// validated loader config, or null when the page never yielded one.
/// [sawInvalidConfig] is true when the bridge did return the constants
/// but they failed validation (wrong origin, non-HTTP source, empty
/// channel) — the caller names that `no-loader-config` instead of a
/// timeout, so the next log distinguishes "page gave bad constants"
/// from "page gave nothing".
typedef DlhdLoaderConfigRead = ({
  DlhdLoaderConfig? config,
  bool sawInvalidConfig,
});

/// The loader configuration the DLHD embed page carries in its own HTML:
/// the playlist source, the edge origin, and the channel slug. The page's
/// own loader reads exactly these three constants (plus the page ticket)
/// to fetch its playlist token. There is no loader element in the DOM.
///
/// Beta102: the fast path gates on these constants, never on a
/// `.LiveLoader` div — that name is the page's JavaScript playlist
/// loader class, not a DOM element, so beta99–101 waited for a div the
/// page never renders and the fast path gave up on every channel.
class DlhdLoaderConfig {
  const DlhdLoaderConfig({
    required this.source,
    required this.edge,
    required this.channel,
  });

  final Uri source;
  final Uri edge;
  final String channel;
}

/// Parses the loader configuration out of embed HTML, or null when the
/// constants are absent or invalid. Shared by the playback proxy (which
/// builds the loader from HTML fetched over plain HTTP on the fallback
/// path) and the tests.
DlhdLoaderConfig? parseDlhdLoaderConfig(String html) {
  String? constant(String name) => RegExp(
        'const\\s+$name\\s*=\\s*[\'"]([^\'"]+)[\'"]',
      ).firstMatch(html)?.group(1);
  return _validateLoaderConfig(
    constant('SRC'),
    constant('EDGE'),
    constant('CHANNEL'),
  );
}

/// Parses the loader configuration out of the bridge's small JSON
/// (`{"src": ..., "edge": ..., "channel": ...}`), or null when the JSON
/// is malformed or the values fail the same validation as the HTML
/// constants. Shared by the browser session (which polls the live page
/// for the constants) and the tests.
DlhdLoaderConfig? parseDlhdLoaderConfigJson(String json) {
  try {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic>) return null;
    final source = decoded['src'];
    final edge = decoded['edge'];
    final channel = decoded['channel'];
    if (source is! String || edge is! String || channel is! String) {
      return null;
    }
    return _validateLoaderConfig(source, edge, channel);
  } catch (_) {
    return null;
  }
}

/// The shared loader-config rules: an http(s) source and edge on the
/// same origin, and a non-empty channel slug.
DlhdLoaderConfig? _validateLoaderConfig(
  String? sourceValue,
  String? edgeValue,
  String? channel,
) {
  final source = Uri.tryParse(sourceValue ?? '');
  final edge = Uri.tryParse(edgeValue ?? '');
  if (source == null ||
      !source.hasAuthority ||
      !const ['http', 'https'].contains(source.scheme) ||
      edge == null ||
      !edge.hasAuthority ||
      !const ['http', 'https'].contains(edge.scheme) ||
      edge.origin != source.origin ||
      channel == null ||
      channel.isEmpty) {
    return null;
  }
  return DlhdLoaderConfig(source: source, edge: edge, channel: channel);
}

/// Whether embed HTML carries a usable loader configuration.
bool dlhdEmbedHtmlHasLoaderConfig(String html) =>
    parseDlhdLoaderConfig(html) != null;

/// A DLHD page ticket: the string the embed page's own challenge produces
/// and the edge accepts alongside a playlist-token request.
///
/// The ticket is treated as valid while its leading epoch is more than
/// 120 s in the future. A ticket with no leading epoch (the page's
/// format changed) is trusted for 120 s from capture instead of being
/// thrown away — a stale ticket fails the same way a missing one does,
/// through the token 403 path, so trusting it briefly costs nothing.
class DlhdTicket {
  const DlhdTicket._({
    required this.value,
    required this.capturedAt,
    required this.expiresAt,
  });

  static DlhdTicket? tryParse(String raw, {DateTime? now}) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final captured = now ?? DateTime.now();
    final epochMatch = RegExp(r'^(\d{10})').firstMatch(value);
    final expiresAt = epochMatch == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            int.parse(epochMatch.group(1)!) * 1000,
            isUtc: true,
          );
    return DlhdTicket._(
      value: value,
      capturedAt: captured,
      expiresAt: expiresAt,
    );
  }

  final String value;
  final DateTime capturedAt;

  /// The ticket's own expiry, when its leading epoch parses.
  final DateTime? expiresAt;

  static const _validityMargin = Duration(seconds: 120);

  bool get isValid => isValidAt(DateTime.now());

  bool isValidAt(DateTime now) {
    final expiry = expiresAt;
    if (expiry != null) {
      return expiry.isAfter(now.add(_validityMargin));
    }
    return now.isBefore(capturedAt.add(_validityMargin));
  }

  /// Valid now, but close enough to expiry that a background refresh is
  /// worth doing while the viewer is idle.
  bool get needsRefresh => needsRefreshAt(DateTime.now());

  bool needsRefreshAt(DateTime now) {
    if (!isValidAt(now)) return true;
    final expiry = expiresAt;
    if (expiry != null) {
      return expiry.difference(now) < const Duration(minutes: 5);
    }
    return now.difference(capturedAt) > const Duration(seconds: 60);
  }
}

/// The ticket source the DLHD resolve path and the playback proxy ask for
/// a page ticket from. Implemented by [DlhdBrowserSession]; fakes stand in
/// during tests.
abstract interface class DlhdTicketSource {
  /// Loads [embedUrl] in the headless browser and waits for the page to
  /// solve its challenge. True when a valid ticket is cached afterwards.
  /// A valid cached ticket makes this a no-op — the ticket is session-wide,
  /// not per channel.
  Future<bool> warmUp(String embedUrl);

  /// A valid cached ticket, or one solved on demand when [embedUrl] is
  /// known from an earlier warm-up. Null when no browser is attached or
  /// the challenge did not solve in time — the caller falls back to the
  /// HTTP watch-page walk.
  Future<String?> ticket({bool refresh = false});

  /// Drops the cached ticket, so the next [ticket] call solves a fresh
  /// one. The token 403 path calls this before retrying.
  void invalidateTicket();

  /// The embed page's loader constants (SRC/EDGE/CHANNEL), read from
  /// the attached browser as a small JSON. The config is null when no
  /// browser is attached, the page never yields usable constants, or
  /// the read fails — the caller then falls back to the HTTP watch-page
  /// walk. [DlhdLoaderConfigRead.sawInvalidConfig] is true when the
  /// bridge did return constants but they failed validation, so the
  /// caller can name that instead of a timeout. The embed page is
  /// loaded first when the browser is showing another channel's embed
  /// (a warm ticket alone does not reload it), so the returned config
  /// always belongs to [embedUrl].
  Future<DlhdLoaderConfigRead> readLoaderConfig(String embedUrl);
}

/// The headless-browser half of the DLHD resolve path.
///
/// One browser session per Live TV visit: it loads an embed page once, lets
/// the page solve its own challenge, and caches the resulting ticket for
/// every channel after that. The ticket and the loader constants are the
/// only things the browser produces — the playlist token and the playlist
/// are still fetched from Dart (see [DlhdPlaybackProxy]), on the same
/// device IP the ticket was issued for.
///
/// The browser engine is injected ([DlhdBrowserLoad]/[DlhdBrowserReadTicket])
/// so tests can stand in a fake browser; the Live TV screens attach their
/// WebView through [attachBrowser]. With no browser attached the session
/// reports no ticket and every resolve falls back to the HTTP walk.
///
/// Lifecycle: warmed when the Live TV screen opens, kept fresh on an idle
/// interval while the viewer browses, torn down when the screen is left
/// (a warm headless WebView costs memory and battery while it lives).
class DlhdBrowserSession extends ChangeNotifier implements DlhdTicketSource {
  DlhdBrowserSession({
    DlhdBrowserLoad? load,
    DlhdBrowserReadTicket? readTicket,
    DlhdBrowserReadLoaderConfig? readLoaderConfig,
    bool Function()? isCancelled,
    this.warmUpTimeout = const Duration(seconds: 30),
    this.pollInterval = const Duration(seconds: 1),
    this.embedConfigTimeout = const Duration(seconds: 10),
    this.embedConfigPollInterval = const Duration(milliseconds: 500),
    DateTime Function()? now,
  })  : _load = load,
        _readTicket = readTicket,
        _readLoaderConfig = readLoaderConfig,
        _isCancelled = isCancelled,
        _now = now ?? DateTime.now;

  static const _idleRefreshInterval = Duration(seconds: 180);
  static const _idleThreshold = Duration(seconds: 150);

  final Duration warmUpTimeout;
  final Duration pollInterval;

  /// How long [readLoaderConfig] waits for the embed page's loader
  /// constants to appear, and how often it re-reads them while waiting.
  /// Bounded well inside the fast path's 30s cap.
  final Duration embedConfigTimeout;
  final Duration embedConfigPollInterval;

  /// The clock, injectable so tests can move time without waiting for it.
  final DateTime Function() _now;

  DlhdBrowserLoad? _load;
  DlhdBrowserReadTicket? _readTicket;
  DlhdBrowserReadLoaderConfig? _readLoaderConfig;
  final bool Function()? _isCancelled;

  DlhdTicket? _ticket;

  /// The ticket currently cached, if any — for tests and diagnostics.
  DlhdTicket? get currentTicket => _ticket;

  bool get hasWarmTicket => _ticket?.isValidAt(_now()) ?? false;

  String? _embedUrl;

  /// The embed URL the browser last loaded. A warm ticket does not reload
  /// the page, so the browser can be showing another channel's embed —
  /// [readLoaderConfig] loads the requested one first when this differs.
  String? _loadedUrl;
  Future<bool>? _warmUpFlight;
  DateTime? _lastActivity;
  Timer? _idleTimer;
  bool _disposed = false;

  bool get hasBrowser => _load != null && _readTicket != null;

  /// Attaches (or replaces) the browser engine, once the Live TV screen's
  /// WebView exists. A warm-up already in flight keeps its engine; the
  /// next one uses the new one.
  void attachBrowser({
    required DlhdBrowserLoad load,
    required DlhdBrowserReadTicket readTicket,
    DlhdBrowserReadLoaderConfig? readLoaderConfig,
  }) {
    _load = load;
    _readTicket = readTicket;
    _readLoaderConfig = readLoaderConfig;
  }

  /// Records a ticket the page's own bridge reported (via the WebView's
  /// JavaScript channel). A valid ticket is cached exactly like one the
  /// poll loop found; anything else is ignored.
  void reportTicket(String raw) {
    if (_disposed) return;
    final ticket = DlhdTicket.tryParse(raw, now: _now());
    if (ticket == null || !ticket.isValidAt(_now())) return;
    _ticket = ticket;
    _lastActivity = _now();
    _startIdleTimer();
    notifyListeners();
  }

  void noteActivity() {
    _lastActivity = _now();
  }

  @override
  Future<bool> warmUp(String embedUrl) async {
    if (_disposed) return false;
    if (_ticket?.isValidAt(_now()) ?? false) return true;
    final flight = _warmUpFlight;
    if (flight != null) return flight;
    _embedUrl = embedUrl;
    final started = _solve(embedUrl);
    _warmUpFlight = started;
    try {
      return await started;
    } finally {
      if (identical(_warmUpFlight, started)) _warmUpFlight = null;
    }
  }

  Future<bool> _solve(String embedUrl) async {
    final load = _load;
    final readTicket = _readTicket;
    if (_disposed || load == null || readTicket == null) {
      // No browser attached (Live TV never built its WebView, or the
      // session was torn down): every resolve falls back to the HTTP walk.
      logLiveTvJourney('browser warm-up: no browser attached');
      return false;
    }
    try {
      _loadedUrl = embedUrl;
      await load(embedUrl);
    } catch (_) {
      logLiveTvJourney('browser warm-up: embed load failed');
      return false;
    }
    final deadline = _now().add(warmUpTimeout);
    while (_now().isBefore(deadline)) {
      if (_disposed || (_isCancelled?.call() ?? false)) return false;
      String? raw;
      try {
        raw = await readTicket();
      } catch (_) {
        raw = null;
      }
      if (raw != null) {
        final ticket = DlhdTicket.tryParse(raw, now: _now());
        if (ticket != null && ticket.isValidAt(_now())) {
          _ticket = ticket;
          _lastActivity = _now();
          _startIdleTimer();
          notifyListeners();
          logLiveTvJourney('browser warm-up: ticket captured');
          return true;
        }
      }
      await Future.delayed(pollInterval);
    }
    logLiveTvJourney('browser warm-up: no ticket (timed out)');
    return false;
  }

  @override
  Future<String?> ticket({bool refresh = false}) async {
    if (_disposed) return null;
    if (refresh) invalidateTicket();
    final cached = _ticket;
    if (cached != null && cached.isValidAt(_now())) {
      noteActivity();
      return cached.value;
    }
    final embedUrl = _embedUrl;
    if (embedUrl == null) return null;
    if (!await warmUp(embedUrl)) return null;
    final solved = _ticket;
    if (solved != null && solved.isValidAt(_now())) {
      noteActivity();
      return solved.value;
    }
    return null;
  }

  @override
  void invalidateTicket() {
    if (_ticket == null) return;
    _ticket = null;
    notifyListeners();
  }

  @override
  Future<DlhdLoaderConfigRead> readLoaderConfig(String embedUrl) async {
    const noConfig = (config: null, sawInvalidConfig: false);
    if (_disposed) return noConfig;
    final load = _load;
    final readConfig = _readLoaderConfig;
    if (load == null || readConfig == null) return noConfig;
    if (_loadedUrl != embedUrl) {
      // A warm ticket does not reload the page, so the browser may still
      // be showing another channel's embed — its loader constants would
      // name the wrong channel. Load this channel's embed first.
      _loadedUrl = embedUrl;
      try {
        await load(embedUrl);
      } catch (_) {
        return noConfig;
      }
    }
    // The loader constants are in the page's static HTML, so they are
    // there as soon as the page has loaded — poll the bridge's small
    // JSON read until they appear, so a read straight after the
    // navigation does not return pre-load emptiness. A config the bridge
    // returned but validation rejected is final (the page's script block
    // sets all three constants at once — they cannot become valid on a
    // later read), so it returns at once as `sawInvalidConfig` instead
    // of burning the whole timeout.
    //
    // Beta103: the read is a ~150-byte JSON of the three constants,
    // never `document.documentElement.outerHTML`. The constants sit in
    // the last ~1,050 bytes of a ~658 KB document, and the giant
    // outerHTML return never came back usable across the JS-evaluation
    // bridge — beta102 polled it for its full 10 s on every channel.
    final deadline = _now().add(embedConfigTimeout);
    var reads = 0;
    var nullReads = 0;
    var badReads = 0;
    var lastLength = 0;
    while (_now().isBefore(deadline)) {
      if (_disposed || (_isCancelled?.call() ?? false)) return noConfig;
      String? raw;
      try {
        raw = await readConfig();
      } catch (_) {
        raw = null;
      }
      reads++;
      if (raw == null || raw.isEmpty) {
        nullReads++;
      } else {
        lastLength = raw.length;
        final config = parseDlhdLoaderConfigJson(raw);
        if (config != null) {
          return (config: config, sawInvalidConfig: false);
        }
        // The bridge only ever returns the three constants as strings
        // (or nothing) — a decodable JSON object here means the page
        // gave constants that fail validation. That is final, not a
        // "not yet loaded" to keep polling on.
        if (_looksLikeLoaderConfigJson(raw)) {
          return (config: null, sawInvalidConfig: true);
        }
        badReads++;
      }
      await Future.delayed(embedConfigPollInterval);
    }
    // Logging gap closed (beta103): the beta102 log could not say
    // whether the read returned null, a truncated string, or HTML
    // without constants. Record the shape of what came back — counts
    // and the last length, never the content (it carries upstream URLs).
    logLiveTvJourney(
      'embed config read timed out: $reads reads, $nullReads null, '
      '$badReads non-empty but unusable, last length $lastLength',
    );
    return noConfig;
  }

  /// True when [raw] decodes to a JSON object — i.e. the bridge returned
  /// a loader-config-shaped answer (as opposed to transport noise), so a
  /// validation failure in it is a property of the page, not of the read.
  static bool _looksLikeLoaderConfigJson(String raw) {
    try {
      return jsonDecode(raw) is Map<String, dynamic>;
    } catch (_) {
      return false;
    }
  }

  void _startIdleTimer() {
    if (_idleTimer != null || _disposed) return;
    _idleTimer = Timer.periodic(_idleRefreshInterval, (_) {
      if (_disposed) return;
      final lastActivity = _lastActivity;
      if (lastActivity != null &&
          _now().difference(lastActivity) < _idleThreshold) {
        return;
      }
      final embedUrl = _embedUrl;
      if (embedUrl == null || _warmUpFlight != null) return;
      if (!(_ticket?.needsRefreshAt(_now()) ?? true)) return;
      unawaited(warmUp(embedUrl));
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _idleTimer?.cancel();
    _idleTimer = null;
    _warmUpFlight = null;
    _ticket = null;
    super.dispose();
  }
}
