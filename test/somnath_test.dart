import 'dart:convert';

import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/somnath.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  tearDown(() {
    Somnath.clearDiscoveredBase();
    Somnath.configure(
      apiBase: Somnath.defaultApiBase,
      referer: Somnath.defaultReferer,
      enabled: true,
    );
  });

  test('provider metadata matches Aadil spec', () {
    expect(VideoProvider.directSomnath.displayName, 'Somnath');
    expect(
      VideoProvider.directSomnath.contentDescription,
      'Movies & Series | Multi-audio dubs | 1080p',
    );
    expect(VideoProvider.defaultOrder, contains('direct:somnath'));
  });

  test('orion-only selection returns 1080p HLS with ordered dubs and headers', () async {
    const masterPlaylist = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Kannada",LANGUAGE="kn",DEFAULT=NO
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Bengali",LANGUAGE="bn",DEFAULT=NO
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Telugu",LANGUAGE="te",DEFAULT=NO
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Tamil",LANGUAGE="ta",DEFAULT=NO
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Hindi",LANGUAGE="hi",DEFAULT=NO
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Malayalam",LANGUAGE="ml",DEFAULT=YES
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",DEFAULT=NO
#EXT-X-STREAM-INF:BANDWIDTH=4500000,RESOLUTION=1920x1080,AUDIO="aud"
1080p.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720,AUDIO="aud"
720p.m3u8
''';

    final client = MockClient((req) async {
      expect(req.headers['Referer'], Somnath.defaultReferer);
      expect(req.headers['Origin'], 'https://embed.filmu.in');
      if (req.url.path == '/api/stream') {
        expect(req.url.queryParameters['tmdb'], '1165067');
        expect(req.url.queryParameters['type'], 'movie');
        return http.Response(
          jsonEncode({
            'title': 'Premalu',
            'year': 2024,
            'sources': [
              {'source': 'vega', 'url': 'https://broken.example/vega.m3u8'},
              {'source': 'orion', 'url': 'https://cdn.example/orion/master.m3u8'},
            ],
          }),
          200,
        );
      }
      if (req.url.toString() == 'https://cdn.example/orion/master.m3u8') {
        return http.Response(masterPlaylist, 200);
      }
      return http.Response('not found', 404);
    });

    final result = await Somnath.loadMovie(
      tmdbId: 1165067,
      title: 'Premalu',
      releaseYear: 2024,
      client: client,
    );

    expect(result.success, isTrue);
    expect(result.videoLinks, hasLength(6));
    expect(result.videoLinks!.first.quality, '1080p');
    expect(result.videoLinks!.first.server, 'Original');
    expect(result.videoLinks![1].server, 'Hindi');
    expect(result.videoLinks![2].server, 'Tamil');
    expect(result.videoLinks![3].server, 'Telugu');
    expect(result.videoLinks![4].server, 'Kannada');
    expect(result.videoLinks![5].server, 'English');
    expect(result.videoLinks!.any((l) => l.server == 'Bengali'), isFalse);
    expect(result.videoLinks!.first.headers?['Referer'], Somnath.defaultReferer);
    expect(result.videoLinks!.first.headers?['Origin'], 'https://embed.filmu.in');
  });

  test('vega-only payload falls through honestly without surfacing broken stream', () async {
    final client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'sources': [
            {'source': 'vega', 'url': 'https://broken.example/vega.m3u8'},
            {'source': 'quantum', 'url': 'https://broken.example/quantum.m3u8'},
          ],
        }),
        200,
      );
    });

    final result = await Somnath.loadMovie(tmdbId: 1402181, client: client);
    expect(result.success, isFalse);
    expect(result.videoLinks, anyOf(isNull, isEmpty));
  });

  test('series request omits type param and passes s and e', () async {
    Uri? seen;
    final client = MockClient((req) async {
      seen = req.url;
      return http.Response('not found', 404);
    });

    final result = await Somnath.loadEpisode(
      tmdbId: 1396,
      seasonNumber: 2,
      episodeNumber: 5,
      client: client,
    );

    expect(result.success, isFalse);
    expect(seen?.queryParameters.containsKey('type'), isFalse);
    expect(seen?.queryParameters['tmdb'], '1396');
    expect(seen?.queryParameters['s'], '2');
    expect(seen?.queryParameters['e'], '5');
  });

  test('RC apiBase override and gross year mismatch rejection work', () async {
    Somnath.configure(apiBase: 'https://rc-moon.example');
    final client = MockClient((req) async {
      expect(req.url.host, 'rc-moon.example');
      return http.Response(
        jsonEncode({
          'title': 'Premalu',
          'year': 2015,
          'sources': [
            {'source': 'orion', 'url': 'https://cdn.example/orion.m3u8'},
          ],
        }),
        200,
      );
    });

    final result = await Somnath.loadMovie(
      tmdbId: 1165067,
      title: 'Premalu',
      releaseYear: 2024,
      client: client,
    );
    expect(result.success, isFalse);
  });

  test('discovers API host from media.js on primary base failure', () async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add(req.url.toString());
      if (req.url.host == 'moon2377-001-site1.itempurl.com') {
        return http.Response('error', 503);
      }
      if (req.url.toString() == Somnath.defaultReferer) {
        return http.Response('<script src="/assets/media.js"></script>', 200);
      }
      if (req.url.toString() == 'https://embed.filmu.in/assets/media.js') {
        return http.Response(
          'const API = "https://moon9999-001-site2.itempurl.com";',
          200,
        );
      }
      if (req.url.host == 'moon9999-001-site2.itempurl.com') {
        return http.Response(
          jsonEncode({
            'sources': [
              {'source': 'orion', 'url': 'https://cdn.example/ok.m3u8'},
            ],
          }),
          200,
        );
      }
      return http.Response('missing', 404);
    });

    final result = await Somnath.loadMovie(tmdbId: 123, client: client);
    expect(result.success, isTrue);
    expect(Somnath.apiBase, 'https://moon9999-001-site2.itempurl.com');
  });
}
