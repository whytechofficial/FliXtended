import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../services/dlhd_browser_session.dart';

/// The headless browser behind [DlhdBrowserSession], rendered full-size
/// behind the Live TV screen's own content (the screen is opaque, so the
/// browser is never seen — it is the rendering engine, not something to
/// watch). Full-size, not pixel-sized: a challenge page that only runs
/// its scripts for a real viewport must not time out with nothing ever
/// appearing.
///
/// The bridge below is our own code, written from the observed behaviour
/// of the embed page (its loader solves its own challenge in the browser
/// and keeps the ticket in a page global): it quiets the page's own
/// players so they do not compete for segments, then watches for the
/// ticket and hands it to Dart. It is injected when the page finishes
/// loading — webview_flutter has no document-start injection — so a
/// ticket the page already solved is picked up by the poll, and one
/// solved later is caught by wrapping the page's own ticket fetch.
class DlhdBrowserView extends StatefulWidget {
  const DlhdBrowserView({required this.session, super.key});

  final DlhdBrowserSession session;

  @override
  State<DlhdBrowserView> createState() => _DlhdBrowserViewState();
}

class _DlhdBrowserViewState extends State<DlhdBrowserView> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'DlhdTicket',
        onMessageReceived: (message) =>
            widget.session.reportTicket(message.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) => _injectBridge(),
        ),
      );
    widget.session.attachBrowser(
      load: (url) => _controller.loadRequest(Uri.parse(url)),
      readTicket: _readTicket,
      readHtml: _readEmbedHtml,
      hasLoader: _hasLoader,
    );
  }

  Future<void> _injectBridge() async {
    try {
      await _controller.runJavaScript(dlhdBridgeScript);
    } catch (_) {
      // A dead browser reports nothing; the session's poll times out and
      // the resolve falls back to the HTTP walk.
    }
  }

  Future<String?> _readTicket() async {
    try {
      final result = await _controller.runJavaScriptReturningResult(
        '(function(){try{var t=window.TICKET;'
        'return (typeof t==="string"&&t.length>0)?t:"";}'
        'catch(e){return "";}})()',
      );
      if (result is String && result.isNotEmpty) return result;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Whether the loaded embed page's live DOM holds the loader div, asked
  /// as a real DOM query — never by searching the serialized HTML for the
  /// literal string `class LiveLoader`, which real serialization never
  /// produces (it always quotes the attribute: `class="LiveLoader"`).
  /// That string search is why the beta100 fast path gave up on every
  /// channel.
  Future<bool> _hasLoader() async {
    try {
      final result = await _controller.runJavaScriptReturningResult(
        "document.querySelector('.LiveLoader') !== null",
      );
      if (result is bool) return result;
      // Tolerate a stringified result from older webview versions.
      return result == 'true';
    } catch (_) {
      return false;
    }
  }

  /// The loaded embed page's live DOM HTML. Read from the browser — not
  /// fetched over plain HTTP — because only the live DOM holds the
  /// `LiveLoader` div the playback proxy needs: the pre-JavaScript HTML
  /// a plain fetch returns never has it.
  Future<String?> _readEmbedHtml() async {
    try {
      final result = await _controller.runJavaScriptReturningResult(
        'document.documentElement.outerHTML',
      );
      if (result is! String || result.isEmpty) return null;
      // Current webview_flutter returns a JS string raw; tolerate a
      // JSON-quoted payload from older versions.
      if (result.length >= 2 && result.startsWith('"')) {
        try {
          final decoded = jsonDecode(result);
          if (decoded is String && decoded.isNotEmpty) return decoded;
        } catch (_) {}
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return WebViewWidget(controller: _controller);
  }
}

/// Our own bridge, written from the embed page's observed behaviour. See
/// [DlhdBrowserView]: quiet the page's players, capture the ticket the
/// page solves, report it to Dart. Handler names are ours (`DlhdTicket`);
/// nothing here is copied from any other app's bridge.
const String dlhdBridgeScript = '''
(function () {
  if (window.__dlhdBridge) return;
  window.__dlhdBridge = true;
  // Quiet the page's own players so they do not compete for segments.
  try {
    if (window.Hls && !window.__dlhdHlsPatched) {
      window.__dlhdHlsPatched = true;
      var OriginalHls = window.Hls;
      window.Hls = new Proxy(OriginalHls, {
        construct: function (target, args) {
          var instance = new target(...args);
          try { if (instance.detachMedia) instance.detachMedia(); } catch (e) {}
          try { if (instance.stopLoad) instance.stopLoad(); } catch (e) {}
          return instance;
        }
      });
    }
  } catch (e) {}
  try {
    if (window.jwplayer) {
      var player = window.jwplayer();
      if (player && player.stop) player.stop();
    }
  } catch (e) {}
  setInterval(function () {
    try {
      var videos = document.querySelectorAll('video');
      for (var i = 0; i < videos.length; i++) {
        if (!videos[i].paused) videos[i].pause();
      }
    } catch (e) {}
  }, 1000);
  // Capture the ticket as soon as it lands, and report it to Dart.
  function reportTicket() {
    try {
      var t = window.TICKET;
      if (typeof t === 'string' && t.length > 0 && t !== window.__dlhdLastTicket) {
        window.__dlhdLastTicket = t;
        DlhdTicket.postMessage(t);
      }
    } catch (e) {}
  }
  try {
    if (typeof window.fetchPageTicket === 'function' && !window.__dlhdFetchWrapped) {
      window.__dlhdFetchWrapped = true;
      var originalFetch = window.fetchPageTicket;
      window.fetchPageTicket = function () {
        var result = originalFetch.apply(this, arguments);
        if (result && typeof result.then === 'function') {
          result.then(function (value) {
            if (typeof value === 'string' && value.length > 0) {
              window.TICKET = value;
              reportTicket();
            }
          });
        }
        return result;
      };
    }
  } catch (e) {}
  setInterval(reportTicket, 500);
  reportTicket();
})();
''';
