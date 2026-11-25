import 'dart:async';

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
}

/// The headless-browser half of the DLHD resolve path.
///
/// One browser session per Live TV visit: it loads an embed page once, lets
/// the page solve its own challenge, and caches the resulting ticket for
/// every channel after that. The ticket itself is the only thing the
/// browser produces — the playlist token and the playlist are still
/// fetched from Dart (see [DlhdPlaybackProxy]), on the same device IP the
/// ticket was issued for.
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
    bool Function()? isCancelled,
    this.warmUpTimeout = const Duration(seconds: 30),
    this.pollInterval = const Duration(seconds: 1),
    DateTime Function()? now,
  })  : _load = load,
        _readTicket = readTicket,
        _isCancelled = isCancelled,
        _now = now ?? DateTime.now;

  static const _idleRefreshInterval = Duration(seconds: 180);
  static const _idleThreshold = Duration(seconds: 150);

  final Duration warmUpTimeout;
  final Duration pollInterval;

  /// The clock, injectable so tests can move time without waiting for it.
  final DateTime Function() _now;

  DlhdBrowserLoad? _load;
  DlhdBrowserReadTicket? _readTicket;
  final bool Function()? _isCancelled;

  DlhdTicket? _ticket;

  /// The ticket currently cached, if any — for tests and diagnostics.
  DlhdTicket? get currentTicket => _ticket;

  bool get hasWarmTicket => _ticket?.isValidAt(_now()) ?? false;

  String? _embedUrl;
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
  }) {
    _load = load;
    _readTicket = readTicket;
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
