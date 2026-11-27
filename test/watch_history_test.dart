import 'package:flixquest/catalog/watch_history.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

WatchHistoryEntry _movie(int id, DateTime at) => WatchHistoryEntry.movie(
      contentId: id,
      title: 'Movie $id',
      watchedAt: at,
      posterPath: '/p$id.jpg',
      backdropPath: '/b$id.jpg',
    );

WatchHistoryEntry _episode(
  int series,
  int season,
  int episode,
  DateTime at,
) =>
    WatchHistoryEntry.episode(
      contentId: series,
      title: 'Series $series',
      episodeName: 'Episode $episode',
      seasonNumber: season,
      episodeNumber: episode,
      watchedAt: at,
      posterPath: '/p.jpg',
    );

void main() {
  group('WatchHistoryEntry', () {
    test('json round-trips', () {
      final at = DateTime(2026, 11, 10, 23, 12);
      expect(WatchHistoryEntry.fromJson(_episode(7, 2, 6, at).toJson()),
          isA<WatchHistoryEntry>());
      final back = WatchHistoryEntry.fromJson(_episode(7, 2, 6, at).toJson())!;
      expect(back.contentId, 7);
      expect(back.kind, WatchHistoryKind.series);
      expect(back.title, 'Series 7');
      expect(back.episodeName, 'Episode 6');
      expect(back.seasonNumber, 2);
      expect(back.episodeNumber, 6);
      expect(back.posterPath, '/p.jpg');
      expect(back.watchedAt, at);
      expect(back.label, 'S2:E6');
      expect(back.key, 'series:7:S2:E6');

      final movie = WatchHistoryEntry.fromJson(_movie(42, at).toJson())!;
      expect(movie.kind, WatchHistoryKind.movie);
      expect(movie.label, isNull);
      expect(movie.key, 'movie:42');
    });

    test('fromJson rejects corrupt entries', () {
      expect(WatchHistoryEntry.fromJson(null), isNull);
      expect(WatchHistoryEntry.fromJson('nope'), isNull);
      expect(WatchHistoryEntry.fromJson(<String, Object?>{}), isNull);
      expect(
        WatchHistoryEntry.fromJson(<String, Object?>{
          'contentId': '7',
          'kind': 'series',
          'watchedAt': '2026-11-10T23:12:00.000',
        }),
        isNull,
      );
      expect(
        WatchHistoryEntry.fromJson(<String, Object?>{
          'contentId': 7,
          'kind': 'show',
          'watchedAt': '2026-11-10T23:12:00.000',
        }),
        isNull,
      );
      expect(
        WatchHistoryEntry.fromJson(<String, Object?>{
          'contentId': 7,
          'kind': 'series',
          'watchedAt': 'not a date',
        }),
        isNull,
      );
    });
  });

  group('WatchHistoryBook', () {
    late WatchHistoryStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      store = WatchHistoryStore(await SharedPreferences.getInstance());
    });

    test('records newest first', () async {
      final book = WatchHistoryBook(store: store);
      final first = _movie(1, DateTime(2026, 11, 9));
      final second = _movie(2, DateTime(2026, 11, 10));
      await book.record(first);
      await book.record(second);
      expect(book.entries.map((entry) => entry.contentId), [2, 1]);
    });

    test('re-watching a title moves its entry to the top', () async {
      final book = WatchHistoryBook(store: store);
      await book.record(_movie(1, DateTime(2026, 11, 9)));
      await book.record(_movie(2, DateTime(2026, 11, 10)));
      await book.record(_movie(1, DateTime(2026, 11, 11)));
      expect(book.entries.map((entry) => entry.contentId), [1, 2]);
      expect(book.entries.first.watchedAt, DateTime(2026, 11, 11));
    });

    test('re-watching an episode replaces its earlier entry', () async {
      final book = WatchHistoryBook(store: store);
      await book.record(_episode(7, 1, 5, DateTime(2026, 11, 9)));
      await book.record(_episode(7, 1, 6, DateTime(2026, 11, 10)));
      await book.record(_episode(7, 1, 5, DateTime(2026, 11, 11)));
      expect(book.entries.length, 2);
      expect(book.entries.first.episodeNumber, 5);
      expect(book.entries.last.episodeNumber, 6);
    });

    test('caps at 50, oldest go first', () async {
      final book = WatchHistoryBook(store: store, limit: 50);
      for (var i = 0; i < 55; i++) {
        await book.record(_movie(i, DateTime(2026, 11, 10, 0, i)));
      }
      expect(book.entries.length, 50);
      expect(book.entries.first.contentId, 54);
      expect(book.entries.last.contentId, 5);
    });

    test('remove forgets the entry', () async {
      final book = WatchHistoryBook(store: store);
      final entry = _movie(1, DateTime(2026, 11, 10));
      await book.record(entry);
      await book.record(_movie(2, DateTime(2026, 11, 10)));
      expect(await book.remove(entry), isTrue);
      expect(book.entries.map((known) => known.contentId), [2]);
      expect(await book.remove(entry), isFalse);
    });

    test('persists across reload', () async {
      final book = WatchHistoryBook(store: store);
      await book.record(_episode(7, 2, 6, DateTime(2026, 11, 10)));
      await book.record(_movie(3, DateTime(2026, 11, 10)));
      final reloaded = WatchHistoryBook(store: store);
      expect(reloaded.entries.map((entry) => entry.key),
          ['movie:3', 'series:7:S2:E6']);
    });

    // Beta120 regression: WatchHistoryStore.load() used to return a
    // fixed-length list, so record() threw "Unsupported operation:
    // Cannot remove from a fixed-length list" on every finish after the
    // first one ever recorded — the Kalki finish in the beta119 log threw
    // three times identically, and the movie vanished with no card.
    test('records a second entry after reload', () async {
      final book = WatchHistoryBook(store: store);
      await book.record(_movie(1, DateTime(2026, 11, 10)));
      final reloaded = WatchHistoryBook(store: store);
      await reloaded.record(_movie(2, DateTime(2026, 11, 11)));
      expect(
        reloaded.entries.map((entry) => entry.contentId),
        [2, 1],
      );
      final persisted = WatchHistoryBook(store: store);
      expect(
        persisted.entries.map((entry) => entry.contentId),
        [2, 1],
      );
    });

    test('re-watching a title after reload replaces its entry', () async {
      final book = WatchHistoryBook(store: store);
      await book.record(_movie(1, DateTime(2026, 11, 10)));
      await book.record(_movie(2, DateTime(2026, 11, 10)));
      final reloaded = WatchHistoryBook(store: store);
      await reloaded.record(_movie(1, DateTime(2026, 11, 11)));
      expect(reloaded.entries.map((entry) => entry.contentId), [1, 2]);
    });

    test('removes an entry after reload', () async {
      final book = WatchHistoryBook(store: store);
      final entry = _movie(1, DateTime(2026, 11, 10));
      await book.record(entry);
      await book.record(_movie(2, DateTime(2026, 11, 10)));
      final reloaded = WatchHistoryBook(store: store);
      expect(await reloaded.remove(entry), isTrue);
      expect(
        reloaded.entries.map((known) => known.contentId),
        [2],
      );
      final persisted = WatchHistoryBook(store: store);
      expect(
        persisted.entries.map((known) => known.contentId),
        [2],
      );
    });

    test('corrupt stored json loads empty', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(WatchHistoryStore.key, 'not json');
      expect(WatchHistoryBook(store: store).entries, isEmpty);
      await prefs.setString(WatchHistoryStore.key, '{"not":"a list"}');
      expect(WatchHistoryBook(store: store).entries, isEmpty);
    });

    test('records in memory without a store', () async {
      final book = WatchHistoryBook();
      await book.record(_movie(1, DateTime(2026, 11, 10)));
      expect(book.entries.length, 1);
    });
  });
}
