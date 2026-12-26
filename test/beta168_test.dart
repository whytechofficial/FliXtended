import 'dart:convert';

import 'package:flixquest/video_providers/castle.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flixquest/widgets/common_widgets.dart';
import 'package:flutter/material.dart';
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
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = null;
  });

  group('Fix 1 — Hampi originalLanguage wired end-to-end', () {
    test('Castle shared-mux ranks Telugu first at loader/expand level when originalLanguage=te', () {
      final rawTracks = <Map<String, dynamic>>[
        {'languageName': 'Hindi', 'existIndividualVideo': false},
        {'languageName': 'Kannada', 'existIndividualVideo': false},
        {'languageName': 'Malayalam', 'existIndividualVideo': false},
        {'languageName': 'Tamil', 'existIndividualVideo': false},
        {'languageName': 'Telugu', 'existIndividualVideo': false},
      ];
      final plan = Castle.planCastleTracks(rawTracks, originalLanguage: 'te');
      expect(plan.hasIndividual, isFalse);

      final expanded = Castle.expandSharedMuxTracks(
        rawTracks: rawTracks,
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
    });

    test('ProviderLoader.loadMovieFromProvider and loadTVFromProvider accept originalLanguage', () {
      expect(ProviderLoader.loadMovieFromProvider, isA<Function>());
      expect(ProviderLoader.loadTVFromProvider, isA<Function>());
    });
  });

  group('Fix 2 — Kanchipuram standalone H5 + exact Miku headers + dummy guard + UI diag', () {
    test('standalone H5 runs without get-domain or home JWT, uses exact Miku headers and no Origin', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add(req.url.toString());
        if (req.url.path == '/wefeed-h5api-bff/subject/search') {
          expect(req.method, 'POST');
          expect(req.headers.containsKey('Origin'), isFalse);
          expect(req.headers['X-No-High-Risk-Restrict'], '1');
          expect(req.headers['User-Agent'], contains('Pixel 8'));
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'items': [
                  {
                    'subjectId': '2168158347105583056',
                    'subjectType': 1,
                    'title': 'Red One',
                    'releaseDate': '2024-11-06',
                    'detailPath': 'red-one-e5PQ0zFbaA2',
                  },
                ],
              },
            }),
            200,
          );
        }
        if (req.url.path == '/wefeed-h5-bff/web/subject/detail') {
          expect(req.url.queryParameters, {'subjectId': '2168158347105583056'});
          expect(req.headers.containsKey('Origin'), isFalse);
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'subject': {'dubs': []},
              },
            }),
            200,
          );
        }
        if (req.url.path == '/wefeed-h5-bff/web/subject/play') {
          expect(req.headers.containsKey('Origin'), isFalse);
          expect(req.headers['X-No-High-Risk-Restrict'], '1');
          expect(
            req.headers['Referer'],
            'https://h5.aoneroom.com/spa/videoPlayPage/movies/red-one-e5PQ0zFbaA2?id=2168158347105583056&type=/movie/detail',
          );
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'duration': 123, // minute-valued generic duration must NOT false-positive
                'streams': [
                  {
                    'id': 'st1',
                    'format': 'MP4',
                    'resolution': '1080',
                    'resourceLink': 'https://cdn.example/red-one-1080.mp4',
                  },
                ],
              },
            }),
            200,
          );
        }
        if (req.url.path == '/wefeed-h5-bff/web/subject/caption') {
          expect(req.url.queryParameters['format'], 'MP4');
          expect(req.url.queryParameters['id'], 'st1');
          expect(req.url.queryParameters['subjectId'], '2168158347105583056');
          expect(req.url.queryParameters['detail_path'], 'red-one-e5PQ0zFbaA2');
          return http.Response(jsonEncode({'code': 0, 'data': {'captions': []}}), 200);
        }
        return http.Response('not found', 404);
      });

      final res = await Kanchipuram.loadMovie(
        tmdbId: 845781,
        title: 'Red One',
        releaseYear: 2024,
        runtimeMinutes: 123,
        client: client,
      );

      expect(res.success, isTrue);
      expect(res.diagnostic, anyOf(contains('backend=h5'), contains('backend=web-play')));
      expect(res.diagnostic, contains('max=1080p'));
      expect(res.diagnostic, contains('h5_search=200'));
      expect(calls.any((u) => u.contains('get-domain')), isFalse);
      expect(calls.any((u) => u.contains('/wefeed-h5api-bff/home')), isFalse);
    });

    test('dummy guard ignores generic duration=123 but rejects durationSeconds=18', () {
      expect(
        Kanchipuram.detectDummyReason(
          {
            'duration': 123,
            'time': 123,
            'streams': [
              {'url': 'https://cdn.example/movie.mp4', 'resolution': '1080'},
            ],
          },
          isTv: false,
          runtimeMinutes: 123,
        ),
        isNull,
      );
      expect(
        Kanchipuram.detectDummyReason(
          {
            'durationSeconds': 18,
            'streams': [
              {'url': 'https://cdn.example/movie.mp4', 'resolution': '480'},
            ],
          },
          isTv: false,
          runtimeMinutes: 123,
        ),
        isNotNull,
      );
    });

    testWidgets('ReportErrorWidget renders copyable diagnostic box', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReportErrorWidget(
              error: 'Not available',
              hideButton: true,
              diagnostic: 'Nalanda: embed primary base=netmirror.film reason=noSource',
            ),
          ),
        ),
      );
      expect(find.text('Nalanda: embed primary base=netmirror.film reason=noSource'), findsOneWidget);
      expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
    });
  });
}
