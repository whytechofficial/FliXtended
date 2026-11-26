import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flixquest/services/dlhd_browser_session.dart';
import 'package:flixquest/widgets/dlhd_browser_view.dart';
import 'package:flutter_test/flutter_test.dart';

String _ticketWithEpoch(int epochSeconds) => '$epochSeconds-abcdef-ticket';

class _FakeBrowser {
  _FakeBrowser({this.ticketToReturn, this.configJsonToReturn});

  final List<String> loads = <String>[];
  String? ticketToReturn;
  String? configJsonToReturn;
  var failLoad = false;
  var configReads = 0;

  /// The page states the fake's readyState reader returns, in order;
  /// when the list runs out it keeps returning the last one. Null (the
  /// default) means the browser has no readyState reader at all — the
  /// session then skips the readyState gate, as on a browser without one.
  List<String>? readyStatesToReturn;
  var readyStateReads = 0;

  /// The URL the fake's current-URL reader returns.
  String? currentUrlToReturn;

  Future<void> load(String url) async {
    loads.add(url);
    if (failLoad) throw StateError('load failed');
  }

  Future<String?> readTicket() async => ticketToReturn;

  Future<String?> readLoaderConfig() async {
    configReads++;
    return configJsonToReturn;
  }

  Future<String?> readReadyState() async {
    final states = readyStatesToReturn;
    if (states == null) return null;
    readyStateReads++;
    final index = (readyStateReads - 1).clamp(0, states.length - 1);
    return states[index];
  }

  Future<String?> readCurrentUrl() async => currentUrlToReturn;
}

DlhdBrowserSession _session(
  _FakeBrowser browser, {
  Duration warmUpTimeout = const Duration(seconds: 2),
  Duration embedConfigTimeout = const Duration(seconds: 2),
  Duration embedReadyTimeout = const Duration(seconds: 2),
}) =>
    DlhdBrowserSession(
      load: browser.load,
      readTicket: browser.readTicket,
      readLoaderConfig: browser.readLoaderConfig,
      readReadyState:
          browser.readyStatesToReturn == null ? null : browser.readReadyState,
      currentUrl: browser.readCurrentUrl,
      warmUpTimeout: warmUpTimeout,
      pollInterval: const Duration(milliseconds: 20),
      embedConfigTimeout: embedConfigTimeout,
      embedConfigPollInterval: const Duration(milliseconds: 20),
      embedReadyTimeout: embedReadyTimeout,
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

    test('readLoaderConfig returns the constants once the page has them',
        () async {
      // Beta103: the fixture is what the bridge returns — the three
      // constants as a ~150-byte JSON. No outerHTML anywhere: the page's
      // ~658 KB document is never read, so the constants' position at
      // its very tail cannot cut them off.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: _realLoaderConfigJson,
      );
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      final read = await session.readLoaderConfig('https://embed.test/a');
      expect(read.config, isNotNull);
      expect(read.config!.source.toString(),
          'https://edge.test/premium61/index.m3u8');
      expect(read.config!.edge.toString(), 'https://edge.test');
      expect(read.config!.channel, 'premium61');
      expect(read.sawInvalidConfig, isFalse);
      // Already on this embed: no second page load.
      expect(browser.loads, ['https://embed.test/a']);
      expect(browser.configReads, 1,
          reason: 'the constants are in the page\'s static script block, '
              'so the first read after load already carries them');
    });

    test(
        'readLoaderConfig loads the requested embed when the browser shows another channel',
        () async {
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: _realLoaderConfigJson,
      );
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      // A warm ticket does not reload the page, so the browser is still
      // on channel a's embed — reading channel b's config must load b
      // first, or the loader constants would name the wrong channel.
      final read = await session.readLoaderConfig('https://embed.test/b');
      expect(read.config, isNotNull);
      expect(
        browser.loads,
        ['https://embed.test/a', 'https://embed.test/b'],
      );
    });

    test('readLoaderConfig returns null when the constants never appear',
        () async {
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        // The page has not run its script block yet: the bridge returns
        // nothing on every read.
        configJsonToReturn: null,
      );
      final session = _session(
        browser,
        embedConfigTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      final prints = await _capturePrints(() async {
        final read =
            await session.readLoaderConfig('https://embed.test/a');
        expect(read.config, isNull);
        expect(read.sawInvalidConfig, isFalse);
      });
      expect(browser.configReads, greaterThan(1),
          reason: 'the bridge is polled until the constants appear');
      // Beta103 logging gap: the timeout line must say what the reads
      // returned, so the next log distinguishes "read returns null"
      // from "page gave bad constants" without inference. The exact
      // read count depends on timer scheduling, so assert the shape —
      // every read null, none unusable, last length 0 — not the count.
      expect(
        prints.any((line) =>
            RegExp(
              r'\[LiveTV\] embed config read timed out: (\d+) reads, '
              r'\1 null, 0 non-empty but unusable, last length 0',
            ).hasMatch(line)),
        isTrue,
      );
    });

    test('readLoaderConfig returns null with no browser attached', () async {
      final session = DlhdBrowserSession();
      addTearDown(session.dispose);
      final read = await session.readLoaderConfig('https://embed.test/a');
      expect(read.config, isNull);
      expect(read.sawInvalidConfig, isFalse);
    });

    test(
        'readLoaderConfig flags constants that fail validation instead of timing out',
        () async {
      // The bridge returned the constants, but the edge is on another
      // origin — that is a property of the page, not a "not yet loaded"
      // to keep polling on. It must return at once as invalid.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn:
            '{"src":"https://edge.test/premium61/index.m3u8",'
            '"edge":"https://other.test","channel":"premium61"}',
      );
      final session = _session(
        browser,
        embedConfigTimeout: const Duration(seconds: 2),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      final read = await session.readLoaderConfig('https://embed.test/a');
      expect(read.config, isNull);
      expect(read.sawInvalidConfig, isTrue);
      expect(browser.configReads, 1,
          reason: 'an invalid config is final — polling cannot fix it');
    });

    test('readLoaderConfig returns null on malformed bridge JSON', () async {
      // Transport noise, not a page answer: keep polling, then time out
      // as "nothing usable" rather than flagging invalid constants.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: 'not json at all',
      );
      final session = _session(
        browser,
        embedConfigTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      final read = await session.readLoaderConfig('https://embed.test/a');
      expect(read.config, isNull);
      expect(read.sawInvalidConfig, isFalse);
      expect(browser.configReads, greaterThan(1));
    });

    test('readLoaderConfig polls until the constants appear', () async {
      // The page's script block runs a beat after the navigation: the
      // first reads return nothing, then the constants land.
      var reads = 0;
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
      );
      final session = DlhdBrowserSession(
        load: browser.load,
        readTicket: browser.readTicket,
        readLoaderConfig: () async {
          reads++;
          return reads < 3 ? null : _realLoaderConfigJson;
        },
        warmUpTimeout: const Duration(seconds: 2),
        pollInterval: const Duration(milliseconds: 20),
        embedConfigTimeout: const Duration(seconds: 2),
        embedConfigPollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      final read = await session.readLoaderConfig('https://embed.test/a');
      expect(read.config, isNotNull);
      expect(read.config!.channel, 'premium61');
      expect(reads, 3);
    });

    test('warmUp captures the loader config with the ticket', () async {
      // Beta104: the page that issues the ticket is the same page that
      // serves the playlist (his app's invariant) — the constants are
      // read from that page at ticket-capture time and cached with the
      // ticket, so a resolve for the same embed needs no reload and no
      // second page to go wrong.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: _realLoaderConfigJson,
      );
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(browser.configReads, 1);
      // The constants are already cached from the ticket page: a
      // resolve for the same embed answers without a second read or a
      // reload, even if the page's constants block has gone away since.
      browser.configJsonToReturn = null;
      final read = await session.readLoaderConfig('https://embed.test/a');
      expect(read.config, isNotNull);
      expect(read.config!.channel, 'premium61');
      expect(browser.configReads, 1);
      expect(browser.loads, ['https://embed.test/a']);
    });

    test('reportTicket captures the loader config from the same page',
        () async {
      // The bridge reports a fresh ticket for the page the browser is
      // showing: the constants are read from that same page, at the
      // same moment, and cached with the ticket.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: _realLoaderConfigJson,
      );
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(browser.configReads, 1);
      session.invalidateTicket();
      session.reportTicket(
        _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
      );
      // The capture runs fire-and-forget off the bridge report; give it
      // a beat to finish before asking for the config.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(browser.configReads, 2);
      final read = await session.readLoaderConfig('https://embed.test/a');
      expect(read.config, isNotNull);
      expect(browser.configReads, 2);
      expect(browser.loads, ['https://embed.test/a']);
    });

    test('readLoaderConfig returns the cached invalid verdict without re-reading',
        () async {
      // An invalid config cached at ticket-capture time is final, like
      // one the poll found: the resolve returns it at once.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn:
            '{"src":"https://edge.test/premium61/index.m3u8",'
            '"edge":"https://other.test","channel":"premium61"}',
      );
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(browser.configReads, 1);
      final read = await session.readLoaderConfig('https://embed.test/a');
      expect(read.config, isNull);
      expect(read.sawInvalidConfig, isTrue);
      expect(browser.configReads, 1);
    });

    test('ticket captured but loader config unreadable is logged', () async {
      // Beta103: the poll returned "" 20/20 while a ticket sat captured
      // on the same controller. The capture step names that shape now,
      // so the next log can tell the two apart without inference.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: null,
      );
      final session = _session(browser);
      final prints = await _capturePrints(() async {
        expect(await session.warmUp('https://embed.test/a'), isTrue);
      });
      session.dispose();
      expect(
        prints,
        contains(
          '[LiveTV] ticket captured but loader config unreadable on the same page: https://embed.test/a',
        ),
      );
    });

    test('readLoaderConfig waits for the page to finish loading before polling constants',
        () async {
      // Beta104: the constants poll is gated on document.readyState ===
      // 'complete'. A different embed from the warm-up's, so the ticket
      // page cache cannot answer it and the gate has to run.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: _realLoaderConfigJson,
      )
        ..readyStatesToReturn = ['loading', 'loading', 'complete'];
      final session = _session(browser);
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      expect(browser.readyStateReads, 0,
          reason: 'warm-up does not gate on readyState');
      final read = await session.readLoaderConfig('https://embed.test/b');
      expect(read.config, isNotNull);
      expect(read.config!.channel, 'premium61');
      expect(browser.readyStateReads, 3);
      expect(
        browser.loads,
        ['https://embed.test/a', 'https://embed.test/b'],
      );
    });

    test('readLoaderConfig names the page state when the page never finishes loading',
        () async {
      // Beta104: a page that never reaches `complete` must not burn the
      // constants timeout on pre-load emptiness — it returns at once,
      // naming the page URL, its readyState and any load failure, so
      // the next log decides between the two beta103 hypotheses
      // without inference.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: _realLoaderConfigJson,
      )
        ..readyStatesToReturn = ['loading']
        ..currentUrlToReturn =
            'https://embed.test/premiumtv/daddy.php?id=90';
      final session = _session(
        browser,
        embedReadyTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      final prints = await _capturePrints(() async {
        final read = await session.readLoaderConfig('https://embed.test/b');
        expect(read.config, isNull);
        expect(read.sawInvalidConfig, isFalse);
      });
      expect(
        prints.any(
          (line) =>
              line.contains(
                'embed config read timed out: page never complete',
              ) &&
              line.contains('readyState=loading') &&
              line.contains(
                'page=https://embed.test/premiumtv/daddy.php',
              ) &&
              line.contains('loadError=none'),
        ),
        isTrue,
      );
    });

    test('a reported load failure is named on the config timeout line',
        () async {
      // Beta104: a main-frame load failure the WebView reported must
      // reach the timeout line — a load that fails silently was
      // invisible in every log so far.
      final browser = _FakeBrowser(
        ticketToReturn: _ticketWithEpoch(
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
        ),
        configJsonToReturn: null,
      );
      final session = _session(
        browser,
        embedConfigTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(session.dispose);

      expect(await session.warmUp('https://embed.test/a'), isTrue);
      session.reportLoadError('net::ERR_NAME_NOT_RESOLVED code=-105 host=embed.test');
      final prints = await _capturePrints(() async {
        final read = await session.readLoaderConfig('https://embed.test/a');
        expect(read.config, isNull);
      });
      expect(
        prints.any(
          (line) =>
              line.contains('embed config read timed out:') &&
              line.contains('loadError=net::ERR_NAME_NOT_RESOLVED code=-105 host=embed.test'),
        ),
        isTrue,
      );
    });
  });

  group('parseDlhdLoaderConfig', () {
    test('accepts the constants as the live page writes them', () {
      final config = parseDlhdLoaderConfig(_realEmbedHtml);
      expect(config, isNotNull);
      expect(config!.source.toString(),
          'https://edge.test/premium61/index.m3u8');
      expect(config.edge.toString(), 'https://edge.test');
      expect(config.channel, 'premium61');
      expect(dlhdEmbedHtmlHasLoaderConfig(_realEmbedHtml), isTrue);
    });

    test('accepts single quotes and extra spacing', () {
      const html = '''
const SRC   =   'https://edge.test/premium61/index.m3u8';
const EDGE='https://edge.test';
const CHANNEL = 'premium61';
''';
      expect(parseDlhdLoaderConfig(html), isNotNull);
    });

    test('rejects a missing constant', () {
      expect(
        parseDlhdLoaderConfig('''
const EDGE = "https://edge.test";
const CHANNEL = "premium61";
'''),
        isNull,
      );
      expect(
        parseDlhdLoaderConfig('''
const SRC = "https://edge.test/premium61/index.m3u8";
const CHANNEL = "premium61";
'''),
        isNull,
      );
      expect(
        parseDlhdLoaderConfig('''
const SRC = "https://edge.test/premium61/index.m3u8";
const EDGE = "https://edge.test";
'''),
        isNull,
      );
      expect(parseDlhdLoaderConfig('<html><body></body></html>'), isNull);
    });

    test('rejects an edge on another origin', () {
      expect(
        parseDlhdLoaderConfig('''
const SRC = "https://edge.test/premium61/index.m3u8";
const EDGE = "https://other.test";
const CHANNEL = "premium61";
'''),
        isNull,
      );
    });

    test('rejects a non-HTTP source and an empty channel', () {
      expect(
        parseDlhdLoaderConfig('''
const SRC = "ftp://edge.test/premium61/index.m3u8";
const EDGE = "https://edge.test";
const CHANNEL = "premium61";
'''),
        isNull,
      );
      expect(
        parseDlhdLoaderConfig('''
const SRC = "https://edge.test/premium61/index.m3u8";
const EDGE = "https://edge.test";
const CHANNEL = "";
'''),
        isNull,
      );
    });

    test('ignores the LiveLoader class declaration', () {
      // The page's own script declares `class LiveLoader{...}` — a
      // JavaScript class, not a DOM div. It must neither build nor break
      // the config: constants decide.
      expect(
        parseDlhdLoaderConfig('''
class LiveLoader{constructor(){}}
const SRC = "https://edge.test/premium61/index.m3u8";
const EDGE = "https://edge.test";
const CHANNEL = "premium61";
'''),
        isNotNull,
      );
      expect(
        parseDlhdLoaderConfig('class LiveLoader{}'),
        isNull,
      );
    });
  });
  group('parseDlhdLoaderConfigJson', () {
    test('accepts the bridge JSON for the live page values', () {
      final config = parseDlhdLoaderConfigJson(_realLoaderConfigJson);
      expect(config, isNotNull);
      expect(config!.source.toString(),
          'https://edge.test/premium61/index.m3u8');
      expect(config.edge.toString(), 'https://edge.test');
      expect(config.channel, 'premium61');
    });

    test('rejects malformed JSON and non-object JSON', () {
      expect(parseDlhdLoaderConfigJson('not json'), isNull);
      expect(parseDlhdLoaderConfigJson(''), isNull);
      expect(parseDlhdLoaderConfigJson('["a","b"]'), isNull);
      expect(parseDlhdLoaderConfigJson('"just a string"'), isNull);
    });

    test('rejects a missing or non-string field', () {
      expect(
        parseDlhdLoaderConfigJson(
          '{"edge":"https://edge.test","channel":"premium61"}',
        ),
        isNull,
      );
      expect(
        parseDlhdLoaderConfigJson(
          '{"src":"https://edge.test/premium61/index.m3u8",'
          '"edge":"https://edge.test","channel":61}',
        ),
        isNull,
      );
    });

    test('rejects values that fail the shared validation', () {
      // Foreign-origin edge.
      expect(
        parseDlhdLoaderConfigJson(
          '{"src":"https://edge.test/premium61/index.m3u8",'
          '"edge":"https://other.test","channel":"premium61"}',
        ),
        isNull,
      );
      // Non-HTTP source.
      expect(
        parseDlhdLoaderConfigJson(
          '{"src":"ftp://edge.test/premium61/index.m3u8",'
          '"edge":"https://edge.test","channel":"premium61"}',
        ),
        isNull,
      );
      // Empty channel.
      expect(
        parseDlhdLoaderConfigJson(
          '{"src":"https://edge.test/premium61/index.m3u8",'
          '"edge":"https://edge.test","channel":""}',
        ),
        isNull,
      );
    });
  });
}

/// The live embed page's shape, as fetched from the sandbox during the
/// beta102 build: loader constants only, no LiveLoader div anywhere, no
/// playlist-token literal — the page's scripts are external files, so
/// their text is not in the HTML.
const String _realEmbedHtml = '''
<html><head><title>premium61</title></head><body>
<script src="daddy.min.js"></script>
<script>
const SRC = "https://edge.test/premium61/index.m3u8";
const EDGE = "https://edge.test";
const CHANNEL = "premium61";
</script>
</body></html>
''';

/// What the bridge returns for the same page (beta103): the three
/// constants as a ~150-byte JSON — the page's whole HTML is never read.
const String _realLoaderConfigJson =
    '{"src":"https://edge.test/premium61/index.m3u8",'
    '"edge":"https://edge.test","channel":"premium61"}';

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
