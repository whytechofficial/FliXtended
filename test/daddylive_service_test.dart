import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flixquest/services/daddylive_service.dart';
import 'package:flixquest/services/dlhd_browser_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('DaddyLiveService local DLHD resolution', () {
    test(
        'returns only Player 1 and defers other players until content advances',
        () async {
      final requests = <http.Request>[];
      final releaseBackup = Completer<void>();
      addTearDown(() {
        if (!releaseBackup.isCompleted) releaseBackup.complete();
      });
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.host == 'metadata.example' &&
              request.url.path == '/api/v2/dlhd/channels') {
            return _jsonResponse(<String, dynamic>{
              'success': true,
              'channels': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': '24',
                  'name': 'Test channel',
                  'watchUrl': 'https://dlhd.test/watch.php?id=24',
                },
              ],
            });
          }
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          switch (request.url.toString()) {
            case 'https://dlhd.test/watch.php?id=24':
              return http.Response('''
                <button class="btn player-btn" data-url="/stream/stream-24.php" title="PLAYER 1"></button>
                <button title='PLAYER 2' data-url='/cast/stream-24.php' class='player-btn btn'></button>
                <button class="player-btn" data-url="/watch/stream-24.php" title="PLAYER 3"></button>
              ''', 200);
            case 'https://dlhd.test/stream/stream-24.php':
              return http.Response(
                '<iframe src="https://one.embed.test/e/24"></iframe>',
                200,
              );
            case 'https://dlhd.test/cast/stream-24.php':
              return http.Response(
                '<iframe src="https://two.embed.test/e/24"></iframe>',
                200,
              );
            case 'https://dlhd.test/watch/stream-24.php':
              return http.Response(
                '<iframe src="https://three.embed.test/e/24"></iframe>',
                200,
              );
            case 'https://one.embed.test/e/24':
              return http.Response(
                'const source = "https://one.cdn.test/live/24.m3u8";',
                200,
              );
            case 'https://two.embed.test/e/24':
              return http.Response(
                'const source = "https://two.cdn.test/live/24.m3u8";',
                200,
              );
            case 'https://three.embed.test/e/24':
              return http.Response(
                'const source = "https://three.cdn.test/live/24.m3u8";',
                200,
              );
            case 'https://one.cdn.test/live/24.m3u8':
            case 'https://two.cdn.test/live/24.m3u8':
              return http.Response('#EXTM3U\n#EXTINF:6,\nsegment.ts', 200);
            case 'https://three.cdn.test/live/24.m3u8':
              await releaseBackup.future;
              return http.Response('#EXTM3U\n#EXTINF:6,\nsegment.ts', 200);
            default:
              return http.Response('not found', 404);
          }
        }),
      );
      addTearDown(service.close);

      await service.getChannels();
      final stream = await service.getStream('24').onError(
            (error, stackTrace) => fail(
              '$error\nRequests:\n${requests.map((request) => request.url).join('\n')}',
            ),
          );

      expect(stream.url, 'https://one.cdn.test/live/24.m3u8');
      expect(
        stream.variants.map((variant) => variant.url),
        <String>[
          'https://one.cdn.test/live/24.m3u8',
        ],
      );
      expect(
        stream.variants.map((variant) => variant.title),
        <String?>['Stream 1'],
      );
      expect(stream.headers['Origin'], 'https://one.embed.test');
      expect(stream.headers['Referer'], 'https://one.embed.test/e/24');
      expect(requests.any((request) => request.url.host == 'two.embed.test'),
          isFalse);
      expect(requests.any((request) => request.url.host == 'three.embed.test'),
          isFalse);
      final discovery = stream.discovery!;
      final firstBackup = discovery.updates.first;
      discovery.observePlayback(
        position: const Duration(seconds: 1),
        isPlaying: true,
        isBuffering: false,
        isAd: false,
      );
      expect((await firstBackup).map((variant) => variant.title),
          ['Stream 1', 'Stream 2']);
      expect(
        requests.any((request) => request.url.host == 'three.cdn.test'),
        isTrue,
        reason: 'after playback, backup resolutions run concurrently',
      );
      final allBackups =
          discovery.updates.firstWhere((items) => items.length == 3);
      releaseBackup.complete();
      expect((await allBackups).map((variant) => variant.title),
          ['Stream 1', 'Stream 2', 'Stream 3']);
      expect(
        requests.any((request) => request.url.path.endsWith('/stream')),
        isFalse,
        reason: 'a successful local page walk must not request an IP-bound URL',
      );
    });

    test('drops a failed player without losing later backup streams', () async {
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          switch (request.url.toString()) {
            case 'https://dlhd.st/watch.php?id=51':
              return http.Response('''
                <button class="player-btn" data-url="https://p1.test/51" title="PLAYER 1"></button>
                <button class="player-btn" data-url="https://p2.test/51" title="PLAYER 2"></button>
                <button class="player-btn" data-url="https://p3.test/51" title="PLAYER 3"></button>
              ''', 200);
            case 'https://p1.test/51':
              return http.Response('https://cdn.test/one.m3u8', 200);
            case 'https://p2.test/51':
              return http.Response('https://cdn.test/two.m3u8', 200);
            case 'https://p3.test/51':
              return http.Response('https://cdn.test/three.m3u8', 200);
            case 'https://cdn.test/one.m3u8':
            case 'https://cdn.test/three.m3u8':
              return http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
            case 'https://cdn.test/two.m3u8':
              return http.Response('forbidden', 403);
            default:
              return http.Response('{"error":"unexpected request"}', 404);
          }
        }),
      );
      addTearDown(service.close);

      final stream = await service.getStream('51');

      expect(
        stream.variants.map((variant) => variant.title),
        <String?>['Stream 1'],
      );
      final discovery = stream.discovery!;
      await discovery.resolveNext();
      expect(discovery.variants.map((variant) => variant.title),
          ['Stream 1', 'Stream 3']);
      expect(discovery.variants.last.url, 'https://cdn.test/three.m3u8');
    });

    test('holds the other players until Player 1 fails, then plays the fastest',
        () async {
      final requested = <String>[];
      final releasePlayer1 = Completer<http.Response>();
      final releasePlayer2 = Completer<http.Response>();
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/watch.php') return _threePlayers();
          if (request.url.host == 'p1.test') return releasePlayer1.future;
          if (request.url.host == 'p2.test') return releasePlayer2.future;
          if (request.url.host == 'p3.test') {
            return http.Response('https://cdn.test/three.m3u8', 200);
          }
          return _playable(request) ?? fail('Unexpected: ${request.url}');
        }),
      );
      addTearDown(service.close);

      final resolving = service.getStream('51');
      await pumpEventQueue();
      expect(requested, contains('https://p1.test/embed'));
      expect(requested.any((url) => url.contains('p2.test')), isFalse);
      expect(requested.any((url) => url.contains('p3.test')), isFalse);

      releasePlayer1.complete(http.Response('down', 503));
      final stream = await resolving;

      expect(stream.title, 'Stream 3');
      expect(stream.url, 'https://cdn.test/three.m3u8');
      expect(requested, contains('https://p2.test/embed'),
          reason: 'Player 2 raced too, it was just slower');

      // The loser keeps going as a backup, without being fetched a second time.
      final discovery = stream.discovery!;
      releasePlayer2.complete(http.Response('https://cdn.test/two.m3u8', 200));
      await discovery.resolveNext();
      expect(discovery.variants.map((variant) => variant.title),
          ['Stream 3', 'Stream 2']);
      expect(
        requested.where((url) => url == 'https://p2.test/embed'),
        hasLength(1),
      );
    });

    test('a raced player that finishes first without a stream does not win',
        () async {
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          if (request.url.path == '/watch.php') return _threePlayers();
          if (request.url.host == 'p1.test') return http.Response('down', 503);
          if (request.url.host == 'p2.test') return http.Response('down', 503);
          if (request.url.host == 'p3.test') {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return http.Response('https://cdn.test/three.m3u8', 200);
          }
          return _playable(request) ?? fail('Unexpected: ${request.url}');
        }),
      );
      addTearDown(service.close);

      final stream = await service.getStream('51');

      expect(stream.title, 'Stream 3');
    });

    test('moves on to the scraper when every raced player fails', () async {
      final requested = <String>[];
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/watch.php') return _threePlayers();
          if (request.url.host.endsWith('p1.test') ||
              request.url.host.endsWith('p2.test') ||
              request.url.host.endsWith('p3.test')) {
            return http.Response('down', 503);
          }
          // FliXtended's scraper is v2 (no v3): /api/v2/dlhd/channels/<id>/...
          if (request.url.path == '/api/v2/dlhd/channels/51/embeds') {
            return http.Response('Cannot GET', 404);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/stream') {
            return http.Response('{"success":false}', 502);
          }
          fail('Unexpected: ${request.url}');
        }),
      );
      addTearDown(service.close);

      await expectLater(
        service.getStream('51'),
        throwsA(isA<DaddyLiveException>()),
      );
      expect(requested, contains('https://p2.test/embed'));
      expect(requested, contains('https://p3.test/embed'));
      expect(
          requested.any(
              (url) => url.contains('/api/v2/dlhd/channels/51/embeds')),
          isTrue);
    });

    test('leaving a channel stops a raced player that lost', () async {
      final requested = <String>[];
      final releasePlayer2 = Completer<http.Response>();
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/watch.php') return _threePlayers();
          if (request.url.host == 'p1.test') return http.Response('down', 503);
          if (request.url.host == 'p2.test') return releasePlayer2.future;
          if (request.url.host == 'p3.test') {
            return http.Response('https://cdn.test/three.m3u8', 200);
          }
          return _playable(request) ?? fail('Unexpected: ${request.url}');
        }),
      );
      addTearDown(service.close);

      final stream = await service.getStream('51');
      stream.discovery!.dispose();
      releasePlayer2.complete(http.Response(
          '<iframe src="https://late.embed.test/channel"></iframe>', 200));
      await pumpEventQueue();

      expect(requested.any((url) => url.contains('late.embed.test')), isFalse);
    });

    test('leaving a channel stops following a pending backup iframe', () async {
      final requested = <String>[];
      final backupStarted = Completer<void>();
      final releaseBackup = Completer<http.Response>();
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/watch.php') {
            return http.Response('''
              <button class="player-btn" data-url="https://p1.test/embed"></button>
              <button class="player-btn" data-url="https://p2.test/embed"></button>
            ''', 200);
          }
          if (request.url.host == 'p1.test') {
            return http.Response('https://cdn.test/one.m3u8', 200);
          }
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          if (request.url.host == 'cdn.test') {
            return http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
          }
          if (request.url.host == 'p2.test') {
            backupStarted.complete();
            return releaseBackup.future;
          }
          fail('Unexpected request after leaving channel: ${request.url}');
        }),
      );
      addTearDown(service.close);
      final stream = await service.getStream('51');
      final discovery = stream.discovery!;
      final resolving = discovery.resolveNext();
      await backupStarted.future;
      discovery.dispose();
      releaseBackup.complete(http.Response(
          '<iframe src="https://late.embed.test/channel"></iframe>', 200));
      await resolving;

      expect(requested.any((url) => url.contains('late.embed.test')), isFalse);
      expect(discovery.variants, hasLength(1));
    });

    test('an older scraper\'s stream fallback resolves its embed on the device',
        () async {
      final requested = <String>[];
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/watch.php') {
            return http.Response('blocked', 403);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/embeds') {
            return http.Response('Cannot GET', 404);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/stream') {
            return _jsonResponse(<String, dynamic>{
              'stream': <String, dynamic>{
                'embedUrl': 'https://embed.test/channel/51',
                'url': 'https://server-signed.test/51.m3u8',
              },
            });
          }
          if (request.url.host == 'embed.test') {
            return http.Response('https://cdn.test/51.m3u8', 200);
          }
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          if (request.url.host == 'cdn.test') {
            return http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
          }
          fail('Unexpected request: ${request.url}');
        }),
      );
      addTearDown(service.close);

      final stream = await service.getStream('51');

      expect(stream.url, 'https://cdn.test/51.m3u8');
      expect(stream.embedUrl, 'https://embed.test/channel/51');
      expect(
          requested.any((url) => url.contains('server-signed.test')), isFalse);
    });

    test('never plays the scraper-signed URL when its embed fails', () async {
      final requested = <String>[];
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/watch.php') {
            return http.Response('blocked', 403);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/embeds') {
            return http.Response('Cannot GET', 404);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/stream') {
            return _jsonResponse(<String, dynamic>{
              'stream': <String, dynamic>{
                'embedUrl': 'https://embed.test/channel/51',
                'url': 'https://server-signed.test/51.m3u8',
              },
            });
          }
          if (request.url.host == 'embed.test') {
            return http.Response('down', 503);
          }
          fail('Unexpected request: ${request.url}');
        }),
      );
      addTearDown(service.close);

      await expectLater(
        service.getStream('51'),
        throwsA(isA<DaddyLiveException>()),
      );
      expect(
          requested.any((url) => url.contains('server-signed.test')), isFalse,
          reason: 'the scraper URL is signed for the server IP, not ours');
    });

    test('scraper embeds play on the device, the rest as backups', () async {
      final requested = <http.Request>[];
      final releaseLate = Completer<http.Response>();
      addTearDown(() {
        if (!releaseLate.isCompleted) {
          releaseLate.complete(http.Response('down', 503));
        }
      });
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request);
          if (request.url.path == '/watch.php') {
            return http.Response('blocked', 403);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/embeds') {
            return _jsonResponse(<String, dynamic>{
              'embeds': <Map<String, dynamic>>[
                <String, dynamic>{
                  'embedUrl': 'https://down.test/e/51',
                  'referer': 'https://mirror.test/stream/stream-51.php',
                },
                <String, dynamic>{
                  'embedUrl': 'https://embed.test/e/51',
                  'referer': 'https://mirror.test/cast/stream-51.php',
                },
                <String, dynamic>{'embedUrl': 'https://late.test/e/51'},
              ],
            });
          }
          if (request.url.host == 'down.test') {
            return http.Response('down', 503);
          }
          if (request.url.host == 'embed.test') {
            return http.Response('https://cdn.test/51.m3u8', 200);
          }
          if (request.url.host == 'late.test') return releaseLate.future;
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          if (request.url.host == 'cdn.test') {
            return http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
          }
          fail('Unexpected request: ${request.url}');
        }),
      );
      addTearDown(service.close);

      final stream = await service.getStream('51');

      expect(stream.url, 'https://cdn.test/51.m3u8');
      expect(stream.title, 'Stream 2');
      expect(stream.discovery?.hasNext, isTrue,
          reason: 'the slower third embed carries on as a backup');
      final embedRequest =
          requested.firstWhere((request) => request.url.host == 'embed.test');
      expect(embedRequest.headers['Referer'],
          'https://mirror.test/cast/stream-51.php');
      expect(
        requested.any((request) => request.url.path.endsWith('/stream')),
        isFalse,
        reason: 'a scraper with /embeds is never asked to sign a stream',
      );
    });

    test('falls back to /stream when no scraper embed plays', () async {
      final requested = <String>[];
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request.url.path);
          if (request.url.path == '/watch.php') {
            return http.Response('blocked', 403);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/embeds') {
            return _jsonResponse(<String, dynamic>{
              'embeds': <Map<String, dynamic>>[
                <String, dynamic>{'embedUrl': 'https://down.test/e/51'},
              ],
            });
          }
          if (request.url.host == 'down.test') {
            return http.Response('down', 503);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/stream') {
            return _jsonResponse(<String, dynamic>{
              'stream': <String, dynamic>{
                'embedUrl': 'https://embed.test/channel/51',
                'url': 'https://server-signed.test/51.m3u8',
              },
            });
          }
          if (request.url.host == 'embed.test') {
            return http.Response('https://cdn.test/51.m3u8', 200);
          }
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          if (request.url.host == 'cdn.test') {
            return http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
          }
          fail('Unexpected request: ${request.url}');
        }),
      );
      addTearDown(service.close);

      final stream = await service.getStream('51');

      expect(stream.url, 'https://cdn.test/51.m3u8');
      expect(requested, contains('/api/v2/dlhd/channels/51/stream'));
    });

    test('treats an answer without embeds as a scraper that has none',
        () async {
      final requested = <String>[];
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requested.add(request.url.path);
          if (request.url.path == '/watch.php') {
            return http.Response('blocked', 403);
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/embeds') {
            return _jsonResponse(<String, dynamic>{'success': true});
          }
          if (request.url.path == '/api/v2/dlhd/channels/51/stream') {
            return http.Response('{"success":false}', 502);
          }
          fail('Unexpected request: ${request.url}');
        }),
      );
      addTearDown(service.close);

      await expectLater(
        service.getStream('51'),
        throwsA(isA<DaddyLiveException>()),
      );
      expect(requested, contains('/api/v2/dlhd/channels/51/stream'));
    });

    test('keeps the channel catalog available when the EPG is down', () async {
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          if (request.url.path == '/api/v2/dlhd/channels') {
            return _jsonResponse(<String, dynamic>{
              'success': true,
              'channels': <Map<String, dynamic>>[
                <String, dynamic>{'id': '1', 'name': 'Always on'},
              ],
            });
          }
          if (request.url.path == '/api/v2/dlhd/epg') {
            return http.Response('{"error":"guide unavailable"}', 502);
          }
          return http.Response('not found', 404);
        }),
      );
      addTearDown(service.close);

      final catalog = await service.getCatalog();

      expect(catalog.channels.single.name, 'Always on');
      expect(catalog.epg.days, isEmpty);
      expect(catalog.categories, isEmpty);
    });
  });

  group('DaddyLiveService browser ticket path', () {
    test('resolves through the browser ticket without walking the watch page',
        () async {
      final requests = <http.Request>[];
      final ticketSource = _FakeTicketSource()
        // Beta103: the fast path reads the loader constants from the
        // browser as a small JSON and validates them in the session —
        // the real embed page carries the constants and nothing else (no
        // LiveLoader div, no playlist-token literal), and that must
        // resolve.
        ..loaderConfig = parseDlhdLoaderConfig('''
                const SRC = "https://edge.test/premium267/index.m3u8";
                const EDGE = "https://edge.test";
                const CHANNEL = "premium267";
              ''');
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          switch (request.url.toString()) {
            case 'https://metadata.example/api/v2/dlhd/channels/267/embeds':
              return _jsonResponse(<String, dynamic>{
                'success': true,
                'embeds': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'embedUrl':
                        'https://embed.test/premiumtv/daddy.php?id=267',
                    'referer': 'https://dlhd.test/stream/stream-267.php',
                  },
                ],
              });
            default:
              if (request.url.host == 'edge.test' &&
                  request.url.path == '/api/playlist-token') {
                expect(request.url.queryParameters['slug'], 'premium267');
                expect(request.url.queryParameters['tk'], 'ticket-fake');
                return _jsonResponse(<String, dynamic>{
                  'token': 'tok-1',
                  'ttl': 120,
                });
              }
              if (request.url.host == 'edge.test' &&
                  request.url.path == '/premium267/index.m3u8') {
                return http.Response(
                  '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n'
                  'variant.m3u8?quality=hd\n',
                  200,
                );
              }
              if (request.url.host == 'edge.test' &&
                  request.url.path == '/premium267/variant.m3u8') {
                return http.Response(
                  '#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nsegment.ts',
                  200,
                );
              }
              return http.Response('not found', 404);
          }
        }),
        ticketSource: ticketSource,
      );
      addTearDown(service.close);

      final journey = <String>[];
      final stream = await runZoned(
        () => service.getStream('267'),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) {
            if (line.startsWith('[LiveTV]')) journey.add(line);
          },
        ),
      );

      expect(stream.url, startsWith('http://127.0.0.1:'));
      expect(stream.mediaType, 'hls');
      expect(ticketSource.warmUps,
          ['https://embed.test/premiumtv/daddy.php?id=267']);
      expect(
        requests.any((request) => request.url.host == 'dlhd.st'),
        isFalse,
        reason: 'the browser path must not fetch the watch page',
      );
      expect(
        requests.any((request) => request.url.host == 'embed.test'),
        isFalse,
        reason: 'the fast path must read the loader config from the '
            'browser, not over plain HTTP',
      );
      expect(
        requests.any((request) =>
            request.url.path.endsWith('/channels/267/embeds')),
        isTrue,
      );
      expect(
        journey.any((line) =>
            line.contains('browser fast path exited: embed-found')),
        isTrue,
        reason: 'the journey log must name the fast-path outcome',
      );
    });

    test('falls back to the HTTP walk when the browser path is cold',
        () async {
      final ticketSource = _FakeTicketSource()..warmUpResult = false;
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          switch (request.url.toString()) {
            case 'https://metadata.example/api/v2/dlhd/channels/51/embeds':
              return http.Response('not found', 404);
            case 'https://dlhd.st/watch.php?id=51':
              return http.Response('''
                <button class="player-btn" data-url="https://p1.test/51" title="PLAYER 1"></button>
              ''', 200);
            case 'https://p1.test/51':
              return http.Response(
                  'const source = "https://cdn.test/one.m3u8";', 200);
            case 'https://cdn.test/one.m3u8':
              return http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
            default:
              return http.Response('not found', 404);
          }
        }),
        ticketSource: ticketSource,
      );
      addTearDown(service.close);

      final stream = await service.getStream('51');

      expect(stream.url, 'https://cdn.test/one.m3u8');
      expect(ticketSource.warmUps, isNotEmpty,
          reason: 'the browser path is attempted before the walk');
    });

    test(
        'falls back to the HTTP walk when the browser yields no loader config',
        () async {
      // Beta103: warm-up succeeds but the browser never yields loader
      // constants, so readLoaderConfig is null and the walk runs
      // unchanged.
      final ticketSource = _FakeTicketSource()..loaderConfig = null;
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          switch (request.url.toString()) {
            case 'https://metadata.example/api/v2/dlhd/channels/51/embeds':
              return _jsonResponse(<String, dynamic>{
                'success': true,
                'embeds': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'embedUrl': 'https://embed.test/premiumtv/daddy.php?id=51',
                    'referer': 'https://dlhd.test/stream/stream-51.php',
                  },
                ],
              });
            case 'https://dlhd.st/watch.php?id=51':
              return http.Response('''
                <button class="player-btn" data-url="https://p1.test/51" title="PLAYER 1"></button>
              ''', 200);
            case 'https://p1.test/51':
              return http.Response(
                  'const source = "https://cdn.test/one.m3u8";', 200);
            case 'https://cdn.test/one.m3u8':
              return http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
            default:
              return http.Response('not found', 404);
          }
        }),
        ticketSource: ticketSource,
      );
      addTearDown(service.close);

      final journey = <String>[];
      final stream = await runZoned(
        () => service.getStream('51'),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) {
            if (line.startsWith('[LiveTV]')) journey.add(line);
          },
        ),
      );

      expect(stream.url, 'https://cdn.test/one.m3u8');
      expect(
        journey.any((line) =>
            line.contains('browser fast path exited: embed-config-timeout')),
        isTrue,
        reason: 'the journey log must name the fast-path outcome',
      );
      expect(
        journey.any((line) => line.contains('ok via watch page')),
        isTrue,
      );
    });

    test('names no-loader-config when the bridge returns bad constants',
        () async {
      // Beta103: the browser returns constants, but they fail
      // validation — the fast path names that instead of collapsing it
      // into a timeout, then the walk runs.
      final ticketSource = _FakeTicketSource()..invalidConfig = true;
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          switch (request.url.toString()) {
            case 'https://metadata.example/api/v2/dlhd/channels/51/embeds':
              return _jsonResponse(<String, dynamic>{
                'success': true,
                'embeds': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'embedUrl': 'https://embed.test/premiumtv/daddy.php?id=51',
                    'referer': 'https://dlhd.test/stream/stream-51.php',
                  },
                ],
              });
            case 'https://dlhd.st/watch.php?id=51':
              return http.Response('''
                <button class="player-btn" data-url="https://p1.test/51" title="PLAYER 1"></button>
              ''', 200);
            case 'https://p1.test/51':
              return http.Response(
                  'const source = "https://cdn.test/one.m3u8";', 200);
            case 'https://cdn.test/one.m3u8':
              return http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
            default:
              return http.Response('not found', 404);
          }
        }),
        ticketSource: ticketSource,
      );
      addTearDown(service.close);

      final journey = <String>[];
      final stream = await runZoned(
        () => service.getStream('51'),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) {
            if (line.startsWith('[LiveTV]')) journey.add(line);
          },
        ),
      );

      expect(stream.url, 'https://cdn.test/one.m3u8');
      expect(
        journey.any((line) =>
            line.contains('browser fast path exited: no-loader-config')),
        isTrue,
        reason: 'the journey log must distinguish missing constants '
            'from a timed-out config read',
      );
    });

    test('fast path decrypts a sealed playlist from the token play key',
        () async {
      // Beta102: the token answer carries `k` and the playlist is sealed
      // (ciphertext lines, no absolute URL). The fast path must decrypt
      // it and serve a loopback URL — the ciphertext is the page's own
      // WebCrypto output for `segment.ts` at sequence 0.
      final ticketSource = _FakeTicketSource()
        ..loaderConfig = parseDlhdLoaderConfig('''
                const SRC = "https://edge.test/premium267/index.m3u8";
                const EDGE = "https://edge.test";
                const CHANNEL = "premium267";
              ''');
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          switch (request.url.toString()) {
            case 'https://metadata.example/api/v2/dlhd/channels/267/embeds':
              return _jsonResponse(<String, dynamic>{
                'success': true,
                'embeds': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'embedUrl':
                        'https://embed.test/premiumtv/daddy.php?id=267',
                    'referer': 'https://dlhd.test/stream/stream-267.php',
                  },
                ],
              });
            default:
              if (request.url.host == 'edge.test' &&
                  request.url.path == '/api/playlist-token') {
                return _jsonResponse(<String, dynamic>{
                  'token': 'tok-sealed',
                  'ttl': 120,
                  'k': 'ABEiM0RVZneImaq7zN3u_w',
                });
              }
              if (request.url.host == 'edge.test' &&
                  request.url.path == '/premium267/index.m3u8') {
                return http.Response(
                  '#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\n'
                  'joGcwy9nlA6bhA\n',
                  200,
                );
              }
              return http.Response('not found', 404);
          }
        }),
        ticketSource: ticketSource,
      );
      addTearDown(service.close);

      final journey = <String>[];
      final stream = await runZoned(
        () => service.getStream('267'),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) {
            if (line.startsWith('[LiveTV]')) journey.add(line);
          },
        ),
      );

      expect(stream.url, startsWith('http://127.0.0.1:'));
      expect(
        journey.any((line) =>
            line.contains('browser fast path exited: embed-found')),
        isTrue,
      );
      final client = http.Client();
      addTearDown(client.close);
      final playlist = await client.get(Uri.parse(stream.url));
      expect(playlist.statusCode, 200);
      expect(playlist.body, contains('/media/'));
      expect(playlist.body, isNot(contains('joGcwy9nlA6bhA')));
    });

    test('names embed-url-missing when no embed URL exists at all',
        () async {
      // Beta101: the two `embed-missing` returns are split — this one
      // fires when neither the scraper nor the watch page names an embed
      // URL, so the DOM poll is never reached.
      final ticketSource = _FakeTicketSource();
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          switch (request.url.toString()) {
            case 'https://metadata.example/api/v2/dlhd/channels/52/embeds':
              return http.Response('not found', 404);
            case 'https://dlhd.st/watch.php?id=52':
              return http.Response(
                  '<html><body>nothing here</body></html>', 200);
            default:
              return http.Response('not found', 404);
          }
        }),
        ticketSource: ticketSource,
      );
      addTearDown(service.close);

      final journey = <String>[];
      await expectLater(
        runZoned(
          () => service.getStream('52'),
          zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) {
              if (line.startsWith('[LiveTV]')) journey.add(line);
            },
          ),
        ),
        throwsA(isA<DaddyLiveException>()),
      );
      expect(
        journey.any((line) =>
            line.contains('browser fast path exited: embed-url-missing')),
        isTrue,
        reason: 'the journey log must distinguish a missing embed URL '
            'from a DOM poll timeout',
      );
    });

    test('a scraper that hangs still resolves through the watch page',
        () async {
      // Beta104 / beIN: the scraper's /embeds endpoint times out for
      // channels 61 and 90 (HTTP 000 in 25s from the sandbox, Nov 26)
      // while 885/886 answer in ~4s. A hanging scraper must not kill
      // the resolve: the 10s embed-lookup timeout fires, the watch
      // page's first player answers the same question locally, and the
      // browser fast path proceeds from that embed URL.
      final ticketSource = _FakeTicketSource()
        ..loaderConfig = parseDlhdLoaderConfig('''
                const SRC = "https://edge.test/premium61/index.m3u8";
                const EDGE = "https://edge.test";
                const CHANNEL = "premium61";
              ''');
      final service = DaddyLiveService(
        baseUrl: 'https://metadata.example',
        client: MockClient((request) async {
          if (request.url.path.endsWith('/segment.ts')) {
            return http.Response.bytes(_ts(), 200);
          }
          switch (request.url.toString()) {
            case 'https://metadata.example/api/v2/dlhd/channels/61/embeds':
              // Hangs: the lookup timeout, not an answer, ends this call.
              await Future<void>.delayed(const Duration(seconds: 15));
              return http.Response('{}', 200);
            case 'https://dlhd.st/watch.php?id=61':
              return http.Response('''
                <button class="player-btn" data-url="https://embed.test/premiumtv/daddy.php?id=61" title="PLAYER 1"></button>
              ''', 200);
            default:
              if (request.url.host == 'edge.test' &&
                  request.url.path == '/api/playlist-token') {
                expect(request.url.queryParameters['slug'], 'premium61');
                expect(request.url.queryParameters['tk'], 'ticket-fake');
                return _jsonResponse(<String, dynamic>{
                  'token': 'tok-1',
                  'ttl': 120,
                });
              }
              if (request.url.host == 'edge.test' &&
                  request.url.path == '/premium61/index.m3u8') {
                return http.Response(
                  '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n'
                  'variant.m3u8?quality=hd\n',
                  200,
                );
              }
              if (request.url.host == 'edge.test' &&
                  request.url.path == '/premium61/variant.m3u8') {
                return http.Response(
                  '#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nsegment.ts',
                  200,
                );
              }
              return http.Response('not found', 404);
          }
        }),
        ticketSource: ticketSource,
      );
      addTearDown(service.close);

      final journey = <String>[];
      final stream = await runZoned(
        () => service.getStream('61'),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) {
            if (line.startsWith('[LiveTV]')) journey.add(line);
          },
        ),
      );

      expect(stream.url, startsWith('http://127.0.0.1:'));
      expect(stream.mediaType, 'hls');
      expect(
        ticketSource.warmUps,
        ['https://embed.test/premiumtv/daddy.php?id=61'],
        reason: 'the embed URL came from the watch page, not the scraper',
      );
      expect(
        journey.any((line) =>
            line.contains('browser fast path exited: embed-found')),
        isTrue,
        reason: 'the journey log must name the fast-path outcome',
      );
    });
  });
}

http.Response _threePlayers() => http.Response('''
      <button class="player-btn" data-url="https://p1.test/embed" title="PLAYER 1"></button>
      <button class="player-btn" data-url="https://p2.test/embed" title="PLAYER 2"></button>
      <button class="player-btn" data-url="https://p3.test/embed" title="PLAYER 3"></button>
    ''', 200);

/// The playlist and media behind any `cdn.test` stream, or null for other hosts.
http.Response? _playable(http.Request request) {
  if (request.url.host != 'cdn.test') return null;
  return request.url.path.endsWith('/segment.ts')
      ? http.Response.bytes(_ts(), 200)
      : http.Response('#EXTM3U\n#EXTINF:4,\nsegment.ts', 200);
}

http.Response _jsonResponse(Map<String, dynamic> value) => http.Response(
      jsonEncode(value),
      200,
      headers: const <String, String>{'content-type': 'application/json'},
    );

Uint8List _ts() => Uint8List.fromList(
    List.generate(188 * 3, (i) => i % 188 == 0 ? 0x47 : i % 251));

/// A ticket source that hands out one fixed ticket and records its
/// warm-ups — the browser session's behaviour in miniature.
class _FakeTicketSource implements DlhdTicketSource {
  var warmUpResult = true;
  final warmUps = <String>[];

  /// The embed page's live DOM HTML the fake browser returns. Null means
  /// the browser has no embed HTML and the fast path must fall through to
  /// the HTTP walk.
  DlhdLoaderConfig? loaderConfig;

  /// When true, the fake reports constants that failed validation, so
  /// the service names `no-loader-config` instead of a timeout.
  var invalidConfig = false;

  @override
  Future<bool> warmUp(String embedUrl) async {
    warmUps.add(embedUrl);
    return warmUpResult;
  }

  @override
  Future<String?> ticket({bool refresh = false}) async => 'ticket-fake';

  @override
  void invalidateTicket() {}

  @override
  Future<DlhdLoaderConfigRead> readLoaderConfig(String embedUrl) async =>
      (config: loaderConfig, sawInvalidConfig: invalidConfig);
}

