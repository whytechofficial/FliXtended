import 'dart:convert';

import 'package:flixquest/video_providers/castle.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
  });

  tearDown(() {
    Castle.loadMovieOverrideForTesting = null;
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = null;
  });

  group('Beta 169 Fix 1: Hampi movie originalLanguage loader-level wiring', () {
    test(
      'ProviderLoader.loadMovieFromProvider passes originalLanguage=te to Castle and Saripodhaa-shaped shared-mux ranks Telugu/tel first',
      () async {
        String? capturedOriginalLanguage;
        int? capturedMovieId;
        String? capturedTitle;

        Castle.loadMovieOverrideForTesting = ({
          required int movieId,
          String? title,
          int? releaseYear,
          int? runtimeMinutes,
          String? originalLanguage,
        }) async {
          capturedMovieId = movieId;
          capturedTitle = title;
          capturedOriginalLanguage = originalLanguage;
          final rawTracks = <Map<String, dynamic>>[
            {'languageName': 'Hindi', 'existIndividualVideo': false},
            {'languageName': 'Kannada', 'existIndividualVideo': false},
            {'languageName': 'Malayalam', 'existIndividualVideo': false},
            {'languageName': 'Tamil', 'existIndividualVideo': false},
            {'languageName': 'Telugu', 'existIndividualVideo': false},
          ];
          final expanded = Castle.expandSharedMuxTracks(
            rawTracks: rawTracks,
            sharedStreams: [
              RegularVideoLinks(
                url: 'https://cdn.example/saripodhaa_1080.mp4',
                quality: '1080p',
                isM3U8: false,
              ),
              RegularVideoLinks(
                url: 'https://cdn.example/saripodhaa_720.mp4',
                quality: '720p',
                isM3U8: false,
              ),
            ],
            originalLanguage: originalLanguage,
          );
          return ProviderLoadResult(
            success: true,
            videoLinks: expanded,
            diagnostic:
                'Hampi: castle shared-mux origLang=${originalLanguage ?? 'null'}',
          );
        };

        const hampiProvider = VideoProvider(
          codeName: 'hampi',
          fullName: 'Hampi',
          type: VideoProviderType.directCastle,
        );

        final res = await ProviderLoader.loadMovieFromProvider(
          provider: hampiProvider,
          movieId: 1219498,
          scraperApiUrl: '',
          title: 'Saripodhaa Sanivaaram',
          releaseYear: 2024,
          runtimeMinutes: 170,
          originalLanguage: 'te',
        );

        expect(capturedMovieId, 1219498);
        expect(capturedTitle, 'Saripodhaa Sanivaaram');
        expect(capturedOriginalLanguage, 'te');
        expect(res.success, isTrue);
        expect(res.videoLinks, isNotNull);
        expect(res.videoLinks!, isNotEmpty);
        expect(res.videoLinks!.first.server, 'Telugu');
        expect(res.videoLinks!.first.muxedAudioLanguage, 'tel');
        expect(res.diagnostic, contains('origLang=te'));
      },
    );
  });

  group('Beta 169 Fix 3: shared h5-api download leg + merged diagnostics', () {
    test(
      'Kanchipuram.fetchH5ApiDownload sends exact Miku headers (no Origin/Authorization) and filters vipLocked, <20MB movie, and /other/',
      () async {
        Map<String, String>? capturedHeaders;
        Uri? capturedUri;

        final mockClient = MockClient((req) async {
          capturedHeaders = req.headers;
          capturedUri = req.url;
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'downloads': [
                  {
                    'id': 'dl-1080',
                    'url': 'https://cdn.example/movie/1080.mp4',
                    'resolutions': 1080,
                    'size': 1500000000,
                    'vipLocked': false,
                  },
                  {
                    'id': 'dl-vip',
                    'url': 'https://cdn.example/movie/4k.mp4',
                    'resolutions': 2160,
                    'size': 3000000000,
                    'vipLocked': true,
                  },
                  {
                    'id': 'dl-small',
                    'url': 'https://cdn.example/movie/promo.mp4',
                    'resolutions': 480,
                    'size': 5000000,
                    'vipLocked': false,
                  },
                  {
                    'id': 'dl-other',
                    'url': 'https://cdn.example/other/sample.mp4',
                    'resolutions': 720,
                    'size': 800000000,
                    'vipLocked': false,
                  },
                  {
                    'id': 'dl-720',
                    'url': 'https://cdn.example/movie/720.mp4',
                    'resolutions': 720,
                    'size': 900000000,
                    'vipLocked': false,
                  },
                ],
              },
            }),
            200,
          );
        });

        final legNotes = <String>[];
        final res = await Kanchipuram.fetchH5ApiDownload(
          sid: '12345',
          dp: 'saripodhaa-sanivaaram',
          isTv: false,
          client: mockClient,
          onLegDiag: legNotes.add,
        );

        expect(capturedUri.toString(),
            contains('https://h5-api.aoneroom.com/wefeed-h5api-bff/subject/download'));
        expect(capturedUri!.queryParameters['subjectId'], '12345');
        expect(capturedUri!.queryParameters['detailPath'], 'saripodhaa-sanivaaram');
        expect(capturedHeaders, isNotNull);
        expect(capturedHeaders!['User-Agent'], contains('Pixel 8'));
        expect(capturedHeaders!['Referer'], contains('/spa/videoPlayPage/'));
        expect(capturedHeaders!['Accept'], 'application/json');
        expect(capturedHeaders!['X-No-High-Risk-Restrict'], '1');
        expect(capturedHeaders!.containsKey('Origin'), isFalse);
        expect(capturedHeaders!.containsKey('Authorization'), isFalse);

        expect(res, isNotNull);
        final downloads = res!.data['downloads'] as List;
        expect(downloads.length, 2);
        expect(downloads.map((d) => (d as Map)['id']), ['dl-1080', 'dl-720']);
        expect(legNotes, contains('h5_dl=200(n=2)'));
      },
    );

    test(
      'NetMirror: embed noSource + resolve 2 dubs + h5-api download success returns dub qualities with h5_dl diag',
      () async {
        final mockClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('/api/embed')) {
            return http.Response(jsonEncode({'ok': false}), 404);
          }
          if (url.contains('/api/variants-tmdb/')) {
            return http.Response(jsonEncode({'variants': []}), 200);
          }
          if (url.contains('/api/aoneroom/resolve')) {
            return http.Response(
              jsonEncode({
                'ok': true,
                'dubs': [
                  {
                    'subjectId': '101',
                    'detailPath': 'movie-te',
                    'lanName': 'Telugu',
                    'lanCode': 'te',
                    'isOriginal': true,
                  },
                  {
                    'subjectId': '102',
                    'detailPath': 'movie-hi',
                    'lanName': 'Hindi',
                    'lanCode': 'hi',
                    'isOriginal': false,
                  },
                ],
              }),
              200,
            );
          }
          if (url.contains('/wefeed-h5api-bff/subject/download')) {
            final sid = req.url.queryParameters['subjectId'];
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'downloads': [
                    {
                      'id': 'dl-$sid-1080',
                      'url': 'https://cdn.example/$sid/1080.mp4',
                      'resolutions': 1080,
                      'size': 1200000000,
                      'vipLocked': false,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final res = await NetMirror.loadMovie(
          tmdbId: 999001,
          title: 'Test Movie',
          releaseYear: 2024,
          client: mockClient,
        );

        expect(res.success, isTrue);
        expect(res.videoLinks, isNotNull);
        expect(res.videoLinks!.length, 2);
        expect(res.videoLinks!.first.server, 'Original');
        expect(res.videoLinks!.first.headers?['Referer'],
            'https://h5.aoneroom.com/');
        expect(res.diagnostic, contains('h5_dl=200(n=1)'));
      },
    );

    test(
      'NetMirror: embed noSource + h5-api download empty fails honestly with embed and h5_dl in diag',
      () async {
        final mockClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('/api/embed')) {
            return http.Response(jsonEncode({'ok': false}), 404);
          }
          if (url.contains('/api/variants-tmdb/')) {
            return http.Response(jsonEncode({'variants': []}), 200);
          }
          if (url.contains('/api/aoneroom/resolve')) {
            return http.Response(
              jsonEncode({
                'ok': true,
                'dubs': [
                  {
                    'subjectId': '201',
                    'detailPath': 'movie-empty',
                    'lanName': 'Hindi',
                    'lanCode': 'hi',
                    'isOriginal': true,
                  },
                ],
              }),
              200,
            );
          }
          if (url.contains('/wefeed-h5api-bff/subject/download')) {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {'downloads': []},
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final res = await NetMirror.loadMovie(
          tmdbId: 999002,
          title: 'Empty Movie',
          releaseYear: 2024,
          client: mockClient,
        );

        expect(res.success, isFalse);
        expect(res.diagnostic, isNotNull);
        expect(res.diagnostic, contains('h5_dl=empty'));
      },
    );

    test(
      'Kanchipuram: standalone H5 fail + Play v2 fail merges BOTH standalone H5 legs and Play v2 diag into final diagnostic',
      () async {
        final mockClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('h5.aoneroom.com/wefeed-h5-bff/web/subject/search')) {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'items': [
                    {
                      'subjectId': '555',
                      'detailPath': 'test-film-555',
                      'title': 'Test Film',
                      'subjectType': 1,
                      'releaseDate': '2024-05-01',
                    }
                  ],
                },
              }),
              200,
            );
          }
          if (url.contains('h5.aoneroom.com/wefeed-h5-bff/web/subject/detail')) {
            return http.Response('{}', 404);
          }
          if (url.contains('h5-api.aoneroom.com/wefeed-h5api-bff/subject/download')) {
            return http.Response('{}', 403);
          }
          if (url.contains('h5.aoneroom.com/wefeed-h5-bff/web/subject/')) {
            return http.Response('{}', 403);
          }
          if (url.contains('/wefeed-h5api-bff/subject/search')) {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'items': [
                    {
                      'subjectId': '555',
                      'detailPath': 'test-film-555',
                      'title': 'Test Film',
                      'subjectType': 1,
                      'releaseDate': '2024-05-01',
                    }
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final res = await Kanchipuram.loadMovie(
          tmdbId: 999003,
          title: 'Test Film',
          releaseYear: 2024,
          hostsOverride: const ['https://h5-api.aoneroom.com'],
          resolveHostOverride: 'https://invalid.local',
          client: mockClient,
        );

        expect(res.success, isFalse);
        expect(res.diagnostic, isNotNull);
        expect(res.diagnostic, contains('h5_search=200'));
        expect(res.diagnostic, contains('h5_dl=403'));
        expect(res.diagnostic, contains('play_v2='));
      },
    );
  });
}
