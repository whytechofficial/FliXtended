import 'dart:convert';

import 'package:flixquest/models/movie_stream_metadata.dart';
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

  group('Beta 170 Fix 2 & 4: Hampi ranking, muxedAudioOrder, and production-caller capture', () {
    test('Castle.cleanAndOrderTracks ranks originalLanguage match (-2) above explicit isOriginal tie (-1)', () {
      final ordered = Castle.cleanAndOrderTracks(
        const [
          {'languageName': 'Hindi', 'isOriginal': true, 'existIndividualVideo': false},
          {'languageName': 'Tamil', 'existIndividualVideo': false},
          {'languageName': 'Telugu', 'existIndividualVideo': false},
        ],
        originalLanguage: 'te',
      );
      expect(ordered.first.name, 'Telugu');
    });

    test('Castle.expandSharedMuxTracks keeps muxedAudioLanguage=tel and attaches PMT muxedAudioOrder', () {
      final expanded = Castle.expandSharedMuxTracks(
        rawTracks: const [
          {'languageName': 'Hindi', 'existIndividualVideo': false},
          {'languageName': 'Telugu', 'existIndividualVideo': false},
          {'languageName': 'Malayalam', 'existIndividualVideo': false},
        ],
        sharedStreams: [
          RegularVideoLinks(
            url: 'https://cdn.example/saripodhaa/720.m3u8',
            quality: '720p',
            isM3U8: true,
          ),
        ],
        originalLanguage: 'te',
      );
      expect(expanded.first.server, 'Telugu');
      expect(expanded.first.muxedAudioLanguage, 'tel');
      expect(expanded.first.muxedAudioOrder, ['hin', 'tel', 'mal']);
      expect(expanded.first.effectiveMuxedAudioSpec, 'tel|hin,tel,mal');
    });

    test('MovieVideoLoader-shaped metadata caller passes te to Castle', () async {
      String? capturedOrigLang;
      Castle.loadMovieOverrideForTesting = ({
        required int movieId,
        String? title,
        int? releaseYear,
        int? runtimeMinutes,
        String? originalLanguage,
      }) async {
        capturedOrigLang = originalLanguage;
        return ProviderLoadResult(
          success: true,
          videoLinks: [
            RegularVideoLinks(
              url: 'https://cdn.example/1080.m3u8',
              quality: '1080p',
              server: 'Telugu',
              isM3U8: true,
              muxedAudioLanguage: 'tel',
            ),
          ],
          diagnostic: 'Hampi: origLang=${originalLanguage ?? 'null'}',
        );
      };

      final metadata = MovieStreamMetadata(
        movieId: 1219498,
        movieName: 'Saripodhaa Sanivaaram',
        releaseYear: 2024,
        runtime: 170,
        originalLanguage: 'te',
        backdropPath: null,
        elapsed: 0,
        isAdult: false,
        posterPath: null,
        releaseDate: '2024-08-29',
      );

      final res = await ProviderLoader.loadMovieFromProvider(
        provider: const VideoProvider(
          codeName: 'hampi',
          fullName: 'Hampi',
          type: VideoProviderType.directCastle,
        ),
        movieId: metadata.movieId!,
        scraperApiUrl: '',
        title: metadata.movieName,
        releaseYear: metadata.releaseYear,
        runtimeMinutes: metadata.runtime,
        originalLanguage: metadata.originalLanguage,
      );

      expect(capturedOrigLang, 'te');
      expect(res.success, isTrue);
      expect(res.diagnostic, contains('origLang=te'));
    });
  });

  group('Beta 170 Fix 1 & 4: Web play primary + promo-only h5_dl dummy guard', () {
    test(
      'Web play fake: streams resolutions plural + promo entry keeps valid only and diag has h5_play + dp_src',
      () async {
        final mockClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('/wefeed-h5-bff/web/subject/detail')) {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'subject': {
                    'subjectId': '101',
                    'detailPath': 'scene-telugu-own-dp',
                  },
                },
              }),
              200,
            );
          }
          if (url.contains('/wefeed-h5-bff/web/subject/play')) {
            expect(req.url.queryParameters['detail_path'], 'scene-telugu-own-dp');
            expect(req.headers.containsKey('Origin'), isFalse);
            expect(req.headers.containsKey('Authorization'), isFalse);
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'streams': [
                    {
                      'id': 's-promo',
                      'resourceLink': 'https://macdn.aoneroom.com/other/promo.mp4',
                      'resolutions': '480',
                      'size': '824720',
                      'duration': 23,
                    },
                    {
                      'id': 's-1080',
                      'resourceLink': 'https://cdn.example/video/1080.mp4',
                      'resolutions': '1080',
                      'size': '1500000000',
                      'duration': 7200,
                      'signCookie': 'k=v',
                    },
                    {
                      'id': 's-720',
                      'url': 'https://cdn.example/video/720.mp4',
                      'resolutions': '720',
                      'size': '900000000',
                      'duration': 7200,
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (url.contains('/wefeed-h5-bff/web/subject/download')) {
            return http.Response(
              jsonEncode({'code': 0, 'data': {'streams': [], 'downloads': []}}),
              200,
            );
          }
          if (url.contains('/wefeed-h5api-bff/subject/download')) {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'downloads': [
                    {
                      'id': 'promo',
                      'url': 'https://macdn.aoneroom.com/other/promo.mp4',
                      'resolutions': 0,
                      'size': '824720',
                      'duration': 23,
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

        final res = await Kanchipuram.playDubsH5(
          dubs: const [
            (
              label: 'Original',
              lanCode: 'te',
              sid: '101',
              dp: 'wrong-given-dp',
              isOriginal: true,
            ),
          ],
          isTv: false,
          client: mockClient,
        );

        expect(res.success, isTrue);
        expect(res.videoLinks, isNotNull);
        expect(res.videoLinks!.map((l) => l.quality), ['1080p', '720p']);
        expect(res.videoLinks!.first.headers?['Referer'], 'https://h5.aoneroom.com/');
        expect(res.videoLinks!.first.headers?['Cookie'], 'k=v');
        expect(res.diagnostic, contains('backend=web-play'));
        expect(res.diagnostic, contains('h5_play='));
        expect(res.diagnostic, contains('dp_src=detail'));
        expect(res.diagnostic, contains('cdn_ref=h5'));
      },
    );

    test('h5_dl fake promo-only returns null with dummy diag and is never success', () async {
      final mockClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'downloads': [
                {
                  'id': 'promo-1',
                  'url': 'https://macdn.aoneroom.com/other/legacy-promo.mp4',
                  'resolutions': 0,
                  'size': '824720',
                  'duration': 23,
                  'vipLocked': false,
                  'codecName': 'h264',
                },
              ],
            },
          }),
          200,
        );
      });

      final notes = <String>[];
      final res = await Kanchipuram.fetchH5ApiDownload(
        sid: '101',
        dp: 'scene-dp',
        isTv: false,
        client: mockClient,
        onLegDiag: notes.add,
      );

      expect(res, isNull);
      expect(notes.any((n) => n.contains('h5_dl=dummy')), isTrue);
    });

    test('Nalanda uses web-play primary per resolved dub when embed returns noSource', () async {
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
                  'subjectId': '301',
                  'detailPath': 'scene-given',
                  'lanName': 'Telugu',
                  'lanCode': 'te',
                  'isOriginal': true,
                },
              ],
            }),
            200,
          );
        }
        if (url.contains('/wefeed-h5-bff/web/subject/detail')) {
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {'subject': {'detailPath': 'scene-own'}},
            }),
            200,
          );
        }
        if (url.contains('/wefeed-h5-bff/web/subject/play')) {
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'streams': [
                  {
                    'id': 's1',
                    'resourceLink': 'https://cdn.example/scene/1080.mp4',
                    'resolutions': '1080',
                    'size': '1400000000',
                    'duration': 6500,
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
        tmdbId: 888001,
        title: 'Scene',
        releaseYear: 2024,
        client: mockClient,
      );

      expect(res.success, isTrue);
      expect(res.videoLinks!.first.quality, '1080p');
      expect(res.diagnostic, contains('backend=web-play'));
      expect(res.diagnostic, contains('h5_play='));
      expect(res.diagnostic, contains('dp_src=given'));
    });
  });
}
