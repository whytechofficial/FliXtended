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

/// Reads `document.readyState` from the loaded embed page (`loading` /
/// `interactive` / `complete`), or null when the read fails. Injected so
/// tests can stand in a fake browser; the Live TV screens wire it to
/// their WebView.
///
/// Beta104: the constants poll is gated on the page actually being
/// loaded — beta103's poll returned the JSON-quoted empty string on
/// all 20 reads while a ticket was captured on the same controller
/// seconds earlier, so the ticket and the constants were never on the
/// same document (or the document changed between them). Polling
/// constants on a page that has not finished loading burns the timeout
/// on pre-load emptiness. Null when no reader is attached — the gate is
/// then skipped and the constants poll runs as it did in beta103.
typedef DlhdBrowserReadReadyState = Future<String?> Function();

/// The WebView's current URL, or null when it cannot be read. Only the
/// host + path ever reach the journey log (see [_sanitizePageUrl]) — a
/// page URL must never carry a token into the log.
typedef DlhdBrowserCurrentUrl = Future<String?> Function();

/// Host + path only, never the query: a page URL must never carry a
/// token into the journey log.
String _sanitizePageUrl(String? url) {
  if (url == null || url.isEmpty) return 'unknown';
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasAuthority) return 'unknown';
  return '${uri.scheme}://${uri.host}${uri.path}';
}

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
    DlhdBrowserReadReadyState? readReadyState,
    DlhdBrowserCurrentUrl? currentUrl,
    bool Function()? isCancelled,
    this.warmUpTimeout = const Duration(seconds: 30),
    this.pollInterval = const Duration(seconds: 1),
    this.embedConfigTimeout = const Duration(seconds: 10),
    this.embedConfigPollInterval = const Duration(milliseconds: 500),
    this.embedReadyTimeout = const Duration(seconds: 10),
    DateTime Function()? now,
  })  : _load = load,
        _readTicket = readTicket,
        _readLoaderConfig = readLoaderConfig,
        _readReadyState = readReadyState,
        _currentUrl = currentUrl,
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

  /// How long [readLoaderConfig] waits for the page to finish loading
  /// (`document.readyState === 'complete'`) before it starts polling
  /// the constants. A page that has not finished loading cannot have
  /// run its constants block yet — polling it burns the timeout on
  /// pre-load emptiness (beta103: 20/20 empty reads). Runs before the
  /// constants poll, so the two bounds together stay inside the fast
  /// path's 30s cap on a normal resolve.
  final Duration embedReadyTimeout;

  /// The clock, injectable so tests can move time without waiting for it.
  final DateTime Function() _now;

  DlhdBrowserLoad? _load;
  DlhdBrowserReadTicket? _readTicket;
  DlhdBrowserReadLoaderConfig? _readLoaderConfig;
  DlhdBrowserReadReadyState? _readReadyState;
  DlhdBrowserCurrentUrl? _currentUrl;
  final bool Function()? _isCancelled;

  DlhdTicket? _ticket;

  /// The ticket currently cached, if any — for tests and diagnostics.
  DlhdTicket? get currentTicket => _ticket;

  bool get hasWarmTicket => _ticket?.isValidAt(_now()) ?? false;

  /// The loader config read from the very page that issued the cached
  /// ticket, with the embed URL it was read from. His app's invariant
  /// (the page that issues the ticket is the same page that serves the
  /// playlist): the ticket and the constants travel together, so a
  /// resolve for that embed needs no reload and no second page to go
  /// wrong. Cleared with the ticket; a resolve for another embed falls
  /// through to the load + readyState-gated poll below.
  ({String embedUrl, DlhdLoaderConfig? config, bool sawInvalidConfig})?
      _ticketPageConfig;

  String? _embedUrl;

  /// The embed URL the browser last loaded. A warm ticket does not reload
  /// the page, so the browser can be showing another channel's embed —
  /// [readLoaderConfig] loads the requested one first when this differs.
  String? _loadedUrl;

  /// The last main-frame load failure the WebView reported for the page
  /// it is showing (`onWebResourceError`, via [reportLoadError]),
  /// cleared on the next navigation. A load that fails silently was
  /// invisible in every log so far — the poll just timed out on empty
  /// reads. The timeout line now names it, so the next log can tell a
  /// page that never loaded from a page whose constants never appeared.
  String? _lastLoadError;

  /// Reports a main-frame load failure for the page the browser is
  /// showing, called by the Live TV screen's WebView delegate. One
  /// short summary, no URLs (the page URL can carry a token).
  void reportLoadError(String summary) {
    if (_disposed) return;
    _lastLoadError = summary;
  }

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
    DlhdBrowserReadReadyState? readReadyState,
    DlhdBrowserCurrentUrl? currentUrl,
  }) {
    _load = load;
    _readTicket = readTicket;
    _readLoaderConfig = readLoaderConfig;
    _readReadyState = readReadyState;
    _currentUrl = currentUrl;
  }

  /// Records a ticket the page's own bridge reported (via the WebView's
  /// JavaScript channel). A valid ticket is cached exactly like one the
  /// poll loop found; anything else is ignored. The constants are read
  /// from the same page, at the same moment, and cached with the ticket
  /// — the page that issues the ticket is the page that serves the
  /// playlist (his app's invariant, beta104): a resolve for that embed
  /// then needs no reload and no second page to go wrong.
  void reportTicket(String raw) {
    if (_disposed) return;
    final ticket = DlhdTicket.tryParse(raw, now: _now());
    if (ticket == null || !ticket.isValidAt(_now())) return;
    _ticket = ticket;
    _lastActivity = _now();
    _startIdleTimer();
    notifyListeners();
    unawaited(_captureTicketPageConfig(_loadedUrl));
  }

  /// Reads the loader constants from the page that just issued a
  /// ticket and caches them with it, so [readLoaderConfig] can answer
  /// for that embed without reloading the page or polling a second
  /// one. A page that answers nothing usable is logged and left
  /// uncached — the poll stays the fallback. Never throws; a failed
  /// read must not lose the ticket it was read alongside.
  Future<void> _captureTicketPageConfig(String? embedUrl) async {
    if (_disposed || embedUrl == null) return;
    final readConfig = _readLoaderConfig;
    if (readConfig == null) return;
    String? raw;
    try {
      raw = await readConfig();
    } catch (_) {
      return;
    }
    if (_disposed) return;
    if (raw == null || raw.isEmpty) {
      // The page solved its challenge but its constants block never
      // yielded strings — the ticket and the constants were not on the
      // same document (beta103: the poll returned "" 20/20 while a
      // ticket sat captured on the same controller). Name it: the next
      // log can tell the two apart without inference.
      logLiveTvJourney(
        'ticket captured but loader config unreadable on the same page: ${_sanitizePageUrl(embedUrl)}',
      );
      return;
    }
    final config = parseDlhdLoaderConfigJson(raw);
    if (config != null) {
      _ticketPageConfig = (embedUrl: embedUrl, config: config, sawInvalidConfig: false);
    } else if (_looksLikeLoaderConfigJson(raw)) {
      _ticketPageConfig = (embedUrl: embedUrl, config: null, sawInvalidConfig: true);
    }
    // Malformed bridge JSON or transport noise: cache nothing, the
    // constants poll stays the fallback.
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
      _lastLoadError = null;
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
          // The constants are read from this same page, at this same
          // moment, and cached with the ticket (beta104): the page
          // that issues the ticket is the page that serves the
          // playlist. A resolve for this embed then needs no reload
          // and no second page to go wrong.
          await _captureTicketPageConfig(embedUrl);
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
    // The ticket and its page's constants travel together — a stale
    // config for a dead ticket must not answer a later resolve.
    _ticketPageConfig = null;
    notifyListeners();
  }

  @override
  Future<DlhdLoaderConfigRead> readLoaderConfig(String embedUrl) async {
    const noConfig = (config: null, sawInvalidConfig: false);
    if (_disposed) return noConfig;
    // The constants were read from the very page that issued the
    // cached ticket, at ticket-capture time (beta104) — answer from
    // that cache, no reload, no second page to go wrong. A resolve for
    // another embed falls through to the load + gated poll below.
    final cached = _ticketPageConfig;
    if (cached != null && cached.embedUrl == embedUrl) {
      logLiveTvJourney('loader config from ticket page (cached)');
      return (config: cached.config, sawInvalidConfig: cached.sawInvalidConfig);
    }
    final load = _load;
    final readConfig = _readLoaderConfig;
    if (load == null || readConfig == null) return noConfig;
    if (_loadedUrl != embedUrl) {
      // A warm ticket does not reload the page, so the browser may still
      // be showing another channel's embed — its loader constants would
      // name the wrong channel. Load this channel's embed first.
      _loadedUrl = embedUrl;
      _lastLoadError = null;
      try {
        await load(embedUrl);
      } catch (_) {
        return noConfig;
      }
    }
    // Beta104: do not poll a page that has not finished loading. The
    // constants are set by the page's script block, so they cannot be
    // there before `document.readyState === 'complete'` — polling a
    // loading page burns the timeout on pre-load emptiness (beta103:
    // 20/20 reads returned the JSON-quoted empty string). The gate
    // waits up to [embedReadyTimeout] for `complete`, then the
    // constants poll runs as before. Without a readyState reader the
    // gate is skipped (beta103 behaviour).
    final readReadyState = _readReadyState;
    if (readReadyState != null) {
      final readyDeadline = _now().add(embedReadyTimeout);
      var readyState = 'unknown';
      var ready = false;
      while (_now().isBefore(readyDeadline)) {
        if (_disposed || (_isCancelled?.call() ?? false)) return noConfig;
        try {
          readyState = await readReadyState() ?? 'unknown';
        } catch (_) {
          readyState = 'unknown';
        }
        if (readyState == 'complete') {
          ready = true;
          break;
        }
        await Future.delayed(embedConfigPollInterval);
      }
      if (!ready) {
        logLiveTvJourney(
          'embed config read timed out: page never complete; '
          'readyState=$readyState; '
          'page=${_sanitizePageUrl(await _currentUrlSafe())}; '
          'loadError=${_lastLoadError ?? 'none'}',
        );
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
    // Beta104: also record the page state the poll ran against — its
    // URL (host + path only, never the query) and its readyState, plus
    // any main-frame load failure the WebView reported. Beta103's log
    // could not decide whether the ticket and the constants came from
    // different documents, or the document changed between them; this
    // line decides it without inference.
    final readyState = _readReadyState == null
        ? 'unknown (no reader)'
        : await _readReadyStateSafe();
    logLiveTvJourney(
      'embed config read timed out: $reads reads, $nullReads null, '
      '$badReads non-empty but unusable, last length $lastLength; '
      'page=${_sanitizePageUrl(await _currentUrlSafe())}; '
      'readyState=$readyState; loadError=${_lastLoadError ?? 'none'}',
    );
    return noConfig;
  }

  /// The WebView's current URL through the injected reader, or null
  /// when there is no reader or it throws. Never lets a reader failure
  /// lose the diagnostic line it was meant to feed.
  Future<String?> _currentUrlSafe() async {
    try {
      return await _currentUrl?.call();
    } catch (_) {
      return null;
    }
  }

  /// The page's readyState through the injected reader, or 'unknown'
  /// when there is no reader or it throws.
  Future<String> _readReadyStateSafe() async {
    try {
      return await _readReadyState?.call() ?? 'unknown';
    } catch (_) {
      return 'unknown';
    }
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
    _ticketPageConfig = null;
    super.dispose();
  }
}
