import 'package:better_player_plus/better_player.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/recommendation_ranking.dart';
import 'package:flixquest/functions/language_names.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/screens/common/player.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flixquest/widgets/santa_hat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Kanchipuram.clearSession();
    Kanchipuram.resetLegacyPrefsWipeForTesting();
  });

  tearDown(() {
    Kanchipuram.clearSession();
    Kanchipuram.resetLegacyPrefsWipeForTesting();
  });

  group('Fix 1 — Hampi native audio tracks & language matching', () {
    test('languageDisplayName formats hin/kan/mal/tam/tel cleanly', () {
      expect(languageDisplayName('hin').toLowerCase(), 'hindi');
      expect(languageDisplayName('kan'), 'Kannada');
      expect(languageDisplayName('mal'), 'Malayalam');
      expect(languageDisplayName('tam'), 'Tamil');
      expect(languageDisplayName('tel'), 'Telugu');
    });

    test('languageCodesMatch equates ISO-639-1, ISO-639-2, and names', () {
      expect(languageCodesMatch('te', 'tel'), isTrue);
      expect(languageCodesMatch('te', 'Telugu'), isTrue);
      expect(languageCodesMatch('hi', 'hin'), isTrue);
      expect(languageCodesMatch('te', 'tam'), isFalse);
    });

    test('5 native tracks render 5 Audio sheet entries with one tick', () {
      final tracks = [
        BetterPlayerAsmsAudioTrack(id: 0, language: 'hin', isDefault: false),
        BetterPlayerAsmsAudioTrack(id: 1, language: 'kan', isDefault: false),
        BetterPlayerAsmsAudioTrack(id: 2, language: 'mal', isDefault: false),
        BetterPlayerAsmsAudioTrack(id: 3, language: 'tam', isDefault: false),
        BetterPlayerAsmsAudioTrack(id: 4, language: 'tel', isDefault: true),
      ];
      final entries = mergeAudioSwitcherEntries(
        languages: const [],
        selectedLanguage: null,
        tracks: tracks,
        selectedTrack: tracks.last,
      );
      expect(entries.length, 5);
      expect(
        entries.map((e) => e.title.toLowerCase()).toList(),
        ['hindi', 'kannada', 'malayalam', 'tamil', 'telugu'],
      );
      expect(entries.where((e) => e.selected).map((e) => e.title), ['Telugu']);
    });
  });

  group('Fix 3 — Header hierarchy 360/412dp zero overflow', () {
    test('Santa hat scaled to 52dp logo circle', () {
      expect(SantaHatOverlay.hatWidth, 28);
      expect(SantaHatOverlay.hatLeft, 8.4);
      expect(SantaHatOverlay.hatTop, 2.9);
    });

    for (final width in [360.0, 412.0]) {
      testWidgets('Beta 163 GlassHeaderRow fits ${width.toInt()}dp',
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
        final slotSize = tester.getSize(find.byType(FittedBox));
        final pillSize = tester.getSize(find.byType(LiquidGlass).first);
        // ignore: avoid_print
        print('B163_HEADER_${width.toInt()}dp: row=${rowSize.width}dp slot=${slotSize.width}dp pill=${pillSize.width}dp pillHeight=${pillSize.height}dp');
        expect(rowSize.width, width - 24);
      });
    }
  });

  group('Fix 4 — Recommendations: language > year-era > genre > cast + filters',
      () {
    final today = DateTime(2026, 12, 24);

    test('filters out future release date, empty date, missing poster, and self',
        () {
      final ranked = rankRecommendationCandidates(
        currentId: 1,
        currentOriginalLanguage: 'ml',
        currentGenreIds: const {35, 18},
        currentReleaseYear: 2007,
        now: today,
        candidates: const [
          RecommendationCandidate(
            id: 1, // self
            originalLanguage: 'ml',
            genreIds: {35, 18},
            castMatch: true,
            popularity: 100,
            firstSeenIndex: 0,
            releaseDate: '2007-01-01',
            posterPath: '/self.jpg',
          ),
          RecommendationCandidate(
            id: 2, // future unreleased
            originalLanguage: 'ml',
            genreIds: {35, 18},
            castMatch: true,
            popularity: 100,
            firstSeenIndex: 1,
            releaseDate: '2027-03-01',
            posterPath: '/future.jpg',
          ),
          RecommendationCandidate(
            id: 3, // empty date
            originalLanguage: 'ml',
            genreIds: {35, 18},
            castMatch: true,
            popularity: 100,
            firstSeenIndex: 2,
            releaseDate: '',
            posterPath: '/nodate.jpg',
          ),
          RecommendationCandidate(
            id: 4, // missing poster
            originalLanguage: 'ml',
            genreIds: {35, 18},
            castMatch: true,
            popularity: 100,
            firstSeenIndex: 3,
            releaseDate: '2007-05-01',
            posterPath: null,
          ),
          RecommendationCandidate(
            id: 5, // valid
            originalLanguage: 'ml',
            genreIds: {35},
            castMatch: false,
            popularity: 5,
            firstSeenIndex: 4,
            releaseDate: '2008-06-15',
            posterPath: '/valid.jpg',
          ),
        ],
      );
      expect(ranked.map((c) => c.id).toList(), [5]);
    });

    test('strict tier order: language > era (±5, ±10, any) > genre > cast > voteAverage*log(voteCount)',
        () {
      final ranked = rankRecommendationCandidates(
        currentId: 999,
        currentOriginalLanguage: 'ml',
        currentGenreIds: const {35, 18},
        currentReleaseYear: 2007,
        now: today,
        candidates: const [
          // Different language, perfect era+genre+cast -> LAST
          RecommendationCandidate(
            id: 1,
            originalLanguage: 'hi',
            genreIds: {35, 18},
            castMatch: true,
            popularity: 100,
            firstSeenIndex: 0,
            releaseDate: '2007-01-01',
            posterPath: '/1.jpg',
          ),
          // Same language, >10y away (2024), 2 genres -> bucket 2
          RecommendationCandidate(
            id: 2,
            originalLanguage: 'ml',
            genreIds: {35, 18},
            castMatch: true,
            popularity: 50,
            firstSeenIndex: 1,
            releaseDate: '2024-01-01',
            posterPath: '/2.jpg',
          ),
          // Same language, ±10y (2015), 2 genres -> bucket 1
          RecommendationCandidate(
            id: 3,
            originalLanguage: 'ml',
            genreIds: {35, 18},
            castMatch: false,
            popularity: 50,
            firstSeenIndex: 2,
            releaseDate: '2015-01-01',
            posterPath: '/3.jpg',
          ),
          // Same language, ±5y (2006), 0 genres -> bucket 0 beats bucket 1
          RecommendationCandidate(
            id: 4,
            originalLanguage: 'ml',
            genreIds: {},
            castMatch: false,
            popularity: 1,
            firstSeenIndex: 3,
            releaseDate: '2006-01-01',
            posterPath: '/4.jpg',
          ),
          // Same language, ±5y (2009), 1 genre, no cast -> beats 0 genres
          RecommendationCandidate(
            id: 5,
            originalLanguage: 'ml',
            genreIds: {35},
            castMatch: false,
            popularity: 1,
            firstSeenIndex: 4,
            releaseDate: '2009-01-01',
            posterPath: '/5.jpg',
          ),
          // Same language, ±5y (2008), 1 genre, cast match, lower weighted vote
          RecommendationCandidate(
            id: 6,
            originalLanguage: 'ml',
            genreIds: {35},
            castMatch: true,
            popularity: 100,
            firstSeenIndex: 5,
            releaseDate: '2008-01-01',
            posterPath: '/6.jpg',
            voteAverage: 6.0,
            voteCount: 50,
          ),
          // Same language, ±5y (2008), 1 genre, cast match, higher weighted vote -> FIRST
          RecommendationCandidate(
            id: 7,
            originalLanguage: 'ml',
            genreIds: {35},
            castMatch: true,
            popularity: 10,
            firstSeenIndex: 6,
            releaseDate: '2008-01-01',
            posterPath: '/7.jpg',
            voteAverage: 8.2,
            voteCount: 200,
          ),
        ],
      );
      expect(ranked.map((c) => c.id).toList(), [7, 6, 5, 4, 3, 2, 1]);
    });

    test('mergeAndRankMediaItems never pads with unreleased titles', () {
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
      final merged = mergeAndRankMediaItems(
        current: current,
        now: today,
        recommendationsPool: [
          MediaItem.fromMovie(Movie(id: 11, title: 'Adhimantharam', originalLanguage: 'ml', releaseDate: '2027-01-01', posterPath: '/a.jpg')),
          MediaItem.fromMovie(Movie(id: 12, title: 'Operation Tral', originalLanguage: 'ml', releaseDate: '', posterPath: '/b.jpg')),
          MediaItem.fromMovie(Movie(id: 13, title: 'Valid Era', originalLanguage: 'ml', releaseDate: '2008-01-01', posterPath: '/c.jpg')),
        ],
        similarPool: const [],
        cap: 10,
      );
      expect(merged.map((m) => m.id).toList(), [13]);
    });
  });
}
