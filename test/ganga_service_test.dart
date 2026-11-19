import 'package:flixquest/services/daddylive_service.dart';
import 'package:flixquest/services/ganga_service.dart';
import 'package:flixquest/services/live_tv_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseGangaPlaylist', () {
    const sample = '''
#EXTM3U
#EXTINF:-1 tvg-id="DDNational.in@HD" tvg-logo="https://example.test/dd.png" http-user-agent="Mozilla/5.0 Chrome/147.0.0.0" group-title="Entertainment",DD National HD
https://fta.test/live/15/master.m3u8
#EXTINF:-1 tvg-id="ABPNews.in@SD" tvg-logo="https://example.test/abp.png" group-title="News",ABP News
https://abp.test/live/abpnews/master.m3u8
#EXTINF:-1 tvg-id="Broken.in@SD" group-title="News",Broken Channel
#EXTINF:-1 tvg-id="ABPNews.in@SD" group-title="News",ABP News again
https://abp.test/live/abpnews/master.m3u8
#EXTINF:-1 group-title="News",No Id
https://example.test/noid.m3u8
#EXTINF:-1 tvg-id="NotHttp.in@SD" group-title="News",Not Http
ftp://example.test/stream
''';

    test('parses entries with ids, names, categories and logos', () {
      final channels = parseGangaPlaylist(sample);

      expect(
        channels.map((channel) => channel.channel.id),
        <String>['ganga:DDNational.in@HD', 'ganga:ABPNews.in@SD'],
      );
      expect(
        channels.map((channel) => channel.channel.name),
        <String>['DD National HD', 'ABP News'],
      );
      expect(channels.first.channel.categories, <String>['Entertainment']);
      expect(channels.first.channel.logo, 'https://example.test/dd.png');
      expect(channels.first.url, 'https://fta.test/live/15/master.m3u8');
      expect(
        channels.last.channel.categories,
        <String>['News'],
      );
    });

    test('carries the playlist user agent into stream headers', () {
      final channels = parseGangaPlaylist(sample);

      expect(channels.first.headers,
          <String, String>{'User-Agent': 'Mozilla/5.0 Chrome/147.0.0.0'});
      expect(channels.last.headers, isEmpty);
    });

    test('skips broken entries and keeps the first of a repeated id', () {
      final channels = parseGangaPlaylist(sample);

      expect(channels, hasLength(2));
      expect(
        channels.map((channel) => channel.channel.name),
        isNot(contains('ABP News again')),
      );
    });
  });

  group('GangaService', () {
    test('offers the curated 151-channel catalog from the bundled playlist',
        () async {
      final service = GangaService();
      addTearDown(service.close);

      final catalog = await service.getCatalog();

      expect(catalog.channels, hasLength(151));
      expect(
        catalog.channels.map((channel) => channel.name),
        <String>[
          'DD National HD',
          'DD India',
          'DD News',
          'DD Malayalam',
          'DD Bharati',
          'DD Urdu',
          'DD Sports',
          'DD Sports HD',
          'ABP News',
          'CNN News18',
          'India Today',
          'NDTV 24x7',
          'Manorama News',
          'Mathrubhumi News',
          'B4U Movies',
          'B4U Kadak',
          'B4U Bhojpuri',
          'Shemaroo Josh',
          'The Movie Club',
          'Pitaara',
          'Maha Movie',
          '9X Jalwa',
          '9X Tashan',
          '9X Jhakaas',
          '7S Music',
          'Kabaddi 24x7',
          'News18 Kerala',
          'Asianet News',
          'Asianet Suvarna News',
          'Kappa TV',
          'Kaumudy TV',
          'Shalom',
          'Shalom Global',
          'Amrita TV',
          'Media One',
          'Reporter TV',
          'Safari TV',
          'Asianet HD',
          'Asianet Movies',
          'Asianet Middle East',
          'Sun Surya HD',
          'Mazhavil Manorama SD',
          'Mazhavil Manorama HD',
          'Kairali TV',
          'Kairali News',
          'Kairali We',
          'Jaihind TV',
          'Jeevan TV',
          'Flowers TV USA',
          'Suriya TV',
          'Suriyan TV',
          'Makkal TV',
          'Surya Samachar',
          'Colors Tamil HD',
          'Star Vijay UK',
          'Kalaignar TV',
          'Kalaignar Murasu',
          'Kalaignar Seithigal',
          'Polimer TV',
          'Polimer News',
          'Puthuyugam TV',
          'Vendhar TV',
          'Tamil Janam',
          'ETV Josh',
          'ETV Comedy',
          'ETV News',
          'Star Maa HD',
          'Star Maa Movies HD',
          'Zee Telugu HD',
          'Sun Gemini',
          'Zee Telugu News',
          'Anand TV (United Kingdom)',
          'Big TV 24x7',
          'C Malayalam TV',
          'CCV',
          'Goodness TV',
          'Harvest TV Keralam',
          'Kalika TV',
          'Kerala Vision',
          'Kite Victers',
          'Magnavision TV',
          'News Malayalam 24x7',
          'Potta-Divine TV USA',
          'Pravasi Channel',
          'Raj Musix Malayalam',
          'Real News Kerala',
          'UTV Palakkad',
          'VCV',
          '24 News',
          'Raj News Malayalam',
          'Sony Yay!',
          'Aaryaa TV',
          'Aastha Tamil',
          'Angel TV',
          'Angel TV America',
          'Angel TV Indo-China',
          'Angel TV Indonesia',
          'Arputhar Yesu TV',
          'Bhagyam TV',
          'Chithiram',
          'DD Tamil',
          'DD Tamil HD',
          'Dhool TV',
          'Gem TV',
          'Hebron TV',
          'History TV18 HD',
          'Hosanna TV',
          'Joy TV',
          'Life TV (India)',
          'M Nadu TV',
          'Madha TV',
          'Madhimugam TV',
          'Malai Murasu TV',
          'Marutam TV',
          'Mei Alai TV',
          'Moon TV',
          'Nambikkai TV',
          'NDTV Good Times',
          'News 7 Tamil',
          'News J',
          'News Tamil 24x7',
          'News18 Tamil Nadu',
          'NH Tamil Gold',
          'Oli TV (India)',
          'Peppers TV',
          'Puthiya Thalaimurai',
          'Sai TV',
          'Sairam TV',
          'Sana TV',
          'Sankara TV',
          'Shakthi TV',
          'Sivan TV',
          'Subin TV',
          'SVBC 2',
          'TamilVision-TV',
          'Thalaa TV',
          'Tunes 6',
          'Vaanavil TV',
          'Vasanth TV',
          'Velicham TV',
          'Verbum TV',
          'Village TV',
          'WOW Kidz Tamil',
          'Aaseervatham TV',
          'Isai Aruvi',
          'MK Six',
          'Movies Now HD',
          'Puthiya Thalaimurai Express',
          'Sathiyam TV',
          'Sirippoli TV',
          'Tamilan TV',
        ],
      );
      expect(catalog.epg.days, isEmpty);
      expect(
        catalog.categories,
        <String>[
          'Animation',
          'Comedy',
          'Culture',
          'Documentary',
          'Education',
          'Entertainment',
          'General',
          'Kids',
          'Lifestyle',
          'Movies',
          'Music',
          'News',
          'Religious',
          'Sports',
        ],
      );
    });

    test('plays the playlist URL directly, with its headers', () async {
      final service = GangaService();
      addTearDown(service.close);

      final stream = await service.getStream('ganga:DDNational.in@HD');

      expect(stream.url, 'https://fta.ektv.in/live/15/master.m3u8');
      expect(stream.mediaType, 'hls');
      expect(
        stream.headers['User-Agent'],
        startsWith('Mozilla/5.0 (Windows NT 10.0; Win64; x64)'),
      );
    });

    test('plays a plain stream without headers', () async {
      final service = GangaService();
      addTearDown(service.close);

      final stream = await service.getStream('DDNews.in@SD');

      expect(stream.url, 'https://mumbai-edge.smartplaytv.in/DDNews/index.m3u8');
      expect(stream.headers, isEmpty);
    });

    test('plays a restream entry directly', () async {
      final service = GangaService();
      addTearDown(service.close);

      final stream = await service.getStream('ganga:Asianet.in@HD');

      expect(
        stream.url,
        'https://da86m1sqpm3o0.cloudfront.net/28072023/smil:starasianet.smil/chunklist_b1928000.m3u8',
      );
      expect(stream.mediaType, 'hls');
      expect(stream.headers, isEmpty);
    });

    test('plays an fta.ektv.in restream with its Chrome user agent', () async {
      final service = GangaService();
      addTearDown(service.close);

      final stream =
          await service.getStream('ganga:MazhavilManorama.in@HD');

      expect(stream.url, 'https://fta.ektv.in/live/245/master.m3u8');
      expect(
        stream.headers['User-Agent'],
        startsWith('Mozilla/5.0 (Windows NT 10.0; Win64; x64)'),
      );
    });

    test('plays a swept Malayalam/Tamil entry from the bundled playlist',
        () async {
      final service = GangaService();
      addTearDown(service.close);

      final tamil = await service.getStream('ganga:DDTamil.in@HD');
      expect(
        tamil.url,
        'https://cdn.pishow.tv/ott/live/1737/master.m3u8',
      );
      expect(tamil.headers, isEmpty);

      final kerala = await service.getStream('ganga:News18Kerala.in@SD');
      expect(
        kerala.url,
        'https://n18syndication.akamaized.net/bpk-tv/News18_Kerala_NW18_MOB/output01/master.m3u8',
      );
    });

    test('reports an unknown channel as unplayable', () async {
      final service = GangaService();
      addTearDown(service.close);

      await expectLater(
        service.getStream('ganga:NoSuchChannel.in@SD'),
        throwsA(isA<DaddyLiveException>().having(
          (error) => error.message,
          'message',
          'The channel returned no playable stream.',
        )),
      );
    });
  });

  group('LiveTvSource with Ganga', () {
    test('tells the source from a channel ID', () {
      expect(LiveTvSource.forChannel('ganga:DDNews.in@SD'),
          LiveTvSource.ganga);
      expect(LiveTvSource.forChannel('51'), LiveTvSource.daddyLive);
    });

    test('Ganga has no schedule, like Abay', () {
      expect(LiveTvSource.ganga.hasSchedule, isFalse);
    });

    test('Ganga keeps its own store', () {
      expect(LiveTvSource.ganga.id, 'ganga');
      expect(LiveTvSource.ganga.label, 'Ganga');
    });
  });
}
