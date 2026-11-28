import 'package:flixquest/video_providers/dramacool.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Fixtures mirror the real asianc.id pages probed 2026-11-28
/// (Crash Landing on You, full episode list, vidbasic embed with
/// six servers and no VidBasic player). The AES vectors were verified
/// against openssl the same day: stream
/// `https://example.com/stream.m3u8`, subtitle
/// `https://example.com/subs.vtt`.
const _streamCrypto = 'UZwC5d3wAa7fXkwkTdwrIF34exPEoXyROOuN44BG3Rc=';
const _subtitleCrypto = 'UZwC5d3wAa7fXkwkTdwrIF2ZASTD2Cm5SQHeL1KbUkQ=';

const _searchHtml = '''
<ul class="list-movie">
<li><a href="/drama-detail/emergency-lands-of-love" class="img" title="Crash Landing on You (2019)"><img src="/template/images/background.jpg" alt="Crash Landing on You (2019)"></a><h3 class="title">Crash Landing on You (2019)</h3></li>
<li><a href="/drama-detail/crash-course" class="img" title="Crash Course (2023)"><img src="/x.jpg" alt="Crash Course (2023)"></a><h3 class="title">Crash Course (2023)</h3></li>
</ul>
''';

const _seriesDetailHtml = '''
<h1>Crash Landing on You</h1>
<div class="info"><p>Genre: Romance, Comedy</p></div>
<ul class="list-episode-item all-episode">
<li><a href="/crash-landing-on-you-episode-16.html" class="img"><span class="type SUB">SUB</span><h3 class="title">Crash Landing on You (2019) Episode 16</h3><span class="time">2020-02-16</span></a></li>
<li><a href="/crash-landing-on-you-episode-15.html" class="img"><span class="type SUB">SUB</span><h3 class="title">Crash Landing on You (2019) Episode 15</h3><span class="time">2020-02-15</span></a></li>
<li><a href="/crash-landing-on-you-episode-1.html" class="img"><span class="type SUB">SUB</span><h3 class="title">Crash Landing on You (2019) Episode 1</h3><span class="time">2019-12-14</span></a></li>
</ul>
''';

const _movieDetailHtml = '''
<h1>Some Movie</h1>
<div class="info"><p>Genre: Movie, Romance</p></div>
<ul class="list-episode-item all-episode">
<li><a href="/some-movie-full.html" class="img"><span class="type SUB">SUB</span><h3 class="title">Some Movie (2020) Full Movie</h3></a></li>
</ul>
''';

const _episodeHtml = '''
<div class="watch-drama"><iframe src="//vidbasic.top/embed/plm1cb1pn" allowfullscreen></iframe></div>
<div class="muti_link"><ul><li class="Standard Server selected" data-video="https://vidbasic.top/embed/plm1cb1pn">Standard Server <span>Choose this server</span></li></ul></div>
''';

/// The live state 2026-11-28: six third-party servers, no VidBasic
/// "3rdplayer" server, no direct file link.
const _embedHtmlNoPlayer = '''
<ul class="list-server-items">
<li class="linkserver active" data-status="1" data-provider="streamwish" data-video="https://hglink.to/e/c5tuo2lyrko3">Streamwish</li>
<li class="linkserver" data-status="1" data-provider="vidhide" data-video="https://minochinos.com/v/aqz4qa6wg4w9">Vidhide</li>
<li class="linkserver" data-status="1" data-provider="doodstream" data-video="https://dood.wf/e/0kubvk4toe7b">Doodstream</li>
<li class="linkserver" data-status="1" data-provider="streamtape" data-video="https://watchadsontape.com/e/kkjRM2dJg3CrJ3">Streamtape</li>
<li class="linkserver" data-status="1" data-provider="mixdrop" data-video="https://mixdrop.ps/e/7kwwq09ninneed">Mixdrop</li>
<li class="linkserver" data-status="1" data-provider="mp4upload" data-video="https://www.mp4upload.com/embed-qrhezfi5tqjc.html">Mp4upload</li>
</ul>
''';

const _embedHtmlThirdPlayer = '''
<ul class="list-server-items">
<li class="linkserver active" data-status="1" data-provider="vidbasic" data-video="https://vidbasic.top/3rdplayer/abc123?sub=$_subtitleCrypto">VidBasic</li>
<li class="linkserver" data-status="1" data-provider="streamwish" data-video="https://hglink.to/e/c5tuo2lyrko3">Streamwish</li>
</ul>
''';

const _playerHtml = '''
<html><body><script data-name="crypto" data-value="$_streamCrypto"></script></body></html>
''';

MockClient _dramacoolClient({
  required String detailHtml,
  required String embedHtml,
  List<String>? requested,
}) {
  return MockClient((http.Request request) async {
    final url = request.url.toString();
    requested?.add(url);
    if (url.contains('asianc.id/search')) {
      return http.Response(_searchHtml, 200);
    }
    if (url.contains('drama-detail/')) {
      return http.Response(detailHtml, 200);
    }
    if (url.contains('episode-') || url.contains('full.html')) {
      return http.Response(_episodeHtml, 200);
    }
    if (url.contains('3rdplayer')) {
      return http.Response(_playerHtml, 200);
    }
    if (url.contains('vidbasic.top/embed/')) {
      return http.Response(embedHtml, 200);
    }
    return http.Response('not found', 404);
  });
}

void main() {
  group('Madurai (Dramacool)', () {
    test('episode 16 lists, but has no playable server (live state)',
        () async {
      final client = _dramacoolClient(
        detailHtml: _seriesDetailHtml,
        embedHtml: _embedHtmlNoPlayer,
      );
      final result = await Dramacool.loadEpisode(
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 16,
        title: 'Crash Landing on You',
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('no playable server'));
    });

    test('a 3rdplayer server resolves through VidBasic AES, with subtitles',
        () async {
      final client = _dramacoolClient(
        detailHtml: _seriesDetailHtml,
        embedHtml: _embedHtmlThirdPlayer,
      );
      final result = await Dramacool.loadEpisode(
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 16,
        title: 'Crash Landing on You',
        client: client,
      );
      expect(result.success, isTrue);
      final link = result.videoLinks!.single;
      expect(link.url, 'https://example.com/stream.m3u8');
      expect(link.isM3U8, isTrue);
      expect(link.server, 'VidBasic');
      expect(result.subtitleLinks, isNotEmpty);
      expect(result.subtitleLinks!.single.url,
          'https://example.com/subs.vtt');
    });

    test('episode 1 is picked by number, not by list position', () async {
      final requested = <String>[];
      final client = _dramacoolClient(
        detailHtml: _seriesDetailHtml,
        embedHtml: _embedHtmlNoPlayer,
        requested: requested,
      );
      await Dramacool.loadEpisode(
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 1,
        title: 'Crash Landing on You',
        client: client,
      );
      expect(
        requested.any((url) => url.contains('episode-1.html')),
        isTrue,
      );
      expect(
        requested.any((url) => url.contains('episode-16.html')),
        isFalse,
      );
    });

    test('a series title is not a movie', () async {
      final client = _dramacoolClient(
        detailHtml: _seriesDetailHtml,
        embedHtml: _embedHtmlThirdPlayer,
      );
      final result = await Dramacool.loadMovie(
        tmdbId: 1,
        title: 'Crash Landing on You',
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('is a series'));
    });

    test('a movie title resolves its single full-movie entry', () async {
      final client = _dramacoolClient(
        detailHtml: _movieDetailHtml,
        embedHtml: _embedHtmlThirdPlayer,
      );
      final result = await Dramacool.loadMovie(
        tmdbId: 1,
        title: 'Some Movie',
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/stream.m3u8');
    });

    test('a search failure is a graceful not-found, not a throw', () async {
      final client = MockClient((_) async => http.Response('boom', 500));
      final result = await Dramacool.loadEpisode(
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 1,
        title: 'Crash Landing on You',
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Madurai'));
    });

    test('an unlisted episode is a graceful not-found', () async {
      final client = _dramacoolClient(
        detailHtml: _seriesDetailHtml,
        embedHtml: _embedHtmlNoPlayer,
      );
      final result = await Dramacool.loadEpisode(
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 99,
        title: 'Crash Landing on You',
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('episode 99'));
    });

    test('the loader routes Madurai for movies and episodes', () async {
      final client = _dramacoolClient(
        detailHtml: _seriesDetailHtml,
        embedHtml: _embedHtmlThirdPlayer,
      );
      final movie = await ProviderLoader.loadMovieFromProvider(
        provider: VideoProvider.directDramacool,
        movieId: 1,
        scraperApiUrl: 'https://scraper.example',
        title: 'Some Movie',
        client: client,
      );
      // The mock search returns the series detail, so the movie path
      // reports it as a series — the routing itself is what is tested.
      expect(movie.success, isFalse);
      expect(movie.errorMessage, contains('is a series'));
      final episode = await ProviderLoader.loadTVFromProvider(
        provider: VideoProvider.directDramacool,
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 16,
        scraperApiUrl: 'https://scraper.example',
        title: null,
      );
      // No title reaches Dramacool's own validation before any
      // network call, which proves the switch routes to Madurai.
      expect(episode.success, isFalse);
      expect(episode.errorMessage, contains('Madurai: title is required'));
    });

    test('Madurai is a single constant: Madurai, direct:dramacool', () {
      expect(VideoProvider.directDramacool.displayName, 'Madurai');
      expect(VideoProvider.directDramacool.codeName, 'direct:dramacool');
      expect(VideoProvider.directDramacool.type,
          VideoProviderType.directDramacool);
      expect(VideoProvider.defaultOrder, contains('direct:dramacool'));
    });
  });
}
