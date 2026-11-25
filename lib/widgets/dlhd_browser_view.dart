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
      readLoaderConfig: _readLoaderConfig,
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

  /// The loaded embed page's loader constants (SRC/EDGE/CHANNEL), read
  /// as a ~150-byte JSON. The constants are top-level `const` bindings
  /// in the page's own script block, so they are read as bare identifiers
  /// — `const` at the top level does not create `window` properties, so
  /// `window.SRC` would be undefined. `typeof` guards keep an
  /// unloaded page from throwing: the session polls until the script has
  /// run and all three are strings.
  ///
  /// Beta103: never `document.documentElement.outerHTML`. The constants
  /// sit in the last ~1,050 bytes of a ~658 KB document, and the giant
  /// outerHTML return never came back usable across the JS-evaluation
  /// bridge (beta102: 5/5 `embed-html-timeout`). The ticket read on the
  /// same controller returns ~30 characters and works — small values are
  /// what the bridge is good at, and his bridge reads these same three
  /// constants rather than the whole page.
  Future<String?> _readLoaderConfig() async {
    try {
      final result = await _controller.runJavaScriptReturningResult(
        '(function(){try{'
        'if(typeof SRC!=="string"||typeof EDGE!=="string"'
        '||typeof CHANNEL!=="string")return "";'
        'return JSON.stringify({src:SRC,edge:EDGE,channel:CHANNEL});'
        '}catch(e){return "";}})()',
      );
      if (result is! String || result.isEmpty) return null;
      var payload = result;
      // Current webview_flutter returns a JS string raw; tolerate a
      // JSON-quoted payload from older versions.
      if (payload.length >= 2 && payload.startsWith('"')) {
        try {
          final decoded = jsonDecode(payload);
          if (decoded is String && decoded.isNotEmpty) payload = decoded;
        } catch (_) {}
      }
      if (payload.isEmpty) return null;
      return payload;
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
