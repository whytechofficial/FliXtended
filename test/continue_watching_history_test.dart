import 'package:flixquest/catalog/continue_watching.dart';
import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/up_next.dart';
import 'package:flixquest/catalog/watch_history.dart';
import 'package:flixquest/models/recently_watched.dart';
import 'package:flixquest/provider/recently_watched_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 11, 10, 23);

RecentMovie _movieRow(int id, DateTime at) => RecentMovie(
      backdropPath: '/b.jpg',
      dateTime: at.toString(),
      elapsed: 600,
      id: id,
      posterPath: '/p.jpg',
      releaseYear: 2024,
      remaining: 1200,
      title: 'Movie $id',
      updatedAtUtc: 1,
    );

RecentEpisode _episodeRow(int seriesId, int season, int episode, DateTime at) =>
    RecentEpisode(
      dateTime: at.toString(),
      elapsed: 600,
      episodeName: 'E$episode',
      episodeNum: episode,
      id: seriesId * 1000 + season * 100 + episode,
      posterPath: '/p.jpg',
      remaining: 1200,
      seasonNum: season,
      seriesName: 'Series $seriesId',
      seriesId: seriesId,
      backdropPath: '/b.jpg',
      updatedAtUtc: 1,
    );

UpNext _next(int seriesId, int season, int episode, DateTime at) => UpNext(
      seriesId: seriesId,
      seriesName: 'Series $seriesId',
      finishedSeason: season,
      finishedEpisode: episode - 1,
      season: season,
      episode: episode,
      backdropPath: '/b.jpg',
      watchedAt: at,
    );

WatchHistoryEntry _finishedMovie(int id, DateTime at) =>
    WatchHistoryEntry.movie(
      contentId: id,
      title: 'Movie $id',
      watchedAt: at,
      posterPath: '/p.jpg',
    );

WatchHistoryEntry _finishedEpisode(
  int seriesId,
  int season,
  int episode,
  DateTime at,
) =>
    WatchHistoryEntry.episode(
      contentId: seriesId,
      title: 'Series $seriesId',
      episodeName: 'E$episode',
      seasonNumber: season,
      episodeNumber: episode,
      watchedAt: at,
      posterPath: '/p.jpg',
    );

void main() {
  test('finished titles sit below the ones in progress, newest first', () {
    final items = continueWatchingItems(
      movies: [_movieRow(1, _now)],
      episodes: const [],
      history: [
        _finishedMovie(2, _now.subtract(const Duration(hours: 2))),
        _finishedEpisode(7, 2, 6, _now.subtract(const Duration(hours: 1))),
      ],
    );
    expect(items.map((item) => item.id), [1, 7, 2]);
    expect(items[0].finishedHistory, isNull);
    expect(items[1].finishedHistory, isNotNull);
    expect(items[1].progress, 1);
    expect(items[2].finishedHistory, isNotNull);
  });

  test('a finished episode hides when its series is in progress', () {
    final items = continueWatchingItems(
      movies: const [],
      episodes: [_episodeRow(7, 2, 6, _now)],
      history: [_finishedEpisode(7, 2, 5, _now.subtract(const Duration(hours: 1)))],
    );
    expect(items.length, 1);
    expect(items.single.recentEpisode, isNotNull);
    expect(items.single.finishedHistory, isNull);
  });

  test('a finished episode hides when its series has a next episode', () {
    final items = continueWatchingItems(
      movies: const [],
      episodes: const [],
      upNext: [_next(7, 2, 7, _now)],
      history: [_finishedEpisode(7, 2, 6, _now.subtract(const Duration(hours: 1)))],
    );
    expect(items.length, 1);
    expect(items.single.upNext, isNotNull);
    expect(items.single.finishedHistory, isNull);
  });

  test('a finished episode shows when its series has nothing else', () {
    final items = continueWatchingItems(
      movies: const [],
      episodes: const [],
      history: [_finishedEpisode(7, 2, 6, _now)],
    );
    expect(items.length, 1);
    expect(items.single.id, 7);
    expect(items.single.finishedHistory?.label, 'S2:E6');
    expect(items.single.progress, 1);
  });

  test('only the newest finished episode shows per series', () {
    final items = continueWatchingItems(
      movies: const [],
      episodes: const [],
      history: [
        _finishedEpisode(7, 1, 6, _now),
        _finishedEpisode(7, 1, 5, _now.subtract(const Duration(days: 1))),
      ],
    );
    expect(items.length, 1);
    expect(items.single.finishedHistory?.episodeNumber, 6);
  });

  test('the filter leaves finished titles of the other kind out', () {
    final history = [
      _finishedMovie(1, _now),
      _finishedEpisode(7, 2, 6, _now),
    ];
    final movies = continueWatchingItems(
      movies: const [],
      episodes: const [],
      history: history,
      filter: HomeFilter.movies,
    );
    expect(movies.map((item) => item.id), [1]);
    final series = continueWatchingItems(
      movies: const [],
      episodes: const [],
      history: history,
      filter: HomeFilter.series,
    );
    expect(series.map((item) => item.id), [7]);
  });

  // Beta120: the limit applies to the in-progress entries only; finished
  // entries get their own cap, so a full in-progress rail can no longer
  // starve them out (beta118 log: history=1 -> finished=0, 396/396).
  test('the limit applies to in-progress only; finished get their own cap',
      () {
    final items = continueWatchingItems(
      movies: [_movieRow(1, _now)],
      episodes: const [],
      history: [
        _finishedMovie(2, _now.subtract(const Duration(hours: 1))),
        _finishedMovie(3, _now.subtract(const Duration(hours: 2))),
      ],
      limit: 2,
    );
    expect(items.map((item) => item.id), [1, 2, 3]);
  });

  test('finished entries survive a full in-progress rail', () {
    final movies = [
      for (var i = 0; i < 20; i++)
        _movieRow(100 + i, _now.subtract(Duration(minutes: i))),
    ];
    final items = continueWatchingItems(
      movies: movies,
      episodes: const [],
      history: [_finishedMovie(7, _now.subtract(const Duration(days: 1)))],
    );
    expect(items.length, 17);
    expect(
      items.take(16).every((item) => item.finishedHistory == null),
      isTrue,
    );
    expect(items.last.id, 7);
    expect(items.last.finishedHistory, isNotNull);
  });

  test('finished entries are capped separately from in-progress', () {
    final items = continueWatchingItems(
      movies: [_movieRow(1, _now)],
      episodes: const [],
      history: [
        _finishedMovie(2, _now.subtract(const Duration(hours: 1))),
        _finishedMovie(3, _now.subtract(const Duration(hours: 2))),
        _finishedMovie(4, _now.subtract(const Duration(hours: 3))),
      ],
      limit: 2,
      finishedLimit: 2,
    );
    expect(items.map((item) => item.id), [1, 2, 3]);
  });

  test('a finished title already in progress still shows once', () {
    final items = continueWatchingItems(
      movies: [_movieRow(1, _now)],
      episodes: const [],
      history: [_finishedMovie(1, _now.subtract(const Duration(hours: 1)))],
    );
    expect(items.map((item) => item.id), [1]);
    expect(items.single.finishedHistory, isNull);
  });

  // Beta118: the rail logs what it received and produced, so a logcat
  // shows whether a finished entry exists but is filtered out or never
  // arrived in the history list.
  test('beta118: the rail logs its inputs and its finished count', () {
    final logs = <String>[];
    final previous = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    addTearDown(() => debugPrint = previous);
    final items = continueWatchingItems(
      movies: [_movieRow(1, _now)],
      episodes: const [],
      history: [
        _finishedMovie(2, _now.subtract(const Duration(hours: 2))),
        _finishedEpisode(7, 2, 6, _now.subtract(const Duration(hours: 1))),
      ],
    );
    expect(items.map((item) => item.id), [1, 7, 2]);
    expect(
      logs,
      contains(
        '[ContinueWatching] rail load: movies=1 episodes=0 upNext=0 '
        'history=2 filter=HomeFilter.all inProgress=1 '
        'historyIds=[movie:2, series:7] -> items=3 finished=2',
      ),
    );
  });

  // Beta120: the rail line only prints when the counts change, so a
  // rebuild loop doesn't spam the log (beta118: ~2 lines/sec).
  test('beta120: the rail log is throttled to count changes', () {
    final logs = <String>[];
    final previous = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    try {
      continueWatchingItems(
        movies: [_movieRow(9, _now)],
        episodes: const [],
        history: [_finishedMovie(8, _now.subtract(const Duration(hours: 1)))],
      );
      continueWatchingItems(
        movies: [_movieRow(9, _now)],
        episodes: const [],
        history: [_finishedMovie(8, _now.subtract(const Duration(hours: 1)))],
      );
      expect(
        logs.where((line) => line.startsWith('[ContinueWatching]')),
        hasLength(1),
      );
      continueWatchingItems(
        movies: [_movieRow(9, _now), _movieRow(10, _now)],
        episodes: const [],
        history: [_finishedMovie(8, _now.subtract(const Duration(hours: 1)))],
      );
      expect(
        logs.where((line) => line.startsWith('[ContinueWatching]')),
        hasLength(2),
      );
    } finally {
      debugPrint = previous;
    }
  });

  test('removing a finished title forgets it, undo puts it back', () async {
    final recent = _FakeRecent(
      history: [_finishedMovie(1, _now)],
    );
    final item = MediaItem.fromWatchHistory(recent.history.single);
    final undo = await removeFromContinueWatching(recent, item);
    expect(recent.history, isEmpty);
    await undo();
    expect(recent.history.map((entry) => entry.contentId), [1]);
  });

  // Beta121: the finished cards get their own row below the
  // in-progress rail instead of sitting at its far right (positions
  // 17–19 of one rail), where Aadil's beta120 screenshots showed they
  // were invisible at scroll position 0.
  test('beta121: the split puts finished entries in their own row', () {
    final items = continueWatchingItems(
      movies: [_movieRow(1, _now)],
      episodes: const [],
      history: [
        _finishedMovie(2, _now.subtract(const Duration(hours: 1))),
        _finishedMovie(3, _now.subtract(const Duration(hours: 2))),
      ],
    );
    final split = splitContinueWatching(items);
    expect(split.inProgress.map((item) => item.id), [1]);
    expect(split.finished.map((item) => item.id), [2, 3]);
    expect(
      split.finished.every((item) => item.finishedHistory != null),
      isTrue,
    );
  });

  test('beta121: the split keeps the 16-item in-progress limit', () {
    final movies = [
      for (var i = 0; i < 20; i++)
        _movieRow(100 + i, _now.subtract(Duration(minutes: i))),
    ];
    final items = continueWatchingItems(
      movies: movies,
      episodes: const [],
      history: [
        _finishedMovie(7, _now.subtract(const Duration(days: 1))),
        _finishedMovie(8, _now.subtract(const Duration(days: 2))),
        _finishedMovie(9, _now.subtract(const Duration(days: 3))),
      ],
    );
    final split = splitContinueWatching(items);
    expect(split.inProgress, hasLength(16));
    expect(split.inProgress.every((item) => item.finishedHistory == null),
        isTrue);
    // The finished row is separate, not the tail of the in-progress
    // rail: all three finished entries survive, none is cut by the
    // in-progress limit.
    expect(split.finished.map((item) => item.id), [7, 8, 9]);
  });

  test('beta121: the split is empty on both sides when nothing is there',
      () {
    final split = splitContinueWatching(
      continueWatchingItems(movies: const [], episodes: const []),
    );
    expect(split.inProgress, isEmpty);
    expect(split.finished, isEmpty);
  });

  test('beta121: a finished title already in progress is not duplicated',
      () {
    final items = continueWatchingItems(
      movies: [_movieRow(1, _now)],
      episodes: const [],
      history: [_finishedMovie(1, _now.subtract(const Duration(hours: 1)))],
    );
    final split = splitContinueWatching(items);
    expect(split.inProgress.map((item) => item.id), [1]);
    expect(split.finished, isEmpty);
  });
}

/// Recently watched in memory, recording what was asked of it.
class _FakeRecent extends ChangeNotifier implements RecentProvider {
  _FakeRecent({List<WatchHistoryEntry> history = const []})
      : _history = List.of(history);

  final List<WatchHistoryEntry> _history;

  @override
  List<RecentMovie> get movies => const <RecentMovie>[];
  @override
  List<RecentEpisode> get episodes => const <RecentEpisode>[];
  @override
  List<UpNext> get upNext => const <UpNext>[];
  @override
  List<WatchHistoryEntry> get history => _history;

  @override
  Future<void> recordHistory(WatchHistoryEntry entry) async {
    _history.removeWhere((known) => known.key == entry.key);
    _history.insert(0, entry);
  }

  @override
  Future<bool> removeHistory(WatchHistoryEntry entry) async {
    final before = _history.length;
    _history.removeWhere((known) => known.key == entry.key);
    return _history.length < before;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
