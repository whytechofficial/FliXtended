import 'dart:convert';

import 'package:flixquest/models/movie_stream_metadata.dart';
import 'package:flixquest/video_providers/youtube.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _ytSearchResponse(List<Map<String, dynamic>> videos) => {
      'contents': {
        'twoColumnSearchResultsRenderer': {
          'primaryContents': {
            'sectionListRenderer': {
              'contents': [
                {
                  'itemSectionRenderer': {
                    'contents': [
                      for (final v in videos) {'videoRenderer': v},
                    ],
                  },
                },
              ],
            },
          },
        },
      },
    };

Map<String, dynamic> _ytVideo({
  required String videoId,
  required String title,
  String snippet = '',
  String duration = '2:15:00',
  String channelId = 'UCother',
}) =>
    {
      'videoId': videoId,
      'title': {
        'runs': [
          {'text': title},
        ],
      },
      'detailedMetadataSnippets': [
        {
          'snippetText': {
            'runs': [
              {'text': snippet},
            ],
          },
        },
      ],
      'lengthText': {'simpleText': duration},
      'ownerText': {
        'runs': [
          {
            'text': 'Channel',
            'navigationEndpoint': {
              'browseEndpoint': {'browseId': channelId},
            },
          },
        ],
      },
    };

Map<String, dynamic> _ytPlayerOk({
  required String videoId,
  required String title,
  required String shortDescription,
  int height = 1080,
  int lengthSeconds = 8100,
  String channelId = 'UCother',
}) =>
    {
      'playabilityStatus': {'status': 'OK'},
      'videoDetails': {
        'videoId': videoId,
        'title': title,
        'shortDescription': shortDescription,
        'lengthSeconds': '$lengthSeconds',
        'channelId': channelId,
      },
      'streamingData': {
        'formats': [
          {
            'itag': height >= 1080 ? 37 : 18,
            'url': 'https://rr1---sn.googlevideo.com/videoplayback?id=$videoId&h=$height',
            'mimeType': 'video/mp4; codecs="avc1.640028, mp4a.40.2"',
            'height': height,
            'width': height == 1080 ? 1920 : 640,
          },
        ],
      },
    };

void main() {
  group('Beta 176 Year-Evidence Classifier & Tiers', () {
    test('Thandavam shape: desc Released:2002 is exactStrong; (2012) is conflictVeto; reverse works',
        () {
      final mlVerdict = YouTube.evaluateYearVerdict(
        title: 'Thandavam Malayalam Full Movie',
        description: 'Released : 2002 | Starring Mohanlal',
        wantedTitle: 'Thandavam',
        releaseYear: 2002,
      );
      expect(mlVerdict.tierName, 'exactStrong');
      expect(mlVerdict.tierRank, 5);
      expect(mlVerdict.veto, isFalse);

      final taVerdict = YouTube.evaluateYearVerdict(
        title: 'Thandavam (2012) Tamil Full Movie',
        description: 'Vikram action movie',
        wantedTitle: 'Thandavam',
        releaseYear: 2002,
      );
      expect(taVerdict.tierName, 'conflictVeto');
      expect(taVerdict.veto, isTrue);

      // Reverse direction: 2012 Tamil film
      final reverseTa = YouTube.evaluateYearVerdict(
        title: 'Thandavam (2012) Tamil Full Movie',
        description: '',
        wantedTitle: 'Thandavam',
        releaseYear: 2012,
      );
      expect(reverseTa.tierName, 'exactStrong');
      expect(reverseTa.veto, isFalse);

      final reverseMl = YouTube.evaluateYearVerdict(
        title: 'Thandavam Malayalam Full Movie',
        description: 'Released : 2002',
        wantedTitle: 'Thandavam',
        releaseYear: 2012,
      );
      expect(reverseMl.tierName, 'conflictVeto');
      expect(reverseMl.veto, isTrue);
    });

    test('no-year, 2023 remaster of 2002, and copyright-only are kept (unknown/exact)',
        () {
      final noYear = YouTube.evaluateYearVerdict(
        title: 'Thandavam Malayalam Full Movie',
        description: 'Super hit Mohanlal movie',
        wantedTitle: 'Thandavam',
        releaseYear: 2002,
      );
      expect(noYear.tierName, 'unknown');
      expect(noYear.tierRank, 2);
      expect(noYear.veto, isFalse);

      final remasterOnly = YouTube.evaluateYearVerdict(
        title: 'Thandavam 4K Remastered 2023 Full Movie',
        description: 'Digitally restored 2023 version',
        wantedTitle: 'Thandavam',
        releaseYear: 2002,
      );
      expect(remasterOnly.tierName, 'unknown');
      expect(remasterOnly.veto, isFalse);
      expect(remasterOnly.suppressed, contains('remaster'));

      final remasterWithClaim = YouTube.evaluateYearVerdict(
        title: 'Thandavam 4K Remastered 2023 Full Movie',
        description: 'Original Release Year: 2002',
        wantedTitle: 'Thandavam',
        releaseYear: 2002,
      );
      expect(remasterWithClaim.tierName, 'exactStrong');
      expect(remasterWithClaim.suppressed, contains('remaster'));

      final copyrightOnly = YouTube.evaluateYearVerdict(
        title: 'Thandavam Full Movie',
        description: 'Copyright 2024 Classic Studio',
        wantedTitle: 'Thandavam',
        releaseYear: 2002,
      );
      expect(copyrightOnly.tierName, 'unknown');
      expect(copyrightOnly.veto, isFalse);
      expect(copyrightOnly.suppressed, contains('copyright'));
    });

    test('tiers: exactStrong(5) > exactWeak(4) > nearOne(3) > unknown(2) > nearTwo(1) > conflictVeto(0), weak mismatch=unknown',
        () {
      final near1 = YouTube.evaluateYearVerdict(
        title: 'Film (2003) Full Movie',
        description: '',
        wantedTitle: 'Film',
        releaseYear: 2002,
      );
      final unk = YouTube.evaluateYearVerdict(
        title: 'Film Full Movie',
        description: '',
        wantedTitle: 'Film',
        releaseYear: 2002,
      );
      final near2 = YouTube.evaluateYearVerdict(
        title: 'Film (2004) Full Movie',
        description: '',
        wantedTitle: 'Film',
        releaseYear: 2002,
      );
      final weakMismatch = YouTube.evaluateYearVerdict(
        title: 'Film 2015 Full Movie #2015',
        description: '',
        wantedTitle: 'Film',
        releaseYear: 2002,
      );
      expect(near1.tierRank, 3);
      expect(unk.tierRank, 2);
      expect(near2.tierRank, 1);
      expect(near2.veto, isFalse);
      expect(unk.tierRank, greaterThan(near2.tierRank));
      expect(weakMismatch.tierName, 'unknown');
      expect(weakMismatch.veto, isFalse);
    });

    test('numeric title 2018 (released 2023) is not self-vetoed', () {
      final noClaim = YouTube.evaluateYearVerdict(
        title: '2018 Malayalam Full Movie',
        description: 'Tovino Thomas survival drama',
        wantedTitle: '2018',
        releaseYear: 2023,
      );
      expect(noClaim.tierName, 'unknown');
      expect(noClaim.veto, isFalse);

      final with2023 = YouTube.evaluateYearVerdict(
        title: '2018 (2023) Malayalam Full Movie',
        description: '',
        wantedTitle: '2018',
        releaseYear: 2023,
      );
      expect(with2023.tierName, 'exactStrong');
      expect(with2023.veto, isFalse);
    });
  });

  group('Beta 176 YouTube.loadMovie Integration & Callers', () {
    test(
        'Thandavam 2002: language queries include 2002, 2012 Tamil vetoed, official-channel 2012 vetoed at Gate 2, exact-360p beats unknown-1080p',
        () async {
      final seenQueries = <String>[];
      final client = MockClient((req) async {
        if (req.url.path.contains('/youtubei/v1/search')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final q = (body['query'] ?? '').toString();
          seenQueries.add(q);
          return http.Response(
            jsonEncode(
              _ytSearchResponse([
                // 1080p unknown-year Malayalam upload
                _ytVideo(
                  videoId: 'ml_unk_1080',
                  title: 'Thandavam Malayalam Full Movie',
                  snippet: 'Watch full movie',
                ),
                // 360p exact-year Malayalam upload
                _ytVideo(
                  videoId: 'ml_exact_360',
                  title: 'Thandavam Malayalam Full Movie',
                  snippet: 'Released : 2002',
                ),
                // 2012 Tamil upload (vetoed at Gate 1)
                _ytVideo(
                  videoId: 'ta_2012_gate1',
                  title: 'Thandavam (2012) Tamil Full Movie',
                  snippet: 'Vikram',
                ),
                // Official-channel 2012 Tamil upload whose title in snippet has no year,
                // but videoDetails reveals (2012) -> must be vetoed at Gate 2!
                _ytVideo(
                  videoId: 'ta_official_2012',
                  title: 'Thandavam Tamil Full Movie',
                  snippet: 'Official upload',
                  channelId: 'UCofficial123',
                ),
              ]),
            ),
            200,
          );
        }
        if (req.url.path.contains('/youtubei/v1/player')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final vid = (body['videoId'] ?? '').toString();
          if (vid == 'ml_unk_1080') {
            return http.Response(
              jsonEncode(_ytPlayerOk(
                videoId: vid,
                title: 'Thandavam Malayalam Full Movie',
                shortDescription: 'Watch full movie',
                height: 1080,
              )),
              200,
            );
          }
          if (vid == 'ml_exact_360') {
            return http.Response(
              jsonEncode(_ytPlayerOk(
                videoId: vid,
                title: 'Thandavam Malayalam Full Movie',
                shortDescription: 'Released : 2002',
                height: 360,
              )),
              200,
            );
          }
          if (vid == 'ta_official_2012') {
            return http.Response(
              jsonEncode(_ytPlayerOk(
                videoId: vid,
                title: 'Thandavam (2012) Tamil Full Movie',
                shortDescription: 'Release Year: 2012',
                height: 1080,
                channelId: 'UCofficial123',
              )),
              200,
            );
          }
        }
        return http.Response('{}', 404);
      });

      final res = await YouTube.loadMovie(
        tmdbId: 12345,
        title: 'Thandavam',
        releaseYear: 2002,
        runtimeMinutes: 135,
        originalLanguage: 'ml',
        client: client,
      );

      expect(res.success, isTrue);
      // Every language query must include 2002, and total searches <= 15.
      expect(seenQueries.length, lessThanOrEqualTo(15));
      expect(seenQueries.every((q) => q.contains('2002')), isTrue);

      // Tamil 2012 must NOT be present!
      final langs = res.videoLinks!
          .map((l) => YouTube.languageOfSourceKey(l.quality ?? ''))
          .whereType<String>()
          .toSet();
      expect(langs, {'Malayalam'});

      // Exact-year 360p must beat unknown-year 1080p!
      expect(res.videoLinks!.first.url, contains('ml_exact_360'));
      expect(res.diagnostic, contains('exactStrong:2002(desc_label)'));
    });

    test('MovieStreamMetadata.effectiveReleaseYear derives year from releaseDate when releaseYear is 0 or null',
        () {
      final mZero = MovieStreamMetadata(
        backdropPath: null,
        elapsed: 0,
        movieId: 1,
        movieName: 'Thandavam',
        posterPath: null,
        releaseYear: 0,
        isAdult: false,
        releaseDate: '2002-07-12',
      );
      expect(mZero.effectiveReleaseYear, 2002);

      final mNull = MovieStreamMetadata(
        backdropPath: null,
        elapsed: 0,
        movieId: 1,
        movieName: 'Thandavam',
        posterPath: null,
        releaseYear: null,
        isAdult: false,
        releaseDate: '2023-05-05',
      );
      expect(mNull.effectiveReleaseYear, 2023);
    });
  });
}
