import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flixquest/services/dlhd_browser_session.dart';
import 'package:flixquest/widgets/dlhd_browser_view.dart';
import 'package:flutter_test/flutter_test.dart';

String _ticketWithEpoch(int epochSeconds) => '$epochSeconds-abcdef-ticket';

class _FakeBrowser {
  _FakeBrowser({this.ticketToReturn, this.htmlToReturn});

  final List<String> loads = <String>[];
  String? ticketToReturn;
  String? htmlToReturn;
  var failLoad = false;
  var htmlReads = 0;

  /// Whether the fake live DOM holds the loader div, for the DOM-query
  /// path. Wired only when a test asks for it.
  var loaderPresent = true;
  var loaderChecks = 0;

  Future<void> load(String url) async {
    loads.add(url);
    if (failLoad) throw StateError('load failed');
  }

  Future<String?> readTicket() async => ticketToReturn;

  Future<String?> readHtml() async {
    htmlReads++;
    return htmlToReturn;
  }

  Future<bool> hasLoader() async {
    loaderChecks++;
    return loaderPresent;
  }
}

DlhdBrowserSession _session(
  _FakeBrowser browser, {
  Duration warmUpTimeout = const Duration(seconds: 2),
  Duration embedHtmlTimeout = const Duration(seconds: 2),
  bool useLoaderQuery = false,
}) =>
    DlhdBrowserSession(
      load: browser.load,
      readTicket: browser.readTicket,
      readHtml: browser.readHtml,
      hasLoader: useLoaderQuery ? browser.hasLoader : null,
      warmUpTimeout: warmUpTimeout,
      pollInterval: const Duration(milliseconds: 20),
      embedHtmlTimeout: embedHtmlTimeout,
      embedHtmlPollInterval: const Duration(milliseconds: 20),
    );

void main() {
  group('DlhdTicket', () {
    test('is valid while its leading epoch is more than 120s out', () {
      final future = DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      final ticket = DlhdTicket.tryParse(_ticketWithEpoch(future))!;
      expect(ticket.isValid, isTrue);
      expect(ticket.needsRefresh, isFalse);
    });

    test('is invalid once its leading epoch is within 120s', () {
      final soon = DateTime.now()
              .add(const Duration(seconds: 60))
              .millisecondsSinceEpoch ~/
          1000;
      final ticket = DlhdTicket.tryParse(_ticketWithEpoch(soon))!;
      expect(ticket.isValid, isFalse);
    });

    test('is invalid once its leading epoch has passed', () {
      final past = DateTime.now()
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      final ticket = DlhdTicket.tryParse(_ticketWithEpoch(past))!;
      expect(ticket.isValid, isFalse);
    });

    test('trusts a ticket with no leading epoch for 120s from capture', () {
      final ticket = DlhdTicket.tryParse('some-ticket-without-epoch')!;
      expect(ticket.expiresAt, isNull);
      expect(ticket.isValid, isTrue);
      expect(ticket.needsRefresh, isFalse);
    });

    test('rejects empty and blank tickets', () {
      expect(DlhdTicket.tryParse(''), isNull);
      expect(DlhdTicket.tryParse('   '), isNull);
    });
  });

  group('DlhdBrowserSession', () {
    test('warms once and reuses the ticket across channels', () async {
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
      );
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(browser.loads, ['https://embed.test/a']);
      expect(await session.ticket(), isNotNull);
      // A second channel reuses the session ticket: no second page load.
      expect(await session.warmUp('https://embed.test/b'), isTrue);
      expect(await session.ticket(), isNotNull);
      expect(browser.loads, ['https://embed.test/a']);
    });

    test('ticket() returns null when nothing was ever warmed', () async {
      final browser = _FakeBrowser();
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.ticket(), isNull);
      expect(browser.loads, isEmpty);
    });

    test('warmUp returns false when the browser cannot load', () async {
      final browser = _FakeBrowser()..failLoad = true;
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isFalse);
      expect(await session.ticket(), isNull);
    });

    test('warmUp returns false when the challenge never solves', () async {
      final browser = _FakeBrowser(ticketToReturn: null);
      final session = _session(
        browser,
        warmUpTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isFalse);
      expect(session.hasWarmTicket, isFalse);
    });

    test('refresh drops the cached ticket and solves a fresh one', () async {
      final future = DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      final browser = _FakeBrowser(ticketToReturn: _ticketWithEpoch(future));
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      final first = await session.ticket();
      browser.ticketToReturn = _ticketWithEpoch(future + 3600);
      final refreshed = await session.ticket(refresh: true);
      expect(refreshed, isNot(first));
      expect(browser.loads.length, 2);
    });

    test('invalidateTicket drops the cache', () async {
      final future = DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      final browser = _FakeBrowser(ticketToReturn: _ticketWithEpoch(future));
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(session.hasWarmTicket, isTrue);
      session.invalidateTicket();
      expect(session.hasWarmTicket, isFalse);
      expect(session.currentTicket, isNull);
      // The next ticket() call re-solves on demand from the known page.
      expect(await session.ticket(), _ticketWithEpoch(future));
      expect(browser.loads.length, 2);
    });

    test('reportTicket caches a ticket the page bridge pushed', () async {
      final session = _session(_FakeBrowser());
      addTearDown(session.dispose);

      final future = DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      session.reportTicket(_ticketWithEpoch(future));
      expect(session.hasWarmTicket, isTrue);
      expect(await session.ticket(), _ticketWithEpoch(future));
    });

    test('reportTicket ignores blank and expired tickets', () async {
      final session = _session(_FakeBrowser());
      addTearDown(session.dispose);

      session.reportTicket('   ');
      expect(session.hasWarmTicket, isFalse);
      final past = DateTime.now()
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      session.reportTicket(_ticketWithEpoch(past));
      expect(session.hasWarmTicket, isFalse);
    });

    test('without a browser attached, warmUp and ticket are no-ops', () async {
      final session = DlhdBrowserSession(
        warmUpTimeout: const Duration(milliseconds: 100),
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(session.dispose);

      expect(session.hasBrowser, isFalse);
      expect(await session.warmUp('https://embed.test/a'), isFalse);
      expect(await session.ticket(), isNull);
    });

    test('dispose ends the session: no ticket, no warm-up, no timer', () {
      fakeAsync((async) {
        final future = DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch ~/
            1000;
        final browser = _FakeBrowser(ticketToReturn: _ticketWithEpoch(future));
        final session = _session(browser);
        // Warm synchronously inside fake time so the idle timer exists.
        var warmed = false;
        unawaited(
          session.warmUp('https://embed.test/a').then((value) => warmed = value),
        );
        async.elapse(const Duration(seconds: 1));
        expect(warmed, isTrue);
        expect(session.hasWarmTicket, isTrue);

        session.dispose();
        expect(session.hasWarmTicket, isFalse);
        // Elapsing past the idle interval must not touch the browser again.
        async.elapse(const Duration(minutes: 10));
        expect(browser.loads, ['https://embed.test/a']);
      });
    });

    test('idle timer re-warms a stale ticket only while idle', () {
      fakeAsync((async) {
        // The session's clock is injected: fake time moves it, and the
        // fake timer moves the schedule, so both advance together.
        var now = DateTime.utc(2026, 11, 25, 12, 0);
        final browser = _FakeBrowser(ticketToReturn: 'no-epoch-ticket');
        final session = DlhdBrowserSession(
          load: browser.load,
          readTicket: browser.readTicket,
          now: () => now,
          warmUpTimeout: const Duration(seconds: 2),
          pollInterval: const Duration(milliseconds: 20),
        );
        var warmed = false;
        unawaited(
          session.warmUp('https://embed.test/a').then((value) => warmed = value),
        );
        async.elapse(const Duration(seconds: 1));
        expect(warmed, isTrue);
        expect(browser.loads, ['https://embed.test/a']);

        // No idle tick before 180s: still one load.
        now = now.add(const Duration(minutes: 2));
        async.elapse(const Duration(minutes: 2));
        expect(browser.loads, ['https://embed.test/a']);

        // The 180s tick finds the viewer idle and the ticket stale: it
        // re-warms in the background.
        now = now.add(const Duration(minutes: 1));
        async.elapse(const Duration(minutes: 1));
        async.flushMicrotasks();
        expect(browser.loads.length, 2);
        session.dispose();
      });
    });
  });

  group('dlhdBridgeScript', () {
    test('reports the page ticket to Dart and quiets the page players', () {
      expect(dlhdBridgeScript, contains('DlhdTicket.postMessage'));
      expect(dlhdBridgeScript, contains('window.TICKET'));
      expect(dlhdBridgeScript, contains('fetchPageTicket'));
      expect(dlhdBridgeScript, contains('window.Hls'));
      expect(dlhdBridgeScript, contains('jwplayer'));
      expect(dlhdBridgeScript, contains('pause()'));
    });

    test('uses our own handler names, not another app’s', () {
      expect(dlhdBridgeScript, isNot(contains('FqHls')));
      expect(dlhdBridgeScript, isNot(contains('flutter_inappwebview')));
    });
  });

  group('warm-up journey logging', () {
    test('logs ticket captured on a solved warm-up', () async {
      final future = DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(future),
      );
      final session = _session(browser);
      final prints = await _capturePrints(() async {
        expect(await session.warmUp('https://embed.test/a'), isTrue);
      });
      session.dispose();
      expect(
        prints,
        contains('[LiveTV] browser warm-up: ticket captured'),
      );
    });

    test('logs no ticket when the challenge never solves', () async {
      final browser = _FakeBrowser(ticketToReturn: null);
      final session = _session(
        browser,
        warmUpTimeout: const Duration(milliseconds: 100),
      );
      final prints = await _capturePrints(() async {
        expect(await session.warmUp('https://embed.test/a'), isFalse);
      });
      session.dispose();
      expect(
        prints,
        contains('[LiveTV] browser warm-up: no ticket (timed out)'),
      );
    });

    test('logs no browser attached with no engine', () async {
      final session = DlhdBrowserSession(
        warmUpTimeout: const Duration(milliseconds: 100),
      );
      final prints = await _capturePrints(() async {
        expect(await session.warmUp('https://embed.test/a'), isFalse);
      });
      session.dispose();
      expect(
        prints,
        contains('[LiveTV] browser warm-up: no browser attached'),
      );
    });

    test('readEmbedHtml returns the live DOM once the loader renders',
        () async {
      // Beta101: realistic serialization — the class attribute is quoted,
      // as a real browser's outerHTML always writes it.
      const html =
          '<html><body><div class="LiveLoader"></div></body></html>';
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        htmlToReturn: html,
      );
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(await session.readEmbedHtml('https://embed.test/a'), html);
      // Already on this embed: no second page load.
      expect(browser.loads, ['https://embed.test/a']);
    });

    test(
        'readEmbedHtml loads the requested embed when the browser shows another channel',
        () async {
      const html =
          '<html><body><div class="LiveLoader"></div></body></html>';
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        htmlToReturn: html,
      );
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      // A warm ticket does not reload the page, so the browser is still
      // on channel a's embed — reading channel b's HTML must load b
      // first, or the loader constants would name the wrong channel.
      expect(await session.readEmbedHtml('https://embed.test/b'), html);
      expect(
        browser.loads,
        ['https://embed.test/a', 'https://embed.test/b'],
      );
    });

    test('readEmbedHtml returns null when the loader never renders',
        () async {
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        // Pre-JavaScript HTML: loader constants present, no LiveLoader div.
        htmlToReturn: '<html><body>const SRC = "https://edge.test/x";'
            '</body></html>',
      );
      final session = _session(
        browser,
        embedHtmlTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(await session.readEmbedHtml('https://embed.test/a'), isNull);
      expect(browser.htmlReads, greaterThan(1),
          reason: 'the live DOM is polled until the loader appears');
    });

    test('readEmbedHtml returns null with no browser attached', () async {
      final session = DlhdBrowserSession();
      addTearDown(session.dispose);
      expect(await session.readEmbedHtml('https://embed.test/a'), isNull);
    });

    test(
        'readEmbedHtml uses the DOM query when one is wired, reading the HTML once',
        () async {
      // Beta101: the loader is detected with
      // document.querySelector('.LiveLoader'), so the serialized HTML is
      // read once after the query says the loader rendered — never polled
      // for a marker string.
      const html =
          '<html><body><div class="LiveLoader"></div></body></html>';
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        htmlToReturn: html,
      );
      final session = _session(browser, useLoaderQuery: true);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(await session.readEmbedHtml('https://embed.test/a'), html);
      expect(browser.loaderChecks, greaterThanOrEqualTo(1));
      expect(browser.htmlReads, 1,
          reason: 'the DOM query detects the loader; the HTML is read '
              'once, after it renders');
    });

    test('readEmbedHtml with a DOM query never reads HTML while polling',
        () async {
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        htmlToReturn:
            '<html><body><div class="LiveLoader"></div></body></html>',
      )..loaderPresent = false;
      final session = _session(
        browser,
        useLoaderQuery: true,
        embedHtmlTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(await session.readEmbedHtml('https://embed.test/a'), isNull);
      expect(browser.loaderChecks, greaterThan(1));
      expect(browser.htmlReads, 0,
          reason: 'with no loader in the DOM, the HTML is never read');
    });

    test(
        'readEmbedHtml rejects the unquoted class the beta100 poll looked for',
        () async {
      // Regression: the beta100 check looked for the literal string
      // `class LiveLoader` (a space, no `=`, no quotes) — markup no
      // browser ever produces. The corrected matcher must not accept it,
      // or the fast path would again pass on a string the live DOM never
      // contains.
      const html = '<html><body><div class LiveLoader></div></body></html>';
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        htmlToReturn: html,
      );
      final session = _session(
        browser,
        embedHtmlTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(await session.readEmbedHtml('https://embed.test/a'), isNull);
    });
  });

  group('dlhdEmbedHtmlHasLoader', () {
    test('accepts real browser serialization', () {
      expect(
        dlhdEmbedHtmlHasLoader(
            '<div class="LiveLoader"></div>'),
        isTrue,
      );
      expect(
        dlhdEmbedHtmlHasLoader(
            "<div class='LiveLoader'></div>"),
        isTrue,
      );
      expect(
        dlhdEmbedHtmlHasLoader(
            '<div class="foo LiveLoader bar"></div>'),
        isTrue,
      );
    });

    test('rejects markup no browser produces', () {
      // The exact string the beta100 poll and fromEmbed looked for.
      expect(
        dlhdEmbedHtmlHasLoader(
            '<div class LiveLoader></div>'),
        isFalse,
      );
      // A JavaScript class declaration, not a DOM div.
      expect(dlhdEmbedHtmlHasLoader('class LiveLoader {}'), isFalse);
      // Pre-JavaScript HTML: loader constants present, no loader div.
      expect(
        dlhdEmbedHtmlHasLoader(
            '<html><body>const SRC = "https://edge.test/x";</body></html>'),
        isFalse,
      );
      expect(dlhdEmbedHtmlHasLoader('<html><body></body></html>'), isFalse);
    });
  });
}

/// Runs [body] with `print` captured, so journey-log lines can be asserted.
Future<List<String>> _capturePrints(Future<void> Function() body) async {
  final prints = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => prints.add(line),
    ),
  );
  return prints;
}
