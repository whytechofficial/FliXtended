import 'dart:convert';

import 'package:flixquest/video_providers/flixhq.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Fixtures follow the movie-web flixhq/upcloud source exactly.
/// The encrypted-sources payload was built 2026-11-28 by encrypting
/// `[{"file":"https://example.com/upcloud.m3u8"}]` with passphrase
/// `MYKEY123` (openssl, crypto-js EVP) and embedding that key at
/// index 10, so key pair (10, 8) extracts it and stripping recovers
/// the ciphertext.
const _encryptedSources =
    'U2FsdGVkX1MYKEY123+QXha2SHJbNHjK2XaXG1K4map1lpsvUDbDilWsGJaOS/yn7wL7MBz7JJ3JJbZcNY0uN2InQWWrPA==';

const _searchHtml = '''
<div class="flw-item"><div class="film-poster"><a href="/movie/wonka-12345"><img src="/x.jpg"></a></div><div class="film-detail"><h2><a title="Wonka">Wonka</a></h2><div class="fd-infor"><span>2023</span><span>Movie</span></div></div></div>
<div class="flw-item"><div class="film-poster"><a href="/movie/wonka-2-67890"><img src="/y.jpg"></a></div><div class="film-detail"><h2><a title="Wonka 2">Wonka 2</a></h2><div class="fd-infor"><span>2025</span><span>Movie</span></div></div></div>
''';

const _movieServersHtml = '''
<li class="nav-item"><a title="UpCloud" data-linkid="111">UpCloud</a></li>
<li class="nav-item"><a title="VidCloud" data-linkid="222">VidCloud</a></li>
''';

const _serversHtmlNoUpCloud = '''
<li class="nav-item"><a title="MegaCloud" data-linkid="333">MegaCloud</a></li>
''';

const _seasonListHtml = '''
<a class="dropdown-item" data-id="s1">Season 1</a>
<a class="dropdown-item" data-id="s2">Season 2</a>
''';

const _seasonEpisodesHtml = '''
<li class="nav-item"><a title="Eps 1" data-id="e1">Eps 1</a></li>
<li class="nav-item"><a title="Eps 2" data-id="e2">Eps 2</a></li>
''';

const _episodeServersHtml = '''
<li class="nav-item"><a title="UpCloud" data-linkid="111">UpCloud</a></li>
''';

const _sourcesJson =
    '{"link":"https://rabbitstream.net/embed-4/abc123"}';

/// Synthetic e4-player.min.js: the switch yields one key pair,
/// (0xa, 0x8) = (10, 8), matching the embedded-key payload above.
const _playerJs =
    'var foo=0xa;var bar=0x8;var x=0;switch(x){case 1:a=foo,b=bar;}'
    'var partKeyStartPosition=0;';

String _getSourcesJson({required String sources}) => jsonEncode({
      'sources': sources,
      'tracks': [
        {
          'kind': 'captions',
          'file': 'https://example.com/en.vtt',
          'label': 'English',
        },
      ],
    });

MockClient _flixhqClient({
  String movieServersHtml = _movieServersHtml,
  String sources = '',
  bool encryptedSources = false,
}) {
  final plainSources = jsonEncode([
    {'file': 'https://example.com/upcloud.m3u8'},
  ]);
  return MockClient((http.Request request) async {
    final url = request.url.toString();
    if (url.contains('flixhq.to/search/')) {
      return http.Response(_searchHtml, 200);
    }
    if (url.contains('ajax/movie/episodes/')) {
      return http.Response(movieServersHtml, 200);
    }
    if (url.contains('ajax/season/list/')) {
      return http.Response(_seasonListHtml, 200);
    }
    if (url.contains('ajax/season/episodes/')) {
      return http.Response(_seasonEpisodesHtml, 200);
    }
    if (url.contains('ajax/episode/servers/')) {
      return http.Response(_episodeServersHtml, 200);
    }
    if (url.contains('ajax/sources/')) {
      return http.Response(_sourcesJson, 200);
    }
    if (url.contains('getSources')) {
      final body = encryptedSources
          ? jsonEncode({'sources': _encryptedSources, 'tracks': []})
          : _getSourcesJson(sources: sources.isNotEmpty ? sources : plainSources);
      return http.Response(body, 200);
    }
    if (url.contains('e4-player.min.js')) {
      return http.Response(_playerJs, 200);
    }
    return http.Response('not found', 404);
  });
}

void main() {
  group('Dwaraka (FlixHQ)', () {
    test('movie resolves through UpCloud with captions (plain JSON)',
        () async {
      final result = await FlixHQ.loadMovie(
        tmdbId: 1,
        title: 'Wonka',
        releaseYear: 2023,
        client: _flixhqClient(),
      );
      expect(result.success, isTrue);
      final link = result.videoLinks!.single;
      expect(link.url, 'https://example.com/upcloud.m3u8');
      expect(link.isM3U8, isTrue);
      expect(link.server, 'UpCloud');
      expect(result.subtitleLinks, isNotEmpty);
      expect(result.subtitleLinks!.single.url,
          'https://example.com/en.vtt');
      expect(result.subtitleLinks!.single.language, 'English');
    });

    test('encrypted sources decrypt through the player key', () async {
      final result = await FlixHQ.loadMovie(
        tmdbId: 1,
        title: 'Wonka',
        releaseYear: 2023,
        client: _flixhqClient(encryptedSources: true),
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/upcloud.m3u8');
    });

    test('extractUpCloudKey reads the switch and last var assignments',
        () {
      expect(
        extractUpCloudKey(_playerJs),
        [
          (10, 8),
        ],
      );
      expect(extractUpCloudKey('var a=1;'), isNull);
      expect(
        extractUpCloudKey('switch(x){case 1:a=foo,b=bar;}'),
        isNull,
      );
      expect(
        extractUpCloudKey(
            'switch(x){case 1:a=missing,b=bar;}partKeyStartPosition'),
        isNull,
      );
    });

    test('a title with no UpCloud server is a graceful not-found',
        () async {
      final result = await FlixHQ.loadMovie(
        tmdbId: 1,
        title: 'Wonka',
        releaseYear: 2023,
        client: _flixhqClient(movieServersHtml: _serversHtmlNoUpCloud),
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('no playable'));
    });

    test('episode resolves through season and episode lists', () async {
      final result = await FlixHQ.loadEpisode(
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 2,
        title: 'Wonka',
        client: _flixhqClient(),
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/upcloud.m3u8');
    });

    test('a missing season is a graceful not-found', () async {
      final result = await FlixHQ.loadEpisode(
        tvId: 1,
        seasonNumber: 9,
        episodeNumber: 1,
        title: 'Wonka',
        client: _flixhqClient(),
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('season 9'));
    });

    test('a search failure is a graceful not-found, not a throw', () async {
      final client = MockClient((_) async => http.Response('boom', 500));
      final result = await FlixHQ.loadMovie(
        tmdbId: 1,
        title: 'Wonka',
        releaseYear: 2023,
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Dwaraka'));
    });

    test('the loader routes Dwaraka for movies and episodes', () async {
      final movie = await ProviderLoader.loadMovieFromProvider(
        provider: VideoProvider.directFlixHq,
        movieId: 1,
        scraperApiUrl: 'https://scraper.example',
        title: 'Wonka',
        releaseYear: 2023,
        client: _flixhqClient(),
      );
      expect(movie.success, isTrue);
      expect(movie.videoLinks!.single.url,
          'https://example.com/upcloud.m3u8');
      final episode = await ProviderLoader.loadTVFromProvider(
        provider: VideoProvider.directFlixHq,
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 1,
        scraperApiUrl: 'https://scraper.example',
        title: null,
      );
      // No title reaches Dwaraka's own validation before any network
      // call, which proves the switch routes to Dwaraka.
      expect(episode.success, isFalse);
      expect(episode.errorMessage, contains('Dwaraka: title is required'));
    });

    test('Dwaraka is a single constant: Dwaraka, direct:flixhq', () {
      expect(VideoProvider.directFlixHq.displayName, 'Dwaraka');
      expect(VideoProvider.directFlixHq.codeName, 'direct:flixhq');
      expect(VideoProvider.directFlixHq.type, VideoProviderType.directFlixHq);
      expect(VideoProvider.defaultOrder, contains('direct:flixhq'));
    });
  });
}
