import 'dart:convert';
import 'dart:io';

import 'package:flixquest/services/daddylive_service.dart';
import 'package:flixquest/services/kaveri_service.dart';
import 'package:flixquest/services/live_tv_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Kaveri tests. Fixtures are raw encrypted snapshots of the operator's
/// live files, captured 2026-11-25 (no key material — the key lives only in
/// the service, as in the operator's own client).
const _fixtureDir = 'test/fixtures/kaveri';

String _fixture(String name) =>
    File('$_fixtureDir/$name').readAsStringSync();

/// Serves the fixtures by path: app config, events, the timestamped sports
/// file, and any per-event / per-channel link file.
http.Client _fixtureClient() => MockClient((request) async {
      final path = request.url.path;
      if (path == '/app.txt') return http.Response(_fixture('app.txt'), 200);
      if (path == '/events.txt') {
        return http.Response(_fixture('events.txt'), 200);
      }
      if (path.startsWith('/channels/')) {
        return http.Response(_fixture('sports.txt'), 200);
      }
      return http.Response(_fixture('linkfile.txt'), 200);
    });

KaveriService _service({http.Client? client, bool enabled = true}) =>
    KaveriService(
      apiHost: () => 'https://kaveri.test',
      enabled: () => enabled,
      client: client ?? _fixtureClient(),
    );

/// The `event` / `channel` JSON string inside one fixture entry.
Map<String, dynamic> _inner(Map<String, dynamic> entry, String key) =>
    jsonDecode(entry[key] as String) as Map<String, dynamic>;

String _id(String kind, String linksPath) {
  final encoded =
      base64Url.encode(utf8.encode(linksPath)).replaceAll('=', '');
  return '${KaveriService.idPrefix}$kind:$encoded';
}

void main() {
  group('decryptKaveriBody', () {
    test('decrypts the live events snapshot', () {
      final decoded = jsonDecode(decryptKaveriBody(_fixture('events.txt')));
      expect(decoded, isA<List>());
      final events = decoded as List;
      expect(events, isNotEmpty);
      final first = _inner(events.first as Map<String, dynamic>, 'event');
      expect(first['eventName'], isA<String>());
      expect(first['eventName'], isNotEmpty);
      expect(first['date'], isA<String>());
    });

    test('decrypts the live app config snapshot', () {
      final decoded = jsonDecode(decryptKaveriBody(_fixture('app.txt')));
      expect(decoded, isA<List>());
      final config = (decoded as List).first as Map<String, dynamic>;
      final slug = config['sports_slug'] as String?;
      expect(slug, isNotNull);
      expect(slug, startsWith('channels/'));
    });

    test('decrypts the live sports snapshot', () {
      final decoded = jsonDecode(decryptKaveriBody(_fixture('sports.txt')));
      expect(decoded, isA<List>());
      final channels = decoded as List;
      expect(channels, isNotEmpty);
      final first = _inner(
        channels.first as Map<String, dynamic>,
        'channel',
      );
      expect(first['name'], isA<String>());
      expect(first['name'], isNotEmpty);
      expect(first['links'], isA<String>());
    });

    test('decrypts the live link-file snapshot', () {
      final decoded = jsonDecode(decryptKaveriBody(_fixture('linkfile.txt')));
      expect(decoded, isA<List>());
      final links = decoded as List;
      expect(links, isNotEmpty);
      final first = links.first as Map<String, dynamic>;
      expect(first['link'], isA<String>());
      expect((first['link'] as String), isNotEmpty);
    });

    test('passes plain JSON through unchanged', () {
      const plain = '{"a": 1}';
      expect(decryptKaveriBody(plain), plain);
      expect(decryptKaveriBody('  [1, 2]  '), '[1, 2]');
    });

    test('throws on input that does not decrypt', () {
      expect(() => decryptKaveriBody('!!!not-a-payload!!!'), throwsA(anything));
      expect(() => decryptKaveriBody('AAAA'), throwsA(anything));
    });
  });

  group('splitKaveriUrl', () {
    test('splits a URL with a user-agent suffix into headers', () {
      final split = splitKaveriUrl(
        'https://example.test/stream.m3u8|user-agent=Mozilla%2F5.0&referer=https%3A%2F%2Fexample.test%2F',
      );
      expect(split.url, 'https://example.test/stream.m3u8');
      expect(split.headers['User-Agent'], 'Mozilla/5.0');
      expect(split.headers['Referer'], 'https://example.test/');
    });

    test('a plain URL has no headers', () {
      final split = splitKaveriUrl('https://example.test/stream.mpd');
      expect(split.url, 'https://example.test/stream.mpd');
      expect(split.headers, isEmpty);
    });
  });

  group('kill-switch', () {
    test('off returns an empty catalog without touching the network', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('', 500);
      });
      final catalog =
          await _service(client: client, enabled: false).getCatalog();
      expect(catalog.channels, isEmpty);
      expect(catalog.epg.days, isEmpty);
      expect(calls, 0);
    });

    test('off makes getStream fail fast', () async {
      final service = _service(enabled: false);
      await expectLater(
        service.getStream('kaveri:event:AAAA'),
        throwsA(isA<DaddyLiveException>()),
      );
    });
  });

  group('server failure', () {
    test('a dead server fails the catalog with a friendly error', () async {
      final client = MockClient((_) async => http.Response('down', 500));
      final service = _service(client: client);
      await expectLater(
        service.getCatalog(),
        throwsA(isA<DaddyLiveException>()),
      );
    });

    test('a dead server fails stream resolution the same way', () async {
      final client = MockClient((_) async => http.Response('down', 500));
      final service = _service(client: client);
      await expectLater(
        service.getStream('kaveri:event:AAAA'),
        throwsA(isA<DaddyLiveException>()),
      );
    });
  });

  group('catalog from the fixtures', () {
    test('sports channels load with kaveri ids', () async {
      final catalog = await _service().getCatalog();
      expect(catalog.channels, isNotEmpty);
      for (final channel in catalog.channels) {
        expect(channel.id, startsWith('kaveri:channel:'));
        expect(channel.name, isNotEmpty);
      }
      expect(catalog.categories, contains('Sports'));
    });

    test('EPG days stay inside the today/tomorrow/day-after window', () async {
      final catalog = await _service().getCatalog();
      final now = DateTime.now().toUtc();
      final today = DateTime.utc(now.year, now.month, now.day);
      final lastDay = today.add(const Duration(days: 2));

      var shown = 0;
      for (final day in catalog.epg.days) {
        for (final category in day.categories) {
          for (final event in category.events) {
            shown++;
            final startsAt = event.startsAt;
            expect(startsAt, isNotNull);
            final eventDay = DateTime.utc(
              startsAt!.year,
              startsAt.month,
              startsAt.day,
            );
            expect(eventDay.isBefore(today), isFalse);
            expect(eventDay.isAfter(lastDay), isFalse);
            expect(event.channels, isNotEmpty);
            expect(
              event.channels.first.id,
              startsWith('kaveri:event:'),
            );
          }
        }
      }

      // The same window counted straight from the fixture must agree.
      final raw =
          jsonDecode(decryptKaveriBody(_fixture('events.txt'))) as List;
      var expected = 0;
      for (final item in raw.whereType<Map<String, dynamic>>()) {
        final eventJson = _inner(item, 'event');
        if (eventJson['visible'] == false) continue;
        final links = (eventJson['links'] as String?)?.trim() ?? '';
        if (links.isEmpty) continue;
        final date = (eventJson['date'] as String?) ?? '';
        final parts = date.split('/');
        if (parts.length != 3) continue;
        final day = DateTime.utc(
          int.tryParse(parts[2]) ?? 0,
          int.tryParse(parts[1]) ?? 0,
          int.tryParse(parts[0]) ?? 0,
        );
        if (day.isBefore(today) || day.isAfter(lastDay)) continue;
        final time = (eventJson['time'] as String?) ?? '';
        if (time.split(':').length < 2) continue;
        expected++;
      }
      expect(shown, expected);
    });
  });

  group('getStream from the fixtures', () {
    test('an event resolves to a ClearKey stream with variants', () async {
      final raw =
          jsonDecode(decryptKaveriBody(_fixture('events.txt'))) as List;
      final first = _inner(raw.first as Map<String, dynamic>, 'event');
      final linksPath = first['links'] as String;
      final service = _service();
      final stream = await service.getStream(_id('event', linksPath));

      expect(stream.url, isNotEmpty);
      expect(stream.mediaType, isIn(<String>['hls', 'dash']));
      // The fixture link file's first link carries a kid:key pair.
      expect(stream.clearKey, isNotNull);
      expect(stream.clearKey, contains(':'));
      expect(stream.variants, isNotEmpty);
      expect(stream.variants.first.url, stream.url);

      final linkFile =
          jsonDecode(decryptKaveriBody(_fixture('linkfile.txt'))) as List;
      expect(stream.variants.length, linkFile.length);
    });

    test('a sports channel resolves to a stream', () async {
      final raw =
          jsonDecode(decryptKaveriBody(_fixture('sports.txt'))) as List;
      final first = _inner(raw.first as Map<String, dynamic>, 'channel');
      final linksPath = first['links'] as String;
      final service = _service();
      final stream = await service.getStream(_id('channel', linksPath));
      expect(stream.url, isNotEmpty);
      expect(stream.variants, isNotEmpty);
    });

    test('a foreign id fails with a friendly error', () async {
      final service = _service();
      await expectLater(
        service.getStream('daddylive:123'),
        throwsA(isA<DaddyLiveException>()),
      );
      await expectLater(
        service.getStream('kaveri:event:!!!'),
        throwsA(isA<DaddyLiveException>()),
      );
    });
  });

  group('LiveTvSource wiring', () {
    test('kaveri ids route to kaveri', () {
      expect(
        LiveTvSource.forChannel('kaveri:event:AAAA'),
        LiveTvSource.kaveri,
      );
      expect(
        LiveTvSource.forChannel('kaveri:channel:AAAA'),
        LiveTvSource.kaveri,
      );
    });

    test('the picker hides kaveri while the kill-switch is off', () {
      expect(
        LiveTvSource.available(kaveriEnabled: false),
        isNot(contains(LiveTvSource.kaveri)),
      );
      expect(
        LiveTvSource.available(kaveriEnabled: true),
        contains(LiveTvSource.kaveri),
      );
      expect(
        LiveTvSource.available(kaveriEnabled: false),
        containsAll(<LiveTvSource>[
          LiveTvSource.daddyLive,
          LiveTvSource.ntv,
          LiveTvSource.ganga,
        ]),
      );
    });

    test('the default host is the updated https URL without double slashes', () async {
      expect(
        KaveriService.defaultApiHost,
        'https://sueugeuisjetegejeid.shop/',
      );
      final uri = Uri.parse(KaveriService.defaultApiHost);
      expect(uri.scheme, 'https');
      expect(uri.host, 'sueugeuisjetegejeid.shop');

      final requestedUrls = <Uri>[];
      final service = KaveriService(
        apiHost: () => KaveriService.defaultApiHost,
        enabled: () => true,
        client: MockClient((request) async {
          requestedUrls.add(request.url);
          final path = request.url.path;
          if (path == '/app.txt') return http.Response(_fixture('app.txt'), 200);
          if (path == '/events.txt') {
            return http.Response(_fixture('events.txt'), 200);
          }
          if (path.startsWith('/channels/')) {
            return http.Response(_fixture('sports.txt'), 200);
          }
          return http.Response(_fixture('linkfile.txt'), 200);
        }),
      );
      await service.getCatalog();
      expect(requestedUrls, isNotEmpty);
      expect(
        requestedUrls.any(
          (u) => u.toString() == '${KaveriService.defaultApiHost}app.txt',
        ),
        isTrue,
      );
      for (final requested in requestedUrls) {
        expect(requested.toString().contains('//app.txt'), isFalse);
        expect(requested.path.contains('//'), isFalse);
      }
    });
  });
}
