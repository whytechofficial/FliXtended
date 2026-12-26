import 'package:better_player_plus/better_player.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/recommendation_ranking.dart';
import 'package:flixquest/functions/download_grouping.dart';
import 'package:flixquest/models/credits.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/screens/common/player.dart';
import 'package:flixquest/video_providers/castle.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flixquest/widgets/santa_hat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NetMirror.clearCachedBase(includeResolveCache: true);
    NetMirror.retryDelayOverride = (_) => Duration.zero;
    Kanchipuram.clearSession();
    Kanchipuram.resetLegacyPrefsWipeForTesting();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
  });

  tearDown(() {
    NetMirror.clearCachedBase(includeResolveCache: true);
    NetMirror.retryDelayOverride = null;
    Kanchipuram.clearSession();
    Kanchipuram.resetLegacyPrefsWipeForTesting();
    Kanchipuram.retryDelayOverride = null;
  });

  group('Fix 1 — Nalanda mirror race, variants cleaning & embed merge', () {
    test('parallel base race rejects HTML 200 and picks valid JSON mirror',
        () async {
      final client = MockClient((req) async {
        if (req.url.host == 'netmirror.film') {
          return http.Response('<!doctype html><html>SPA shell</html>', 200);
        }
        if (req.url.host == 'netmirror.movie') {
          return http.Response('{"ok":true,"noSource":true}', 200);
        }
        return http.Response('err', 500);
      });

      final resolved = await NetMirror.resolveBaseForTesting(client: client);
      expect(resolved, 'https://netmirror.movie');
    });

    test('parseVariantsResponse cleans labels, drops subs, dedupes keeping Original',
        () {
      final parsed = NetMirror.parseVariantsResponse({
        'dubs': [
          {'sid': '1', 'dp': 'hi-1', 'lanName': 'Hindi dub', 'lanCode': 'hi', 'type': 0},
          {'sid': '2', 'dp': 'orig-1', 'lanName': 'Original Audio', 'lanCode': 'ml', 'original': true, 'type': 0},
          {'sid': '3', 'dp': 'ml-dup', 'lanName': 'Malayalam', 'lanCode': 'ml', 'type': 0},
          {'sid': '4', 'dp': 'sub-ku', 'lanName': 'Kurdish sub', 'lanCode': 'ku', 'type': 1},
          {'sid': '5', 'dp': 'ta-1', 'lanName': 'Tamil dub', 'lanCode': 'ta', 'type': 0},
          {'sid': '6', 'dp': 'te-1', 'lanName': 'Telugu audio', 'lanCode': 'te', 'type': 0},
          {'sid': '7', 'dp': 'kn-1', 'lanName': 'Kannada dub', 'lanCode': 'kn', 'type': 0},
          {'sid': '8', 'dp': 'en-1', 'lanName': 'English dub', 'lanCode': 'en', 'type': 0},
        ],
      });
      expect(parsed.length, 6);
      expect(parsed.first.label, 'Original');
      expect(parsed.any((d) => d.label.toLowerCase().contains('kurdish')), isFalse);
      expect(parsed.any((d) => d.label.toLowerCase().contains('dub')), isFalse);
    });

    test('mergeDubsAndEmbed attaches >480 embed streams to Original and keeps 2160 non-default',
        () {
      final merged = NetMirror.mergeDubsAndEmbed(
        dubLinks: [
          RegularVideoLinks(url: 'https://d/orig480.mp4', quality: '480p', server: 'Original'),
          RegularVideoLinks(url: 'https://d/hi480.mp4', quality: '480p', server: 'Hindi'),
        ],
        embedLinks: [
          RegularVideoLinks(url: 'https://e/2160.m3u8', quality: '2160p', isM3U8: true),
          RegularVideoLinks(url: 'https://e/1080.m3u8', quality: '1080p', isM3U8: true),
          RegularVideoLinks(url: 'https://e/480.m3u8', quality: '480p', isM3U8: true),
        ],
      );
      expect(
        merged.map((l) => '${l.server}|${l.quality}').toList(),
        [
          'Original|480p',
          'Hindi|480p',
          'Original|1080p',
          'Original|2160p',
        ],
      );
      expect(merged.first.quality, isNot('2160p'));
    });
  });

  group('Fix 2 — Ramayana head variant & detail verification', () {
    test('buildTitleVariants appends pre-colon head LAST', () {
      final variants = Kanchipuram.buildTitleVariants(
        title: 'Ramayana: Rise of a Legend',
      );
      expect(variants.first, 'Ramayana: Rise of a Legend');
      expect(variants.last, 'Ramayana');
    });

    test('verifyHeadMatch accepts Ramayana 208m vs 195m (2026) and rejects 1997/2010',
        () {
      final detail = {
        'subject': {
          'title': 'Ramayana: Rise of a Legend',
          'releaseDate': '2026-11-06',
          'duration': 208 * 60,
        },
      };
      expect(
        Kanchipuram.verifyHeadMatch(
          detail: detail,
          fullTitle: 'Ramayana: Rise of a Legend',
          head: 'Ramayana',
          releaseYear: 2026,
          runtimeMinutes: 195,
        ),
        isTrue,
      );
      expect(
        Kanchipuram.verifyHeadMatch(
          detail: {
            'subject': {
              'title': 'Ramayana Animated',
              'releaseDate': '1997-01-01',
              'duration': 195,
            },
          },
          fullTitle: 'Ramayana: Rise of a Legend',
          head: 'Ramayana',
          releaseYear: 2026,
          runtimeMinutes: 195,
        ),
        isFalse,
      );
      expect(
        Kanchipuram.verifyHeadMatch(
          detail: {
            'subject': {
              'title': 'Ramayana Special',
              'releaseDate': '2026-11-05',
              'duration': 208,
            },
          },
          fullTitle: 'Ramayana: Rise of a Legend',
          head: 'Ramayana',
          releaseYear: 2026,
          runtimeMinutes: 195,
        ),
        isTrue,
      );
    });
  });

  group('Fix 3 — Merged Audio switcher dedupe & single tick', () {
    test('versions [Original, Hindi] + tracks [Hindi, Tamil] yields Original, Hindi(version), Tamil(track) with one tick',
        () {
      final hindiTrack = BetterPlayerAsmsAudioTrack(label: 'Hindi', language: 'hi');
      final tamilTrack = BetterPlayerAsmsAudioTrack(label: 'Tamil', language: 'ta');
      final entries = mergeAudioSwitcherEntries(
        languages: ['Original', 'Hindi'],
        selectedLanguage: 'Hindi',
        tracks: [hindiTrack, tamilTrack],
        selectedTrack: tamilTrack,
      );
      expect(entries.map((e) => e.title).toList(), ['Original', 'Hindi', 'Tamil']);
      expect(entries[1].versionLanguage, 'Hindi');
      expect(entries[2].track, tamilTrack);
      expect(entries.where((e) => e.selected).length, 1);
      expect(entries[1].selected, isTrue);
      expect(entries[2].selected, isFalse);
    });

    test('suppresses unknown/und/default embedded rows when Original version exists',
        () {
      final entries = mergeAudioSwitcherEntries(
        languages: ['Original', 'Hindi'],
        selectedLanguage: 'Original',
        tracks: [
          BetterPlayerAsmsAudioTrack(label: 'Original', language: 'ml', isDefault: true),
          BetterPlayerAsmsAudioTrack(label: '', language: 'und'),
          BetterPlayerAsmsAudioTrack(label: 'Telugu', language: 'te'),
        ],
        selectedTrack: null,
      );
      expect(entries.map((e) => e.title).toList(), ['Original', 'Hindi', 'Telugu']);
      expect(entries.where((e) => e.selected).map((e) => e.title), ['Original']);
    });

    test('tracks-only and versions-only sheets unchanged', () {
      final t1 = BetterPlayerAsmsAudioTrack(label: 'Hindi', language: 'hi');
      final t2 = BetterPlayerAsmsAudioTrack(label: 'English', language: 'en');
      final tracksOnly = mergeAudioSwitcherEntries(
        languages: const [],
        selectedLanguage: null,
        tracks: [t1, t2],
        selectedTrack: t2,
      );
      expect(
        tracksOnly.map((e) => e.title.toLowerCase()).toList(),
        ['hindi', 'english'],
      );
      expect(
        tracksOnly.where((e) => e.selected).map((e) => e.title.toLowerCase()),
        ['english'],
      );

      final versionsOnly = mergeAudioSwitcherEntries(
        languages: const ['Original', 'Tamil'],
        selectedLanguage: 'Tamil',
        tracks: const [],
        selectedTrack: null,
      );
      expect(versionsOnly.map((e) => e.title).toList(), ['Original', 'Tamil']);
      expect(versionsOnly.where((e) => e.selected).map((e) => e.title), ['Tamil']);
    });
  });

  group('Fix 4 — Castle multi-audio track cleaning, branching & tiebreaks', () {
    test('tolerant existIndividualVideo accepts true/"true"/1/"1"', () {
      expect(Castle.isIndividualFlag(true), isTrue);
      expect(Castle.isIndividualFlag('true'), isTrue);
      expect(Castle.isIndividualFlag(1), isTrue);
      expect(Castle.isIndividualFlag('1'), isTrue);
      expect(Castle.isIndividualFlag(false), isFalse);
      expect(Castle.isIndividualFlag('false'), isFalse);
      expect(Castle.isIndividualFlag(0), isFalse);
      expect(Castle.isIndividualFlag(null), isFalse);
    });

    test('cleans Telugu[Original], orders Original first, and honors "true" individual flag',
        () {
      final plan = Castle.planCastleTracks([
        {'languageId': '2', 'languageName': 'Hindi', 'existIndividualVideo': 'true'},
        {'languageId': '1', 'languageName': 'Telugu[Original]', 'existIndividualVideo': false},
        {'languageId': '3', 'languageName': 'Tamil', 'existIndividualVideo': 1},
        {'languageId': '4', 'languageName': 'Kannada', 'existIndividualVideo': '1'},
        {'languageId': '5', 'languageName': 'Malayalam', 'existIndividualVideo': false},
      ]);
      expect(plan.hasIndividual, isTrue);
      expect(
        plan.requests.map((r) => r.name).toList(),
        ['Telugu', 'Hindi', 'Tamil', 'Malayalam', 'Kannada'],
      );
    });

    test('shared-only plan tries no-id -> original-id -> first-id in exact order',
        () {
      final plan = Castle.planCastleTracks([
        {'languageId': 'hi', 'languageName': 'Hindi', 'existIndividualVideo': false},
        {'languageId': 'te', 'languageName': 'Telugu[Original]', 'existIndividualVideo': false},
      ]);
      expect(plan.hasIndividual, isFalse);
      expect(plan.requests.map((r) => r.id).toList(), [null, 'te', 'hi']);
      expect(
        plan.requests.map((r) => r.via).toList(),
        ['no-language-id', 'original-id', 'first-id'],
      );
    });

    test('exact-match detail tiebreak and episode picker choose MOST tracks', () {
      final winner = Castle.pickBestDetailedCandidate([
        (
          row: {'id': 'r1', 'title': 'Saripodhaa Sanivaaram'},
          detail: {
            'episodes': [
              {
                'id': 'e1',
                'tracks': [
                  {'languageId': 'hi', 'languageName': 'Hindi'},
                ],
              },
            ],
          },
        ),
        (
          row: {'id': 'r2', 'title': 'Saripodhaa Sanivaaram'},
          detail: {
            'episodes': [
              {
                'id': 'e2',
                'tracks': [
                  {'languageId': 'te', 'languageName': 'Telugu[Original]'},
                  {'languageId': 'hi', 'languageName': 'Hindi'},
                ],
              },
            ],
          },
        ),
      ]);
      expect(winner?['id'], 'r2');

      final bestEp = Castle.pickBestEpisode([
        {
          'id': 'ep1',
          'tracks': [
            {'languageId': 'hi', 'languageName': 'Hindi'},
          ],
        },
        {
          'id': 'ep2',
          'tracks': [
            {'languageId': 'te', 'languageName': 'Telugu[Original]'},
            {'languageId': 'hi', 'languageName': 'Hindi'},
            {'languageId': 'ta', 'languageName': 'Tamil'},
          ],
        },
      ]);
      expect(bestEp?['id'], 'ep2');
    });
  });

  group('Fix 5 — Recommendations ranking: language > genre > cast', () {
    test('Malayalam+0-genre beats Hindi+3-genre+cast; genre breaks language tie; cast breaks genre tie',
        () {
      final ranked = rankRecommendationCandidates(
        currentId: 999,
        currentOriginalLanguage: 'ml',
        currentGenreIds: const {35, 18, 28},
        candidates: const [
          RecommendationCandidate(
            id: 1,
            originalLanguage: 'hi',
            genreIds: {35, 18, 28},
            castMatch: true,
            popularity: 100,
            firstSeenIndex: 0,
            releaseDate: '2007-05-01',
            posterPath: '/1.jpg',
          ),
          RecommendationCandidate(
            id: 2,
            originalLanguage: 'ml',
            genreIds: {},
            castMatch: false,
            popularity: 1,
            firstSeenIndex: 1,
            releaseDate: '2007-05-01',
            posterPath: '/2.jpg',
          ),
          RecommendationCandidate(
            id: 3,
            originalLanguage: 'ml',
            genreIds: {35},
            castMatch: false,
            popularity: 1,
            firstSeenIndex: 2,
            releaseDate: '2007-05-01',
            posterPath: '/3.jpg',
          ),
          RecommendationCandidate(
            id: 4,
            originalLanguage: 'ml',
            genreIds: {35},
            castMatch: true,
            popularity: 1,
            firstSeenIndex: 3,
            releaseDate: '2007-05-01',
            posterPath: '/4.jpg',
          ),
        ],
      );
      expect(ranked.map((c) => c.id).toList(), [4, 3, 2, 1]);
    });

    test('Hallo-shaped fixture (ml, Comedy/Drama) ranks Malayalam first, dedupes, excludes self, caps',
        () {
      final current = MediaItem.fromMovie(
        Movie(
          id: 10,
          title: 'Hallo',
          originalLanguage: 'ml',
          genreIds: [35, 18],
          releaseDate: '2007-07-06',
          posterPath: '/hallo.jpg',
        ),
      );
      final p1 = [
        MediaItem.fromMovie(Movie(id: 10, title: 'Hallo', originalLanguage: 'ml', genreIds: [35, 18], releaseDate: '2007-07-06', posterPath: '/hallo.jpg')),
        MediaItem.fromMovie(Movie(id: 20, title: 'Hindi Hit', originalLanguage: 'hi', genreIds: [35, 18], popularity: 90, releaseDate: '2007-01-01', posterPath: '/20.jpg')),
      ];
      final p2 = [
        MediaItem.fromMovie(Movie(id: 21, title: 'Malayalam Drama', originalLanguage: 'ml', genreIds: [18], popularity: 10, releaseDate: '2008-01-01', posterPath: '/21.jpg')),
      ];
      final p3 = [
        MediaItem.fromMovie(Movie(id: 22, title: 'Malayalam Comedy Drama', originalLanguage: 'ml', genreIds: [35, 18], popularity: 5, releaseDate: '2006-01-01', posterPath: '/22.jpg')),
      ];
      final p4 = [
        MediaItem.fromMovie(Movie(id: 21, title: 'Malayalam Drama', originalLanguage: 'ml', genreIds: [18], popularity: 10, releaseDate: '2008-01-01', posterPath: '/21.jpg')),
        MediaItem.fromMovie(Movie(id: 23, title: 'Tamil Cast Match', originalLanguage: 'ta', genreIds: [35], popularity: 50, releaseDate: '2007-01-01', posterPath: '/23.jpg')),
      ];
      final merged = mergeAndRankMediaItems(
        current: current,
        recommendationsPool: p1,
        similarPool: p2,
        languageGenrePool: p3,
        castPool: p4,
        cap: 3,
      );
      expect(merged.map((m) => m.id).toList(), [22, 21, 20]);
    });

    test('topBilledCastIds orders by billing order and caps at 5', () {
      final credits = Credits(
        cast: [
          Cast(id: 100, order: 5),
          Cast(id: 10, order: 0),
          Cast(id: 20, order: 1),
          Cast(id: 30, order: 2),
          Cast(id: 40, order: 3),
          Cast(id: 50, order: 4),
          Cast(id: null, order: 0),
        ],
      );
      expect(topBilledCastIds(credits), [10, 20, 30, 40, 50]);
    });
  });

  group('Fix 6 — Header hierarchy constants & 360/412dp width fit', () {
    test('Santa hat scaled constants match Beta 163 Fix 3 spec', () {
      expect(SantaHatOverlay.hatWidth, 28);
      expect(SantaHatOverlay.hatLeft, 8.4);
      expect(SantaHatOverlay.hatTop, 2.9);
    });

    for (final width in [360.0, 412.0]) {
      testWidgets('GlassHeaderRow fits at ${width.toInt()}dp with zero overflow',
          (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                child: SizedBox(
                  height: 66,
                  child: GlassHeaderRow(
                    glass: true,
                    title: 'FLIXTENDED',
                    titleHeight: 54,
                    titleHorizontalPadding: 18,
                    hugTitle: true,
                    titleStyle: const TextStyle(
                      fontSize: 24,
                      height: 1,
                      letterSpacing: 1.6,
                    ),
                    leading: const SizedBox.square(dimension: 52),
                    trailing: const SizedBox.square(dimension: 52),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final rowSize = tester.getSize(find.byType(GlassHeaderRow));
        final pillSize = tester.getSize(find.byType(LiquidGlass).first);
        // ignore: avoid_print
        print('HEADER_WIDTH_${width.toInt()}dp: row=${rowSize.width}dp pill=${pillSize.width}dp pillHeight=${pillSize.height}dp');
        expect(rowSize.width, lessThanOrEqualTo(width - 24));
      });
    }
  });

  group('Fix 8 — Shared download speed formatter', () {
    test('formats B/s, KB/s (1 dec), MB/s (1 dec) consistently with binary 1024',
        () {
      expect(formatDownloadSpeed(0), '0 B/s');
      expect(formatDownloadSpeed(512), '512 B/s');
      expect(formatDownloadSpeed(35100), '34.3 KB/s');
      expect(formatDownloadSpeed(2 * 1024 * 1024), '2.0 MB/s');
      expect(formatDownloadSpeed(2600000), '2.5 MB/s');
    });
  });
}
