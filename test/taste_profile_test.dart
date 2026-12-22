import 'package:flixquest/catalog/regional_language.dart';
import 'package:flixquest/catalog/watch_history.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/models/recently_watched.dart';
import 'package:flixquest/services/taste_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cold start produces empty profile and defaults India Top 10 to ml', () {
    final profile = TasteProfile.compute();
    expect(profile.hasProfile, isFalse);
    expect(profile.topLanguage, isNull);
    expect(profile.defaultIndiaTopTenLanguage, 'ml');
    expect(
      profile.orderRegionalLanguages(),
      RegionalLanguage.values,
    );
  });

  test('Malayalam-heavy history orders Malayalam first and excludes watched', () {
    final profile = TasteProfile.compute(
      recentMovies: [
        RecentMovie(
          id: 10,
          title: 'ML Recent',
          backdropPath: '/b.jpg',
          posterPath: '/p.jpg',
          releaseYear: 2025,
          elapsed: 100,
          remaining: 500,
          dateTime: '2026-12-21T10:00:00',
        ),
      ],
      watchHistory: [
        WatchHistoryEntry.movie(
          contentId: 11,
          title: 'ML Finished',
          watchedAt: DateTime(2026, 12, 20),
        ),
      ],
      bookmarkedMovies: [
        Movie(
          id: 20,
          title: 'Hindi Saved',
          originalLanguage: 'hi',
          genreIds: [28],
          dateAdded: '2026-12-19T10:00:00',
        ),
      ],
      metadata: const {
        'movie:10': TasteMeta(originalLanguage: 'ml', genreIds: [18, 53]),
        'movie:11': TasteMeta(originalLanguage: 'ml', genreIds: [18]),
      },
    );

    expect(profile.hasProfile, isTrue);
    expect(profile.topLanguage, 'ml');
    expect(profile.topGenres.first, 18);
    expect(profile.defaultIndiaTopTenLanguage, 'ml');
    expect(profile.orderRegionalLanguages().first, RegionalLanguage.malayalam);
    expect(profile.orderRegionalLanguages()[1], RegionalLanguage.hindi);
    expect(profile.watchedKeys, containsAll(['movie:10', 'movie:11']));
    expect(profile.watchedKeys, isNot(contains('movie:20')));
  });

  test('Tamil-heavy user defaults India Top 10 chip to Tamil', () {
    final profile = TasteProfile.compute(
      bookmarkedMovies: [
        Movie(id: 1, title: 'T1', originalLanguage: 'ta', dateAdded: '2026-12-21'),
        Movie(id: 2, title: 'T2', originalLanguage: 'ta', dateAdded: '2026-12-20'),
        Movie(id: 3, title: 'E1', originalLanguage: 'en', dateAdded: '2026-12-19'),
      ],
    );
    expect(profile.defaultIndiaTopTenLanguage, 'ta');
    expect(profile.orderRegionalLanguages().first, RegionalLanguage.tamil);
  });

  test('kIndiaTopTenLanguages matches the 10 JioHotstar reference chips', () {
    expect(
      kIndiaTopTenLanguages.map((l) => l.name).toList(),
      [
        'Malayalam',
        'English',
        'Tamil',
        'Hindi',
        'Telugu',
        'Bengali',
        'Marathi',
        'Kannada',
        'Japanese',
        'Korean',
      ],
    );
  });

  test('TasteProfileService.recomputeIfChanged caches unchanged inputs', () {
    TasteProfileService.instance.resetForTesting();
    final movies = [
      Movie(id: 1, title: 'M1', originalLanguage: 'ml', dateAdded: '2026-12-21'),
    ];
    final first = TasteProfileService.instance.recomputeIfChanged(
      bookmarkedMovies: movies,
    );
    expect(TasteProfileService.instance.lastWasCacheHit, isFalse);
    expect(first.topLanguage, 'ml');

    final second = TasteProfileService.instance.recomputeIfChanged(
      bookmarkedMovies: movies,
    );
    expect(TasteProfileService.instance.lastWasCacheHit, isTrue);
    expect(identical(first, second), isTrue);

    final updated = TasteProfileService.instance.recomputeIfChanged(
      bookmarkedMovies: [
        Movie(id: 2, title: 'T1', originalLanguage: 'ta', dateAdded: '2026-12-22'),
        ...movies,
      ],
    );
    expect(TasteProfileService.instance.lastWasCacheHit, isFalse);
    expect(updated.topLanguage, 'ta');
  });
}
