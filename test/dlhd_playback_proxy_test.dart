import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flixquest/services/daddylive_service.dart';
import 'package:flixquest/services/dlhd_browser_session.dart';
import 'package:flixquest/services/dlhd_playback_proxy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;

Uint8List _ts() => Uint8List.fromList(
    List.generate(188 * 3, (i) => i % 188 == 0 ? 0x47 : (i % 251)));

/// The live embed page's shape, as fetched from the sandbox during the
/// beta102 build: loader constants only — no LiveLoader div anywhere
/// (that name is the page's JavaScript playlist loader class, not a DOM
/// element) and no playlist-token literal (the page's scripts are
/// external files, so their text is not in the HTML).
String _embed(String origin) => '''
const SRC = "$origin/premium110/index.m3u8";
const EDGE = "$origin";
const CHANNEL = "premium110";
''';

void main() {
  test(
      'adapts tokens, master/variant URLs, keys and wrapped segments over HTTP',
      () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    final origin = 'http://127.0.0.1:${upstream.port}';
    final seen = <Uri>[];
    var tokenRequests = 0;
    var rejectFirstToken = false;
    upstream.listen((request) async {
      seen.add(request.uri);
      switch (request.uri.path) {
        case '/api/playlist-token':
          expect(request.uri.queryParameters['slug'], 'premium110');
          expect(request.headers.value('referer'), '$origin/embed');
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'token': 'viewer-${++tokenRequests}',
            'ttl': 120,
          }));
        case '/premium110/index.m3u8':
        case '/premium110/variant.m3u8':
          final token = request.uri.queryParameters['t'];
          if (token == null || (rejectFirstToken && token == 'viewer-1')) {
            request.response.statusCode = 403;
          } else if (request.uri.path.endsWith('index.m3u8')) {
            request.response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n'
                'variant.m3u8?quality=hd\n');
          } else {
            request.response.write('#EXTM3U\n#EXT-X-TARGETDURATION:6\n'
                '#EXT-X-KEY:METHOD=AES-128,URI="../key"\n'
                '#EXT-X-MAP:URI="../init"\n'
                '#EXT-X-KEY:METHOD=NONE\n#EXTINF:6,\n../segment.png\n');
          }
        case '/segment.png':
          request.response.add([
            ...utf8.encode('TIKTIKTSGZ'),
            ...gzip.encode(_ts()),
          ]);
        case '/key':
          request.response.add(List.filled(16, 7));
        case '/init':
          request.response.add([1, 2, 3, 4]);
        default:
          request.response.statusCode = 501;
      }
      await request.response.close();
    });
    final client = http.Client();
    addTearDown(client.close);
    final proxy = DlhdPlaybackProxy.fromEmbed(
      _embed(origin),
      headers: {'Referer': '$origin/embed', 'Origin': origin},
      client: client,
    )!;
    addTearDown(proxy.close);
    final local = Uri.parse(await proxy.start());
    rejectFirstToken = true;
    final master = await client.get(local);
    expect(master.statusCode, 200);
    expect(master.body, isNot(contains('viewer-')));
    expect(master.headers['cache-control'], 'no-store');
    expect(tokenRequests, 2, reason: 'a refused token must renew once');
    // The relay exposes the rendition whose media passed validation, so a
    // native player cannot choose a broken rendition from the original master.
    final variant = master;
    expect(variant.statusCode, 200);
    expect(seen.last.queryParameters['quality'], 'hd');
    expect(seen.last.queryParameters['t'], 'viewer-2');
    final attributePaths = RegExp('URI="([^"]+)"')
        .allMatches(variant.body)
        .map((m) => m.group(1)!)
        .toList();
    expect((await client.get(local.resolve(attributePaths[0]))).bodyBytes,
        List.filled(16, 7));
    expect((await client.get(local.resolve(attributePaths[1]))).bodyBytes,
        [1, 2, 3, 4]);
    final segmentPath = const LineSplitter()
        .convert(variant.body)
        .firstWhere((line) => line.startsWith('/media/'));
    final segment = await client.get(local.resolve(segmentPath));
    expect(segment.statusCode, 200);
    expect(segment.bodyBytes, _ts());
    expect(tokenRequests, 2);
    final denied =
        await client.get(local.resolve('/media/unknown.ts?url=$origin'));
    expect(denied.statusCode, 404,
        reason:
            'loopback endpoints must only serve registered playlist resources');
  });

  test('service uses the signed loader instead of rejecting a bare playlist',
      () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    final origin = 'http://127.0.0.1:${upstream.port}';
    var bareRequests = 0;
    var tokenRequests = 0;
    upstream.listen((request) async {
      switch (request.uri.path) {
        case '/api/v2/dlhd/channels':
          request.response.write(jsonEncode({
            'success': true,
            'channels': [
              {'id': '110', 'name': 'Live', 'watchUrl': '$origin/watch'}
            ],
          }));
        case '/watch':
          request.response.write('''
<button class="player-btn" data-url="$origin/embed" title="PLAYER 1"></button>
<button class="player-btn" data-url="$origin/embed" title="PLAYER 2"></button>
''');
        case '/embed':
          request.response.write(_embed(origin));
        case '/api/playlist-token':
          tokenRequests++;
          request.response.write('{"token":"device-token","ttl":120}');
        case '/premium110/index.m3u8':
          if (request.uri.queryParameters['t'] != 'device-token') {
            bareRequests++;
            request.response.statusCode = 403;
          } else {
            request.response.write('#EXTM3U\n#EXTINF:6,\nsegment.ts\n');
          }
        case '/premium110/segment.ts':
          request.response.add(_ts());
        default:
          request.response.statusCode = 501;
      }
      await request.response.close();
    });
    final service = DaddyLiveService(baseUrl: origin);
    addTearDown(service.close);
    await service.getChannels(refresh: true);
    final stream = await service.getStream('110');
    expect(Uri.parse(stream.url).host, '127.0.0.1');
    expect(stream.variants.map((v) => v.title), ['Stream 1']);
    final discovery = stream.discovery!;
    final backups = discovery.updates.first;
    discovery.observePlayback(
      position: const Duration(seconds: 1),
      isPlaying: true,
      isBuffering: false,
      isAd: false,
    );
    final variants = await backups;
    expect(variants.map((v) => v.title), ['Stream 1', 'Stream 2']);
    expect(variants.map((v) => v.url).toSet(), hasLength(1));
    expect(tokenRequests, 1,
        reason: 'duplicate embeds must share the same loader');
    expect(bareRequests, 0);
    final client = http.Client();
    addTearDown(client.close);
    final playlist = await client.get(Uri.parse(stream.url));
    expect(playlist.statusCode, 200);
    expect(playlist.body, contains('/media/'));
  });

  test('renews tokens before expiry and rejects broken signed media', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    final origin = 'http://127.0.0.1:${upstream.port}';
    var tokens = 0;
    var broken = true;
    upstream.listen((request) async {
      if (request.uri.path == '/api/playlist-token') {
        request.response
            .write(jsonEncode({'token': 'token-${++tokens}', 'ttl': 1}));
      } else if (request.uri.path.endsWith('.m3u8')) {
        request.response.write('#EXTM3U\n#EXTINF:6,\nsegment.ts\n');
      } else if (broken) {
        request.response.statusCode = 403;
      } else {
        request.response.add(_ts());
      }
      await request.response.close();
    });
    final client = http.Client();
    addTearDown(client.close);
    final proxy = DlhdPlaybackProxy.fromEmbed(_embed(origin),
        headers: {}, client: client)!;
    addTearDown(proxy.close);
    await expectLater(proxy.start(), throwsStateError);
    broken = false;
    final local = Uri.parse(await proxy.start());
    final initialTokens = tokens;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect((await client.get(local)).statusCode, 200);
    expect(tokens, initialTokens + 1,
        reason: 'the advertised TTL must trigger renewal without a 403');
  });

  test('keeps AES media encrypted for the native HLS player', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    final origin = 'http://127.0.0.1:${upstream.port}';
    final encrypted =
        Uint8List.fromList(List.generate(16 * 40, (i) => i % 251));
    upstream.listen((request) async {
      if (request.uri.path == '/api/playlist-token') {
        request.response.write('{"token":"viewer","ttl":120}');
      } else if (request.uri.path.endsWith('.m3u8')) {
        request.response.write('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n'
            '#EXTINF:6,\nsegment.ts\n');
      } else if (request.uri.path.endsWith('/key')) {
        request.response.add(List.filled(16, 7));
      } else {
        request.response.add(encrypted);
      }
      await request.response.close();
    });
    final client = http.Client();
    addTearDown(client.close);
    final proxy = DlhdPlaybackProxy.fromEmbed(_embed(origin),
        headers: {}, client: client)!;
    addTearDown(proxy.close);
    final local = Uri.parse(await proxy.start());
    final playlist = await client.get(local);
    final path = const LineSplitter()
        .convert(playlist.body)
        .lastWhere((line) => line.startsWith('/media/'));
    final response = await client.get(local.resolve(path));
    expect(response.statusCode, 200);
    expect(response.bodyBytes, encrypted,
        reason: 'ciphertext must reach the native AES loader unchanged');
  });

  test('sends the browser ticket with the token, and refreshes it on 403',
      () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    final origin = 'http://127.0.0.1:${upstream.port}';
    final ticketValues = <String?>[];
    var tokenRequests = 0;
    var rejectFirstToken = false;
    upstream.listen((request) async {
      switch (request.uri.path) {
        case '/api/playlist-token':
          ticketValues.add(request.uri.queryParameters['tk']);
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'token': 'viewer-${++tokenRequests}',
            'ttl': 120,
          }));
        case '/premium110/index.m3u8':
        case '/premium110/variant.m3u8':
          final token = request.uri.queryParameters['t'];
          if (token == null || (rejectFirstToken && token == 'viewer-1')) {
            request.response.statusCode = 403;
          } else if (request.uri.path.endsWith('index.m3u8')) {
            request.response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n'
                'variant.m3u8?quality=hd\n');
          } else {
            request.response.write('#EXTM3U\n#EXT-X-TARGETDURATION:6\n'
                '#EXTINF:6,\n../segment.png\n');
          }
        case '/segment.png':
          request.response.add([
            ...utf8.encode('TIKTIKTSGZ'),
            ...gzip.encode(_ts()),
          ]);
        default:
          request.response.statusCode = 501;
      }
      await request.response.close();
    });
    final client = http.Client();
    addTearDown(client.close);
    final ticketSource = _FakeTicketSource();
    final proxy = DlhdPlaybackProxy.fromEmbed(
      _embed(origin),
      headers: {'Referer': '$origin/embed', 'Origin': origin},
      client: client,
      ticketSource: ticketSource,
    )!;
    addTearDown(proxy.close);
    final local = Uri.parse(await proxy.start());
    // The first token was issued against the first ticket.
    expect(ticketValues, ['ticket-first']);
    expect(tokenRequests, 1);

    // A refused token re-solves the ticket before re-fetching: the second
    // token request carries the fresh ticket, not the refused one.
    rejectFirstToken = true;
    final master = await client.get(local);
    expect(master.statusCode, 200);
    expect(ticketValues, ['ticket-first', 'ticket-second']);
    expect(tokenRequests, 2);
    expect(ticketSource.refreshes, 1);
  });

  group('fromEmbed loader config', () {
    String loaderHtml(String extra) => '''
const SRC = "https://edge.test/premium110/index.m3u8";
const EDGE = "https://edge.test";
const CHANNEL = "premium110";
$extra
''';

    DlhdPlaybackProxy? fromEmbed(String html) {
      final client = http.Client();
      addTearDown(client.close);
      final proxy = DlhdPlaybackProxy.fromEmbed(
        html,
        headers: {},
        client: client,
      );
      if (proxy != null) addTearDown(proxy.close);
      return proxy;
    }

    test('accepts constants-only HTML with no loader div', () {
      // Beta102: the real embed page carries the constants and nothing
      // else — no loader div, no token literal. That must build a loader.
      expect(fromEmbed(loaderHtml('')), isNotNull);
      expect(
        fromEmbed(loaderHtml('<script src="daddy.min.js"></script>')),
        isNotNull,
      );
    });

    test('the loader div is irrelevant either way', () {
      // A div must neither build a loader on its own nor break one.
      expect(
        fromEmbed(loaderHtml('<div class="LiveLoader"></div>')),
        isNotNull,
      );
      expect(
        fromEmbed('<div class="LiveLoader"></div>'),
        isNull,
      );
      // The page's JavaScript class declaration is not a DOM div.
      expect(fromEmbed(loaderHtml('class LiveLoader {}')), isNotNull);
      expect(fromEmbed('class LiveLoader {}'), isNull);
    });

    test('rejects missing or invalid constants', () {
      expect(
        fromEmbed('''
const EDGE = "https://edge.test";
const CHANNEL = "premium110";
'''),
        isNull,
      );
      expect(
        fromEmbed('''
const SRC = "https://edge.test/premium110/index.m3u8";
const CHANNEL = "premium110";
'''),
        isNull,
      );
      expect(
        fromEmbed('''
const SRC = "https://edge.test/premium110/index.m3u8";
const EDGE = "https://other.test";
const CHANNEL = "premium110";
'''),
        isNull,
      );
      expect(
        fromEmbed('''
const SRC = "https://edge.test/premium110/index.m3u8";
const EDGE = "https://edge.test";
const CHANNEL = "";
'''),
        isNull,
      );
    });
  });

  group('fromConfig loader config', () {
    test('builds a loader from an already-validated config', () {
      // Beta103: the browser fast path reads the three constants as a
      // small JSON and validates them in the session — the proxy takes
      // the validated config directly, with no HTML involved.
      final config = parseDlhdLoaderConfigJson(
        '{"src":"https://edge.test/premium110/index.m3u8",'
        '"edge":"https://edge.test","channel":"premium110"}',
      )!;
      final client = http.Client();
      addTearDown(client.close);
      final proxy = DlhdPlaybackProxy.fromConfig(
        config,
        headers: {},
        client: client,
      );
      addTearDown(proxy.close);
      expect(proxy.source.toString(),
          'https://edge.test/premium110/index.m3u8');
      expect(proxy.channel, 'premium110');
    });

    test('fromEmbed and fromConfig build the same loader', () {
      const html = '''
const SRC = "https://edge.test/premium110/index.m3u8";
const EDGE = "https://edge.test";
const CHANNEL = "premium110";
''';
      final config = parseDlhdLoaderConfig(html)!;
      final client = http.Client();
      addTearDown(client.close);
      final fromHtml = DlhdPlaybackProxy.fromEmbed(
        html,
        headers: {},
        client: client,
      )!;
      addTearDown(fromHtml.close);
      final fromJson = DlhdPlaybackProxy.fromConfig(
        config,
        headers: {},
        client: client,
      );
      addTearDown(fromJson.close);
      expect(fromJson.source, fromHtml.source);
      expect(fromJson.channel, fromHtml.channel);
    });
  });

  group('sealed playlists', () {
    // Ciphertext generated with the page's own algorithm (WebCrypto
    // AES-CTR, counter = media sequence in the low 64 bits, length 64)
    // in the sandbox during the beta102 build — so these vectors prove
    // interop with the page, not just with this package's own encryptor.
    // Key (AES-128): 00112233445566778899aabbccddeeff, base64url
    // ABEiM0RVZneImaq7zN3u_w.
    const playKey = 'ABEiM0RVZneImaq7zN3u_w';
    const keyBytes = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
      0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff];

    test('decryptDlhdPlaylist matches the page’s WebCrypto output', () {
      const sealed = '#EXTM3U\n'
          '#EXT-X-TARGETDURATION:6\n'
          '#EXTINF:6,\n'
          'joGcwy9nlA3e2Vbl\n'
          '#EXTINF:6,\n'
          '7KC9sPh1ZwcCh8fopiOltG2VQhkmfNL79y8Y-ExXNajr3XzD1Ato0qj0aG0lFz26Z4oG\n';
      expect(
        decryptDlhdPlaylist(sealed, Uint8List.fromList(keyBytes)),
        '#EXTM3U\n'
        '#EXT-X-TARGETDURATION:6\n'
        '#EXTINF:6,\n'
        'segment-1.ts\n'
        '#EXTINF:6,\n'
        'https://cdn.example.com/hls/seg-123456.ts?token=abc\n',
      );
    });

    test('decrypts master variant lines and honours MEDIA-SEQUENCE', () {
      const master = '#EXTM3U\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=1000\n'
          'i4WJxytnlA6CxFeuoPL2Sui9vbm2Jyw\n';
      expect(
        decryptDlhdPlaylist(master, Uint8List.fromList(keyBytes)),
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n'
        'variant.m3u8?quality=hd\n',
      );
      const sequenced = '#EXTM3U\n'
          '#EXT-X-MEDIA-SEQUENCE: 5\n'
          '#EXTINF:6,\n'
          '912D5oCXzK105b7lVdYS5dI\n';
      expect(
        decryptDlhdPlaylist(sequenced, Uint8List.fromList(keyBytes)),
        '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE: 5\n#EXTINF:6,\nseg-after-seq5.ts\n',
      );
    });

    test('decrypts with a 256-bit play key', () {
      // Key: 000102...1f, base64url AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8.
      const key256 = [
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a,
        0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15,
        0x16, 0x17, 0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f,
      ];
      expect(
        decryptDlhdPlaylist(
          '#EXTM3U\n#EXTINF:6,\ngfVnmxh8qf7dgA\n',
          Uint8List.fromList(key256),
        ),
        '#EXTM3U\n#EXTINF:6,\nseg-256.ts\n',
      );
    });

    test('a wrong key never reproduces the plaintext', () {
      String? result;
      try {
        result = decryptDlhdPlaylist(
          '#EXTM3U\n#EXTINF:6,\njoGcwy9nlA3e2Vbl\n',
          Uint8List.fromList(List.filled(16, 9)),
        );
      } on FormatException {
        // Garbage bytes are not valid UTF-8 — also a failure to decrypt.
        result = null;
      }
      expect(result, isNot(contains('segment-1.ts')));
    });

    test('serves a sealed playlist through the loopback relay', () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final origin = 'http://127.0.0.1:${upstream.port}';
      upstream.listen((request) async {
        switch (request.uri.path) {
          case '/api/playlist-token':
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({
              'token': 'viewer-sealed',
              'ttl': 120,
              'k': playKey,
            }));
          case '/premium110/index.m3u8':
            // Sealed: no absolute URL anywhere, segment line is
            // ciphertext (decrypts to segment-1.ts at sequence 0).
            request.response.write('#EXTM3U\n#EXT-X-TARGETDURATION:6\n'
                '#EXTINF:6,\njoGcwy9nlA3e2Vbl\n');
          case '/premium110/segment-1.ts':
            request.response.add(_ts());
          default:
            request.response.statusCode = 501;
        }
        await request.response.close();
      });
      final client = http.Client();
      addTearDown(client.close);
      final proxy = DlhdPlaybackProxy.fromEmbed(_embed(origin),
          headers: {}, client: client)!;
      addTearDown(proxy.close);
      final local = Uri.parse(await proxy.start());
      final playlist = await client.get(local);
      expect(playlist.statusCode, 200);
      // The player must see the decrypted segment URL, never ciphertext.
      expect(playlist.body, contains('/media/'));
      expect(playlist.body, isNot(contains('joGcwy9nlA3e2Vbl')));
      final segmentPath = const LineSplitter()
          .convert(playlist.body)
          .firstWhere((line) => line.startsWith('/media/'));
      final segment = await client.get(local.resolve(segmentPath));
      expect(segment.statusCode, 200);
      expect(segment.bodyBytes, _ts());
    });

    test('does not decrypt a plain playlist that carries absolute URLs',
        () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final origin = 'http://127.0.0.1:${upstream.port}';
      upstream.listen((request) async {
        switch (request.uri.path) {
          case '/api/playlist-token':
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({
              'token': 'viewer-plain',
              'ttl': 120,
              'k': playKey,
            }));
          case '/premium110/index.m3u8':
            // Plain playlist (absolute segment URL): the page's own
            // `playlistSealed` rule says it is not sealed, so the key
            // must be ignored even though one was delivered.
            request.response.write('#EXTM3U\n#EXTINF:6,\n'
                '$origin/premium110/segment-1.ts\n');
          case '/premium110/segment-1.ts':
            request.response.add(_ts());
          default:
            request.response.statusCode = 501;
        }
        await request.response.close();
      });
      final client = http.Client();
      addTearDown(client.close);
      final proxy = DlhdPlaybackProxy.fromEmbed(_embed(origin),
          headers: {}, client: client)!;
      addTearDown(proxy.close);
      final local = Uri.parse(await proxy.start());
      final playlist = await client.get(local);
      expect(playlist.statusCode, 200);
      expect(playlist.body, contains('/media/'));
    });
  });

  group('DLHD media wrappers', () {
    final ts = _ts();
    test('plain TS, raw marker, gzip marker and prefixed TS', () {
      for (final bytes in [
        ts,
        [...utf8.encode('TIKTIKRAW'), ...ts],
        [...utf8.encode('headerTIKTIKTSGZ'), ...gzip.encode(ts)],
        [1, 2, 3, ...ts],
      ]) {
        expect(unwrapDlhdSegment(Uint8List.fromList(bytes)), ts);
      }
    });
    test('PNG trailer and legacy RGB pixel payload', () {
      final png = image.encodePng(image.Image(width: 2, height: 2));
      expect(unwrapDlhdSegment(Uint8List.fromList([...png, ...ts])), ts);
      final compressed = gzip.encode(ts);
      final size = ByteData(4)..setUint32(0, compressed.length);
      final payload = [
        ...utf8.encode('TIKTIKPX'),
        ...size.buffer.asUint8List(),
        ...compressed,
      ];
      final pixels = image.Image(width: (payload.length / 3).ceil(), height: 1);
      for (var i = 0; i < pixels.width; i++) {
        int value(int n) => n < payload.length ? payload[n] : 0;
        pixels.setPixelRgb(
            i, 0, value(i * 3), value(i * 3 + 1), value(i * 3 + 2));
      }
      expect(unwrapDlhdSegment(image.encodePng(pixels)), ts);
    });
    test('WebP EXIF payload', () {
      final size = ByteData(4)..setUint32(0, ts.length, Endian.little);
      final wrapper = Uint8List.fromList([
        ...utf8.encode('RIFF'),
        0,
        0,
        0,
        0,
        ...utf8.encode('WEBPEXIF'),
        ...size.buffer.asUint8List(),
        ...ts,
      ]);
      expect(unwrapDlhdSegment(wrapper), ts);
    });
    test('rejects invalid media and malformed images', () {
      expect(() => unwrapDlhdSegment(Uint8List.fromList([1, 2, 3])),
          throwsFormatException);
      expect(
          () => unwrapDlhdSegment(
              image.encodePng(image.Image(width: 1, height: 1))),
          throwsFormatException);
    });
  });
}

/// A ticket source that hands out one ticket, then a fresh one after the
/// first refresh — the browser session's behaviour in miniature.
class _FakeTicketSource implements DlhdTicketSource {
  var ticketValue = 'ticket-first';
  var refreshes = 0;

  @override
  Future<bool> warmUp(String embedUrl) async => true;

  @override
  Future<String?> ticket({bool refresh = false}) async {
    if (refresh) {
      refreshes++;
      ticketValue = 'ticket-second';
    }
    return ticketValue;
  }

  @override
  void invalidateTicket() {}

  @override
  Future<DlhdLoaderConfigRead> readLoaderConfig(String embedUrl) async =>
      (config: null, sawInvalidConfig: false);
}
