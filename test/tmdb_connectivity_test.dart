import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/api/endpoints.dart';
import 'package:flixquest/constants/api_constants.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/preferences/setting_preferences.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/services/tmdb_connectivity.dart';
import 'package:flixquest/services/tmdb_endpoints.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The single-endpoint list the pre-chain tests run against: one healthy
/// endpoint on the local server. Chain tests build their own lists.
List<TmdbEndpoint> _testEndpoints(_Network network) => <TmdbEndpoint>[
      TmdbEndpoint(
          id: 'test',
          apiBase: '${network.base}/direct/3',
          imageBase: '${network.base}/direct/im/'),
    ];

/// Actual HTTP dependencies, with independently controllable direct and proxy
/// responses. No request is sent to TMDB or to a paid proxy.
class _Network {
  late HttpServer server;
  bool blocked = false;
  int blockedStatus = 451;
  bool recoverAfterDirectFailure = false;
  bool proxyDown = false;
  bool offline = false;
  bool deadEndpoints = true;
  int directStatus = 200;
  int proxyChecks = 0;
  int directChecks = 0;
  int proxyRequests = 0;
  int directRequests = 0;
  Completer<void>? holdDirect;
  Completer<void>? holdProxy;
  Completer<void>? proxyCheckStarted;
  Completer<void>? holdTitle;
  String get base => 'http://127.0.0.1:${server.port}';
  String get proxy => '$base/proxy';
  String get title => '$base/direct/3/movie/1';
  Uri get configuration => Uri.parse('$base/direct/3/configuration');

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final proxied = request.uri.path == '/proxy';
      final destination = proxied
          ? Uri.parse(request.uri.queryParameters['destination']!)
          : request.uri;
      final check = destination.path.endsWith('/configuration');
      if (proxied) {
        check ? proxyChecks++ : proxyRequests++;
      } else {
        check ? directChecks++ : directRequests++;
      }
      if (proxied && check) {
        proxyCheckStarted?.complete();
        if (holdProxy != null) await holdProxy!.future;
      }
      if (!proxied && check && holdDirect != null) {
        await holdDirect!.future;
      }
      if (!proxied && !check && holdTitle != null) {
        await holdTitle!.future;
      }
      if (offline || (proxied && proxyDown)) {
        request.response.statusCode = 503;
        request.response.write('offline');
      } else if (!proxied &&
          deadEndpoints &&
          request.uri.path.startsWith('/dead')) {
        // A worker that hit its daily limit: 429 with Cloudflare's
        // plain-text "error code: 1027" body, not TMDB JSON.
        request.response.statusCode = 429;
        request.response.write('error code: 1027');
      } else if (!proxied && blocked) {
        request.response.statusCode = blockedStatus;
        request.response.write('<html>Blocked by ISP</html>');
        if (recoverAfterDirectFailure) blocked = false;
      } else {
        request.response.statusCode = proxied ? 200 : directStatus;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(directStatus == 200 || proxied
            ? (check ? {'images': <String, dynamic>{}} : {'id': 1})
            : {'success': false, 'status_code': 7}));
      }
      await request.response.close();
    });
  }
}

void main() {
  late _Network network;
  late TmdbConnectivity connectivity;
  late TmdbConnectivity original;
  late DateTime now;
  late bool hasNetwork;

  setUp(() async {
    network = _Network();
    await network.start();
    now = DateTime(2026, 10, 21);
    hasNetwork = true;
    connectivity = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (_) => network.configuration,
      endpoints: _testEndpoints(network),
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    original = TmdbConnectivity.instance;
    TmdbConnectivity.instance = connectivity;
    SharedPreferences.setMockInitialValues({});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  tearDown(() async {
    connectivity.dispose();
    TmdbConnectivity.instance = original;
    TmdbEndpointState.instance.reset();
    await network.server.close(force: true);
  });

  test('no network never probes TMDB or the paid proxy', () async {
    hasNetwork = false;
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isFalse);
    expect(network.directChecks, 0);
    expect(network.proxyChecks, 0);
    expect(network.proxyRequests, 0);
  });

  test('Wi-Fi without internet does not authorize proxy mode', () async {
    // The interface is connected, but neither route can return TMDB data.
    network.offline = true;
    final modes = <bool>[];
    connectivity.addListener(() => modes.add(connectivity.proxyEnabled));
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isFalse);
    expect(modes, isEmpty);
    expect(network.proxyChecks, 1);
    expect(network.proxyRequests, 0);
  });

  test(
      'a failure that recovers during the check still trusts the proven proxy',
      () async {
    // Option 1 (Nov 8, 2026): once the backup proxy proves it works, the
    // check trusts it and no longer re-probes direct — that re-probe was a
    // wasted round trip. Even if direct recovers mid-check, proxy mode is
    // enabled here; direct is retried at the 5-minute healthy recheck
    // ('active proxy periodically retries direct access' test).
    network.blocked = true;
    network.recoverAfterDirectFailure = true;
    final modes = <bool>[];
    connectivity.addListener(() => modes.add(connectivity.proxyEnabled));
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isTrue);
    expect(modes, [true]);
    expect(network.directChecks, 1);
    expect(network.proxyChecks, 1);
    expect(network.proxyRequests, 0);
  });

  test('network loss invalidates a successful proxy response in flight',
      () async {
    network.blocked = true;
    network.holdProxy = Completer<void>();
    network.proxyCheckStarted = Completer<void>();
    final modes = <bool>[];
    connectivity.addListener(() => modes.add(connectivity.proxyEnabled));
    final checking = connectivity.check(network.proxy);
    await network.proxyCheckStarted!.future;
    hasNetwork = false;
    connectivity.updateNetworkAvailability(false);
    network.holdProxy!.complete();
    await checking;
    expect(connectivity.proxyEnabled, isFalse);
    expect(modes, isEmpty);
    expect(network.proxyRequests, 0);
  });

  test('disconnect clears active proxy mode and reconnect rechecks it',
      () async {
    network.blocked = true;
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isTrue);
    hasNetwork = false;
    connectivity.updateNetworkAvailability(false);
    expect(connectivity.proxyEnabled, isFalse);
    final proxyChecks = network.proxyChecks;
    await connectivity.check(network.proxy);
    expect(network.proxyChecks, proxyChecks);
    hasNetwork = true;
    network.blocked = false;
    connectivity.updateNetworkAvailability(true);
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isFalse);
    expect(network.proxyChecks, proxyChecks);
  });

  test('healthy startup checks once without using the proxy', () async {
    await Future.wait(
        List.generate(8, (_) => connectivity.check(network.proxy)));
    expect(connectivity.proxyEnabled, isFalse);
    expect(network.directChecks, 1);
    expect(network.proxyChecks, 0);
  });

  test('blocked startup enables the proxy only after verifying it', () async {
    network.blocked = true;
    final settings = SettingsProvider();
    addTearDown(settings.dispose);
    await Future.wait(
        List.generate(8, (_) => connectivity.check(network.proxy)));
    expect(settings.enableProxy, isTrue);
    expect(sharedPrefsSingleton.getBool(SettingsPreferences.USE_PROXY), isTrue);
    // Option 1: one direct probe only — the old second probe (re-probing
    // direct after the proxy proved it works) is gone.
    expect(network.directChecks, 1);
    expect(network.proxyChecks, 1);
    final response = await connectivity.get(network.title, network.proxy);
    expect(jsonDecode(response.body)['id'], 1);
    expect(network.proxyRequests, 1);
    expect(network.directRequests, 0);
  });

  test('an interrupted request transparently retries through the proxy',
      () async {
    await connectivity.check(network.proxy);
    network.blocked = true;
    final responses = await Future.wait(List.generate(
        6, (_) => connectivity.get(network.title, network.proxy)));
    expect(responses.every((r) => r.statusCode == 200), isTrue);
    expect(connectivity.proxyEnabled, isTrue);
    // Option 1: healthy startup probe (1) + one failed direct probe on the
    // retry check (1). The old re-probe after proxy success is gone.
    expect(network.directChecks, 2);
    expect(network.proxyChecks, 1);
    expect(network.proxyRequests, 6);
  });

  test('offline or a broken proxy never enables proxy mode', () async {
    network.offline = true;
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isFalse);
    await connectivity.check(network.proxy);
    expect(network.directChecks, 1);
    expect(network.proxyChecks, 1);
    network.offline = false;
    network.blocked = true;
    network.proxyDown = true;
    await connectivity.check(network.proxy, networkChanged: true);
    expect(connectivity.proxyEnabled, isFalse);
  });

  test('timeouts are bounded and do not leave pending shared checks', () async {
    network.holdDirect = Completer<void>();
    network.proxyDown = true;
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isFalse);
    expect(network.proxyChecks, 1);
    network.holdDirect!.complete();
    await connectivity.check(network.proxy, networkChanged: true);
    expect(network.directChecks, 2);
    expect(connectivity.proxyEnabled, isFalse);
  });

  for (final status in [401, 403, 404, 429, 500]) {
    test('TMDB API error $status does not enable the proxy', () async {
      network.directStatus = status;
      await connectivity.check(network.proxy);
      final response = await connectivity.get(network.title, network.proxy);
      expect(response.statusCode, status);
      expect(connectivity.proxyEnabled, isFalse);
      expect(network.proxyChecks, 0);
      expect(network.proxyRequests, 0);
    });
  }

  test('a network change restores direct mode when TMDB becomes reachable',
      () async {
    network.blocked = true;
    await connectivity.check(network.proxy);
    network.blocked = false;
    await connectivity.check(network.proxy, networkChanged: true);
    expect(connectivity.proxyEnabled, isFalse);
    expect(network.proxyChecks, 1);
    final response = await connectivity.get(network.title, network.proxy);
    expect(response.statusCode, 200);
    expect(network.directRequests, 1);
  });

  test('active proxy periodically retries direct access to reduce fees',
      () async {
    network.blocked = true;
    await connectivity.check(network.proxy);
    network.blocked = false;
    now = now.add(const Duration(minutes: 6));
    await connectivity.get(network.title, network.proxy);
    expect(connectivity.proxyEnabled, isFalse);
    expect(network.directRequests, 1);
    expect(network.proxyRequests, 0);
  });

  test('turning off wins over concurrent checks and lasts for the session',
      () async {
    network.blocked = true;
    await connectivity.check(network.proxy);
    final settings = SettingsProvider();
    addTearDown(settings.dispose);
    network.holdDirect = Completer<void>();
    final pending = connectivity.check(network.proxy, networkChanged: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    settings.disableTmdbProxy();
    network.holdDirect!.complete();
    await pending;
    await connectivity.check(network.proxy, networkChanged: true);
    final response = await connectivity.get(network.title, network.proxy);
    expect(response.statusCode, 451);
    expect(settings.enableProxy, isFalse);
    expect(network.proxyChecks, 1);
    expect(network.proxyRequests, 0);
    expect(
        sharedPrefsSingleton.getBool(SettingsPreferences.USE_PROXY), isFalse);
  });

  for (final status in [200, 403, 451]) {
    test('HTML block page with status $status triggers fallback', () async {
      network.blocked = true;
      network.blockedStatus = status;
      final response = await connectivity.get(network.title, network.proxy);
      expect(response.statusCode, 200);
      expect(connectivity.proxyEnabled, isTrue);
    });
  }

  test('a refused connection triggers a checked proxy retry', () async {
    final closedServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = closedServer.port;
    await closedServer.close(force: true);
    network.blocked = true;
    final response = await connectivity.get(
        'http://127.0.0.1:$closedPort/3/movie/1', network.proxy);
    expect(response.statusCode, 200);
    expect(connectivity.proxyEnabled, isTrue);
    expect(network.proxyRequests, 1);
  });

  test('first-launch requests use proxy config arriving during the check',
      () async {
    var configuredProxy = '';
    connectivity.proxyUrlSource = () => configuredProxy;
    network.blocked = true;
    network.holdDirect = Completer<void>();
    final startup = connectivity.check('');
    final request = connectivity.get(network.title, '');
    configuredProxy = network.proxy;
    network.holdDirect!.complete();
    await startup;
    final response = await request;
    expect(response.statusCode, 200);
    expect(connectivity.proxyEnabled, isTrue);
    expect(network.proxyChecks, 1);
    expect(network.proxyRequests, 1);
  });

  test('legacy manually enabled preferences do not enable proxy on launch',
      () async {
    await sharedPrefsSingleton.setBool(SettingsPreferences.USE_PROXY, true);
    final settings = SettingsProvider();
    addTearDown(settings.dispose);
    await settings.getUseProxyMode();
    expect(settings.enableProxy, isFalse);
    expect(
        sharedPrefsSingleton.getBool(SettingsPreferences.USE_PROXY), isFalse);
    expect(network.proxyChecks, 0);
  });

  test(
      'beta100: a request fires immediately while the startup check is in flight',
      () async {
    // The old gate parked every request behind the in-flight check; the
    // home feed then waited up to 8s before its first request left.
    // Now the request fires at once on the last-known route (direct) and
    // only the retry waits for the check, when the direct attempt fails.
    network.blocked = true;
    network.holdDirect = Completer<void>();
    final startup = connectivity.check(network.proxy);
    final request = connectivity.get(network.title, network.proxy);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(network.directRequests, 1,
        reason: 'the optimistic send must already have fired');
    network.holdDirect!.complete();
    await startup;
    final response = await request;
    expect(response.statusCode, 200);
    expect(connectivity.proxyEnabled, isTrue);
    expect(network.proxyChecks, 1);
    expect(network.proxyRequests, 1);
  });

  test('beta100: a persisted proxy verdict seeds a fresh instance', () async {
    network.blocked = true;
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isTrue);
    final directChecks = network.directChecks;
    final proxyChecks = network.proxyChecks;
    final fresh = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (_) => network.configuration,
      endpoints: _testEndpoints(network),
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(fresh.dispose);
    final response = await fresh.get(network.title, network.proxy);
    expect(response.statusCode, 200);
    expect(fresh.proxyEnabled, isTrue);
    expect(network.proxyRequests, 1);
    expect(network.directChecks, directChecks,
        reason: 'a fresh verdict must not re-probe within the window');
    expect(network.proxyChecks, proxyChecks);
  });

  test('beta100: a stale persisted verdict is ignored', () async {
    network.blocked = true;
    await connectivity.check(network.proxy);
    expect(connectivity.proxyEnabled, isTrue);
    final directChecks = network.directChecks;
    now = now.add(const Duration(minutes: 6));
    network.blocked = false;
    final fresh = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (_) => network.configuration,
      endpoints: _testEndpoints(network),
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(fresh.dispose);
    final response = await fresh.get(network.title, network.proxy);
    expect(response.statusCode, 200);
    expect(fresh.proxyEnabled, isFalse);
    expect(network.directRequests, 1);
    expect(network.proxyRequests, 0);
    expect(network.directChecks, directChecks,
        reason: 'no check runs when the direct attempt succeeds');
  });

  test(
      'beta100: without a verdict the first attempt fails fast to the proxy',
      () async {
    // A hanging direct route must fail over on the check timeout (50ms
    // here), not hang on the 2000ms request timeout.
    final capped = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (_) => network.configuration,
      endpoints: _testEndpoints(network),
      now: () => now,
      checkTimeout: const Duration(milliseconds: 50),
      requestTimeout: const Duration(milliseconds: 2000),
    );
    addTearDown(capped.dispose);
    network.blocked = true;
    network.holdTitle = Completer<void>();
    final stopwatch = Stopwatch()..start();
    final response = await capped.get(network.title, network.proxy);
    network.holdTitle!.complete();
    expect(response.statusCode, 200);
    expect(capped.proxyEnabled, isTrue);
    expect(network.proxyRequests, 1);
    expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 1000)),
        reason: 'failover must take ~the check timeout, not the request one');
  });

  test('beta128: a worker-limit 429 falls through to the next endpoint',
      () async {
    // The primary answers every probe with the worker's plain-text limit
    // body; the secondary is healthy. The check must switch the route —
    // API and image bases together — and the request must succeed on the
    // secondary with no proxy involved.
    final chain = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (e) => Uri.parse('${e.apiBase}/configuration'),
      endpoints: <TmdbEndpoint>[
        TmdbEndpoint(
            id: 'primary',
            apiBase: '${network.base}/dead/3',
            imageBase: '${network.base}/dead/im/'),
        TmdbEndpoint(
            id: 'secondary',
            apiBase: '${network.base}/direct/3',
            imageBase: '${network.base}/direct/im/'),
      ],
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(chain.dispose);
    await chain.check(network.proxy);
    expect(TmdbEndpointState.instance.current.id, 'secondary');
    expect(TMDB_API_BASE_URL, '${network.base}/direct/3');
    expect(TMDB_BASE_IMAGE_URL, '${network.base}/direct/im/');
    final response = await chain.get(network.title, network.proxy);
    expect(response.statusCode, 200);
    expect(chain.proxyEnabled, isFalse);
    expect(network.proxyChecks, 0);
    expect(network.proxyRequests, 0);
  });

  test('beta128: a 429 on a live request switches endpoint and retries',
      () async {
    // No check has run: the first attempt goes to the primary and gets
    // the worker-limit 429, which must now count as a route failure —
    // the check switches to the secondary and the retry succeeds there.
    final chain = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (e) => Uri.parse('${e.apiBase}/configuration'),
      endpoints: <TmdbEndpoint>[
        TmdbEndpoint(
            id: 'primary',
            apiBase: '${network.base}/dead/3',
            imageBase: '${network.base}/dead/im/'),
        TmdbEndpoint(
            id: 'secondary',
            apiBase: '${network.base}/direct/3',
            imageBase: '${network.base}/direct/im/'),
      ],
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(chain.dispose);
    final response = await chain.get(network.title, network.proxy);
    expect(response.statusCode, 200);
    expect(TmdbEndpointState.instance.current.id, 'secondary');
    expect(chain.proxyEnabled, isFalse);
    expect(network.proxyRequests, 0);
  });

  test('beta128: a persisted endpoint verdict seeds a fresh instance',
      () async {
    final chain = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (e) => Uri.parse('${e.apiBase}/configuration'),
      endpoints: <TmdbEndpoint>[
        TmdbEndpoint(
            id: 'primary',
            apiBase: '${network.base}/dead/3',
            imageBase: '${network.base}/dead/im/'),
        TmdbEndpoint(
            id: 'secondary',
            apiBase: '${network.base}/direct/3',
            imageBase: '${network.base}/direct/im/'),
      ],
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(chain.dispose);
    await chain.check(network.proxy);
    expect(TmdbEndpointState.instance.current.id, 'secondary');
    final directChecks = network.directChecks;
    final fresh = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (e) => Uri.parse('${e.apiBase}/configuration'),
      endpoints: <TmdbEndpoint>[
        TmdbEndpoint(
            id: 'primary',
            apiBase: '${network.base}/dead/3',
            imageBase: '${network.base}/dead/im/'),
        TmdbEndpoint(
            id: 'secondary',
            apiBase: '${network.base}/direct/3',
            imageBase: '${network.base}/direct/im/'),
      ],
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(fresh.dispose);
    final response = await fresh.get(network.title, network.proxy);
    expect(response.statusCode, 200);
    expect(TmdbEndpointState.instance.current.id, 'secondary');
    expect(network.directChecks, directChecks,
        reason: 'a fresh verdict must not re-probe within the window');
  });

  test('beta128: the route returns to the primary when it recovers',
      () async {
    // First check with the primary dead: the route moves to the
    // secondary. Once the primary answers again (its daily limit
    // resets) and the healthy verdict expires, the next check must
    // move the route back — a fallback must not become the primary
    // forever after one outage.
    final chain = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (e) => Uri.parse('${e.apiBase}/configuration'),
      endpoints: <TmdbEndpoint>[
        TmdbEndpoint(
            id: 'primary',
            apiBase: '${network.base}/dead/3',
            imageBase: '${network.base}/dead/im/'),
        TmdbEndpoint(
            id: 'secondary',
            apiBase: '${network.base}/direct/3',
            imageBase: '${network.base}/direct/im/'),
      ],
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(chain.dispose);
    await chain.check(network.proxy);
    expect(TmdbEndpointState.instance.current.id, 'secondary');
    network.deadEndpoints = false;
    now = now.add(const Duration(minutes: 6));
    await chain.check(network.proxy);
    expect(TmdbEndpointState.instance.current.id, 'primary');
    expect(TMDB_API_BASE_URL, '${network.base}/dead/3');
  });

  test('beta128: when every endpoint is dead the generic proxy still works',
      () async {
    // Both endpoints answer the limit body; the check must fall through
    // to the user's generic proxy, which fetches TMDB directly.
    final chain = TmdbConnectivity(
      hasNetwork: () async => hasNetwork,
      probeUriFor: (e) => Uri.parse('${e.apiBase}/configuration'),
      endpoints: <TmdbEndpoint>[
        TmdbEndpoint(
            id: 'primary',
            apiBase: '${network.base}/dead/3',
            imageBase: '${network.base}/dead/im/'),
        TmdbEndpoint(
            id: 'secondary',
            apiBase: '${network.base}/dead2/3',
            imageBase: '${network.base}/dead2/im/'),
      ],
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(chain.dispose);
    await chain.check(network.proxy);
    expect(chain.proxyEnabled, isTrue);
    final response = await chain.get(network.title, network.proxy);
    expect(response.statusCode, 200);
    expect(network.proxyRequests, 1);
  });

  test('beta149: live chain is direct, direct2, cloudflare, cloudflare2 with no Deno',
      () {
    expect(
        tmdbEndpoints.map((e) => e.id).toList(),
        ['direct', 'direct2', 'cloudflare', 'cloudflare2']);
    expect(tmdbEndpoints.any((e) => e.id == 'deno'), isFalse);
    expect(tmdbEndpoints[0].apiBase, 'https://api.themoviedb.org/3');
    expect(tmdbEndpoints[0].imageBase, 'https://image.tmdb.org/t/p/');
    expect(tmdbEndpoints[1].apiBase, 'https://api.tmdb.org/3');
    expect(tmdbEndpoints[1].imageBase, 'https://image.tmdb.org/t/p/');
    expect(tmdbEndpoints[2].apiBase,
        'https://jiofix.aadilsamjeed.workers.dev/ab/3');
    expect(tmdbEndpoints[2].imageBase,
        'https://jiofix.aadilsamjeed.workers.dev/im/');
    expect(tmdbEndpoints[3].apiBase,
        'https://jiofix2.sanjidchelariofficial.workers.dev/ab/3');
    expect(tmdbEndpoints[3].imageBase,
        'https://jiofix2.sanjidchelariofficial.workers.dev/im/');
  });

  test(
      'beta149: tmdbApiKeyFor uses key 2 for api.tmdb.org and falls back to key 1',
      () {
    TMDB_API_KEY = 'test-key-1';
    TMDB_API_KEY_2 = 'test-key-2';
    addTearDown(() {
      TMDB_API_KEY = '';
      TMDB_API_KEY_2 = '';
    });

    expect(tmdbApiKeyFor(tmdbEndpoints[0]), 'test-key-1');
    expect(tmdbApiKeyFor(tmdbEndpoints[1]), 'test-key-2');
    expect(tmdbApiKeyFor(tmdbEndpoints[2]), 'test-key-1');
    expect(tmdbApiKeyFor(tmdbEndpoints[3]), 'test-key-1');

    TMDB_API_KEY_2 = '';
    expect(tmdbApiKeyFor(tmdbEndpoints[1]), 'test-key-1');
  });

  test('beta149: probe uses key 2 for api.tmdb.org mirror and key 1 elsewhere',
      () async {
    TMDB_API_KEY = 'test-key-1';
    TMDB_API_KEY_2 = 'test-key-2';
    addTearDown(() {
      TMDB_API_KEY = '';
      TMDB_API_KEY_2 = '';
    });

    final probed = <Uri>[];
    final chain = TmdbConnectivity(
      client: MockClient((request) async {
        probed.add(request.url);
        if (request.url.host == 'jiofix2.sanjidchelariofficial.workers.dev') {
          return http.Response(jsonEncode({'images': <String, dynamic>{}}), 200);
        }
        return http.Response('error code: 1027', 429);
      }),
      hasNetwork: () async => true,
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(chain.dispose);

    await chain.check('');

    expect(probed, <Uri>[
      Uri.parse('https://api.themoviedb.org/3/configuration?api_key=test-key-1'),
      Uri.parse('https://api.tmdb.org/3/configuration?api_key=test-key-2'),
      Uri.parse(
          'https://jiofix.aadilsamjeed.workers.dev/ab/3/configuration?api_key=test-key-1'),
      Uri.parse(
          'https://jiofix2.sanjidchelariofficial.workers.dev/ab/3/configuration?api_key=test-key-1'),
    ]);
    expect(TmdbEndpointState.instance.current.id, 'cloudflare2');
  });

  test('beta149: a route switch swaps api_key in the sent URL and Endpoints',
      () async {
    TMDB_API_KEY = 'test-key-1';
    TMDB_API_KEY_2 = 'test-key-2';
    addTearDown(() {
      TMDB_API_KEY = '';
      TMDB_API_KEY_2 = '';
    });

    var mirrorHealthy = true;
    final sent = <Uri>[];
    final chain = TmdbConnectivity(
      client: MockClient((request) async {
        sent.add(request.url);
        final host = request.url.host;
        if (host == 'api.themoviedb.org') {
          return http.Response('error code: 1027', 429);
        }
        if (host == 'api.tmdb.org') {
          if (!mirrorHealthy) {
            return http.Response('error code: 1027', 429);
          }
          if (request.url.path.endsWith('/configuration')) {
            return http.Response(
                jsonEncode({'images': <String, dynamic>{}}), 200);
          }
          return http.Response(jsonEncode({'results': <Object>[]}), 200);
        }
        if (host == 'jiofix.aadilsamjeed.workers.dev') {
          if (request.url.path.endsWith('/configuration')) {
            return http.Response(
                jsonEncode({'images': <String, dynamic>{}}), 200);
          }
          return http.Response(jsonEncode({'results': <Object>[]}), 200);
        }
        return http.Response('error code: 1027', 429);
      }),
      hasNetwork: () async => true,
      now: () => now,
      checkTimeout: const Duration(milliseconds: 150),
      requestTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(chain.dispose);

    // Built on direct (key 1), then route switches to direct2 (key 2).
    final initialUrl = Endpoints.popularMoviesUrl('en-US');
    expect(initialUrl, contains('https://api.themoviedb.org/3/movie/popular'));
    expect(initialUrl, contains('api_key=test-key-1'));

    final firstResponse = await chain.get(initialUrl, '');
    expect(firstResponse.statusCode, 200);
    expect(TmdbEndpointState.instance.current.id, 'direct2');
    expect(TMDB_API_BASE_URL, 'https://api.tmdb.org/3');
    expect(TMDB_BASE_IMAGE_URL, 'https://image.tmdb.org/t/p/');

    final retriedDirect2 = sent.last;
    expect(retriedDirect2.host, 'api.tmdb.org');
    expect(retriedDirect2.queryParameters['api_key'], 'test-key-2');
    expect(retriedDirect2.queryParameters['include_adult'], 'false');

    // New URLs built while direct2 is active already carry key 2.
    final mirrorUrl = Endpoints.popularMoviesUrl('en-US');
    expect(mirrorUrl, contains('https://api.tmdb.org/3/movie/popular'));
    expect(mirrorUrl, contains('api_key=test-key-2'));

    // Switching from direct2 to cloudflare swaps key 2 back to key 1.
    mirrorHealthy = false;
    final secondResponse = await chain.get(mirrorUrl, '');
    expect(secondResponse.statusCode, 200);
    expect(TmdbEndpointState.instance.current.id, 'cloudflare');
    final retriedCloudflare = sent.last;
    expect(retriedCloudflare.host, 'jiofix.aadilsamjeed.workers.dev');
    expect(retriedCloudflare.queryParameters['api_key'], 'test-key-1');
  });
}
