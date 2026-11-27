import 'dart:async';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:better_player_plus/src/video_player/video_player.dart';
import 'package:flixquest/catalog/up_next.dart';
import 'package:flixquest/catalog/watch_history.dart';
import 'package:flixquest/controllers/recently_watched_database_controller.dart';
import 'package:flixquest/models/movie_stream_metadata.dart';
import 'package:flixquest/models/recently_watched.dart';
import 'package:flixquest/models/tv_stream_metadata.dart';
import 'package:flixquest/provider/recently_watched_provider.dart';
import 'package:flixquest/screens/common/player/player_background_save.dart';
import 'package:flixquest/screens/common/player/player_data_management.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Movies implements RecentlyWatchedMoviesController {
  final contains = Completer<bool>();

  @override
  Future<bool> contain(int id) => contains.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Episodes implements RecentlyWatchedEpisodeController {
  final contains = Completer<bool>();

  @override
  Future<bool> contain(int id) => contains.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Video implements VideoPlayerController {
  _Video(int elapsed)
      : value = VideoPlayerValue(
          duration: const Duration(seconds: 100),
          position: Duration(seconds: elapsed),
        );

  @override
  VideoPlayerValue value;

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player implements BetterPlayerController {
  _Player(this.videoPlayerController);

  @override
  VideoPlayerController? videoPlayerController;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Recent extends ChangeNotifier implements RecentProvider {
  final calls = <String>[];
  RecentMovie? movie;
  RecentEpisode? episode;
  Future<void> write = Future<void>.value();

  // The save path reads the stored rows to preserve an existing sticky
  // provider when a save carries none; mirror the stored row here.
  @override
  List<RecentMovie> get movies =>
      movie == null ? <RecentMovie>[] : <RecentMovie>[movie!];

  @override
  List<RecentEpisode> get episodes =>
      episode == null ? <RecentEpisode>[] : <RecentEpisode>[episode!];

  @override
  Future<void> addMovie(RecentMovie value) {
    movie = value;
    calls.add('add movie');
    return write;
  }

  @override
  Future<void> updateMovie(RecentMovie value, int id) {
    movie = value;
    calls.add('update movie');
    return write;
  }

  @override
  Future<void> deleteMovie(int id) {
    calls.add('delete movie');
    return write;
  }

  @override
  Future<void> addEpisode(RecentEpisode value) {
    episode = value;
    calls.add('add episode');
    return write;
  }

  @override
  Future<void> updateEpisode(
      RecentEpisode value, int id, int episodeNum, int seasonNum) {
    episode = value;
    calls.add('update episode');
    return write;
  }

  @override
  Future<void> deleteEpisode(int id, int episodeNum, int seasonNum) {
    calls.add('delete episode');
    return write;
  }

  @override
  Future<void> recordUpNext(UpNext entry) async {
    calls.add('up next ${entry.episode}');
  }

  @override
  Future<void> clearUpNext(int seriesId) async {
    calls.add('clear up next');
  }

  @override
  Future<void> recordHistory(WatchHistoryEntry entry) async {
    calls.add(
      'history ${entry.kind.name} ${entry.contentId}',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Movies movies;
  late _Episodes episodes;
  late _Recent recent;
  late _Video video;
  late _Player player;
  late PlayerDataManagement data;
  late BuildContext context;

  Future<void> mount(WidgetTester tester) async {
    movies = _Movies();
    episodes = _Episodes();
    recent = _Recent();
    video = _Video(50);
    player = _Player(video);
    data = PlayerDataManagement(
      recentlyWatchedMoviesController: movies,
      recentlyWatchedEpisodeController: episodes,
    );
    addTearDown(recent.dispose);
    addTearDown(video.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<RecentProvider>.value(
        value: recent,
        child: Builder(builder: (value) {
          context = value;
          return const SizedBox();
        }),
      ),
    );
  }

  Future<void> save(bool movie,
      {int duration = 100, bool lastEpisode = false}) {
    if (movie) {
      return data.insertRecentMovieData(
        context: context,
        betterPlayerController: player,
        duration: duration,
        movieMetadata: MovieStreamMetadata(
          movieId: 1,
          movieName: 'Movie',
          posterPath: '/poster.jpg',
          backdropPath: '/backdrop.jpg',
          releaseYear: 2026,
          elapsed: 0,
          isAdult: false,
          releaseDate: '2026-01-01',
        ),
      );
    }
    return data.insertRecentEpisodeData(
      context: context,
      betterPlayerController: player,
      duration: duration,
      tvMetadata: TVStreamMetadata(
        tvId: 1,
        episodeId: 11,
        seriesName: 'Series',
        episodeName: 'Pilot',
        episodeNumber: 1,
        seasonNumber: 1,
        posterPath: '/poster.jpg',
        elapsed: 0,
        airDate: '2020-01-01',
        seasonEpisodes: [
          EpisodeMetadata(
            episodeId: 11,
            episodeName: 'Pilot',
            episodeNumber: 1,
            seasonNumber: 1,
            stillPath: '/still.jpg',
          ),
          if (!lastEpisode)
            EpisodeMetadata(
              episodeId: 12,
              episodeName: 'Second',
              episodeNumber: 2,
              seasonNumber: 1,
              airDate: '2020-01-02',
            ),
        ],
      ),
    );
  }

  for (final movie in [true, false]) {
    final kind = movie ? 'movie' : 'episode';
    for (final exists in [false, true]) {
      for (final elapsed in [50, 85, 90]) {
        testWidgets(
            '$kind save survives unmount during lookup: exists=$exists, elapsed=$elapsed',
            (tester) async {
          await mount(tester);
          video.value =
              video.value.copyWith(position: Duration(seconds: elapsed));
          late Future<void> pending;
          savePlayerDataInBackground(
            () => pending = save(movie),
            operation: kind,
          );

          // The route disappears and the player is released before SQLite replies.
          await tester.pumpWidget(const SizedBox());
          expect(context.mounted, isFalse);
          expect(recent.calls, isEmpty);
          player.videoPlayerController = null;
          (movie ? movies.contains : episodes.contains).complete(exists);
          await tester.pump();
          await pending;

          expect(recent.calls, [
            if (elapsed <= 85) '${exists ? 'update' : 'add'} $kind',
            if (elapsed > 85 && exists) 'delete $kind',
            if (elapsed > 85 && !movie) 'up next 2',
            if (elapsed > 85) 'history ${movie ? 'movie' : 'series'} 1',
          ]);
          if (elapsed <= 85) {
            expect(movie ? recent.movie?.elapsed : recent.episode?.elapsed,
                elapsed);
            expect(movie ? recent.movie?.remaining : recent.episode?.remaining,
                100 - elapsed);
            if (!movie) expect(recent.episode?.backdropPath, '/still.jpg');
          }
        });
      }
    }

    testWidgets('$kind save waits for the provider write', (tester) async {
      await mount(tester);
      final write = Completer<void>();
      recent.write = write.future;
      var finished = false;
      final pending = save(movie).then((_) => finished = true);
      (movie ? movies.contains : episodes.contains).complete(false);
      await tester.pump();
      expect(recent.calls, ['add $kind']);
      expect(finished, isFalse);
      write.complete();
      await tester.pump();
      await pending;
      expect(finished, isTrue);
    });

    for (final state in [
      'unmounted',
      'no controller',
      'uninitialized',
      'zero duration'
    ]) {
      testWidgets('$kind save skips $state', (tester) async {
        await mount(tester);
        switch (state) {
          case 'unmounted':
            await tester.pumpWidget(const SizedBox());
          case 'no controller':
            player.videoPlayerController = null;
          case 'uninitialized':
            video.value = VideoPlayerValue.uninitialized();
        }
        await save(movie, duration: state == 'zero duration' ? 0 : 100);
        expect(recent.calls, isEmpty);
      });
    }
  }

  testWidgets('finishing the last episode removes its up next entry',
      (tester) async {
    await mount(tester);
    video.value = video.value.copyWith(position: const Duration(seconds: 90));
    final pending = save(false, lastEpisode: true);
    episodes.contains.complete(true);
    await tester.pump();
    await pending;
    expect(
      recent.calls,
      ['delete episode', 'clear up next', 'history series 1'],
    );
  });

  // Beta117: a title whose provider metadata lacks a poster, a backdrop or
  // a year used to throw on the null check in the save path, so it never
  // reached Continue Watching at all — no in-progress row and no finished
  // card — while the null-tolerant wellness session still recorded it as
  // completed (Thuppakki). The save now tolerates missing art and year;
  // only a missing id skips it, because nothing can key the row.
  Future<void> saveNullArt({
    bool movie = true,
    int? movieId = 158945,
    String? posterPath,
    String? backdropPath,
    int? releaseYear,
    int elapsed = 95,
  }) {
    video.value = video.value.copyWith(position: Duration(seconds: elapsed));
    if (movie) {
      return data.insertRecentMovieData(
        context: context,
        betterPlayerController: player,
        duration: 100,
        movieMetadata: MovieStreamMetadata(
          movieId: movieId,
          movieName: 'Thuppakki',
          posterPath: posterPath,
          backdropPath: backdropPath,
          releaseYear: releaseYear,
          elapsed: 0,
          isAdult: false,
          releaseDate: '2012-11-13',
        ),
      );
    }
    return data.insertRecentEpisodeData(
      context: context,
      betterPlayerController: player,
      duration: 100,
      tvMetadata: TVStreamMetadata(
        tvId: 1,
        episodeId: 11,
        seriesName: 'Series',
        episodeName: 'Pilot',
        episodeNumber: 1,
        seasonNumber: 1,
        posterPath: posterPath,
        elapsed: 0,
        airDate: '2020-01-01',
        seasonEpisodes: [
          EpisodeMetadata(
            episodeId: 11,
            episodeName: 'Pilot',
            episodeNumber: 1,
            seasonNumber: 1,
            stillPath: '/still.jpg',
          ),
          EpisodeMetadata(
            episodeId: 12,
            episodeName: 'Second',
            episodeNumber: 2,
            seasonNumber: 1,
            airDate: '2020-01-02',
          ),
        ],
      ),
    );
  }

  testWidgets(
      'beta117: finishing a movie with no poster still records history',
      (tester) async {
    await mount(tester);
    final pending = saveNullArt(
        posterPath: null, backdropPath: '/backdrop.jpg', releaseYear: 2012);
    movies.contains.complete(false);
    await tester.pump();
    await pending;
    expect(recent.calls, ['history movie 158945']);
  });

  testWidgets(
      'beta117: finishing a movie with no backdrop still records history',
      (tester) async {
    await mount(tester);
    final pending = saveNullArt(
        posterPath: '/poster.jpg', backdropPath: null, releaseYear: 2012);
    movies.contains.complete(false);
    await tester.pump();
    await pending;
    expect(recent.calls, ['history movie 158945']);
  });

  testWidgets(
      'beta117: finishing a movie with no art and no year still records history',
      (tester) async {
    await mount(tester);
    final pending =
        saveNullArt(posterPath: null, backdropPath: null, releaseYear: null);
    movies.contains.complete(false);
    await tester.pump();
    await pending;
    expect(recent.calls, ['history movie 158945']);
  });

  testWidgets(
      'beta117: an in-progress movie with no art still saves its row',
      (tester) async {
    await mount(tester);
    final pending = saveNullArt(
        posterPath: null,
        backdropPath: null,
        releaseYear: null,
        elapsed: 50);
    movies.contains.complete(false);
    await tester.pump();
    await pending;
    expect(recent.calls, ['add movie']);
    expect(recent.movie?.posterPath, isNull);
    expect(recent.movie?.backdropPath, isNull);
    expect(recent.movie?.elapsed, 50);
  });

  testWidgets(
      'beta117: finishing an episode with no poster still records history and up next',
      (tester) async {
    await mount(tester);
    final pending = saveNullArt(movie: false, posterPath: null);
    episodes.contains.complete(false);
    await tester.pump();
    await pending;
    expect(recent.calls, ['up next 2', 'history series 1']);
  });

  testWidgets('beta117: finishing a movie with no id is skipped, not thrown',
      (tester) async {
    await mount(tester);
    await saveNullArt(
        movieId: null,
        posterPath: '/poster.jpg',
        backdropPath: '/backdrop.jpg',
        releaseYear: 2012);
    expect(recent.calls, isEmpty);
  });

  // Beta118: every exit of the save logs, so an on-device logcat can tell
  // "save ran" from "save silently skipped". These tests assert the lines
  // themselves; behaviour is unchanged (the `calls` expectations stay).
  testWidgets('beta118: finishing a movie logs percentage, branch and id',
      (tester) async {
    await mount(tester);
    await withCapturedLogs((logs) async {
      video.value =
          video.value.copyWith(position: const Duration(seconds: 90));
      final pending = save(true);
      movies.contains.complete(false);
      await tester.pump();
      await pending;
      expect(recent.calls, ['history movie 1']);
      expect(
        logs,
        contains('[Player] Save movie id=1: 90.0% >85% -> history recorded'),
      );
    });
  });

  testWidgets('beta118: an in-progress movie save logs the recents branch',
      (tester) async {
    await mount(tester);
    await withCapturedLogs((logs) async {
      final pending = save(true);
      movies.contains.complete(false);
      await tester.pump();
      await pending;
      expect(recent.calls, ['add movie']);
      expect(
        logs,
        contains('[Player] Save movie id=1: 50.0% <=85% -> recents added'),
      );
    });
  });

  testWidgets('beta118: finishing an episode logs the branch and up next',
      (tester) async {
    await mount(tester);
    await withCapturedLogs((logs) async {
      video.value =
          video.value.copyWith(position: const Duration(seconds: 90));
      final pending = save(false);
      episodes.contains.complete(false);
      await tester.pump();
      await pending;
      expect(recent.calls, ['up next 2', 'history series 1']);
      expect(
        logs,
        contains(
          '[Player] Save episode id=11 S1 E1: 90.0% >85% -> history recorded, '
          'upNext=episode 2',
        ),
      );
    });
  });

  testWidgets('beta118: a movie save with no id logs the skip reason',
      (tester) async {
    await mount(tester);
    await withCapturedLogs((logs) async {
      await saveNullArt(
          movieId: null,
          posterPath: '/poster.jpg',
          backdropPath: '/backdrop.jpg',
          releaseYear: 2012);
      expect(recent.calls, isEmpty);
      expect(logs, contains('[Player] Save movie skipped: movieId null'));
    });
  });

  testWidgets('beta118: a movie save with zero duration logs the skip reason',
      (tester) async {
    await mount(tester);
    await withCapturedLogs((logs) async {
      await save(true, duration: 0);
      expect(recent.calls, isEmpty);
      expect(logs, contains('[Player] Save movie skipped: duration=0'));
    });
  });

  testWidgets('beta118: an unmounted movie save logs the skip reason',
      (tester) async {
    await mount(tester);
    await withCapturedLogs((logs) async {
      await tester.pumpWidget(const SizedBox());
      expect(context.mounted, isFalse);
      await save(true);
      expect(recent.calls, isEmpty);
      expect(
          logs, contains('[Player] Save movie skipped: context unmounted'));
    });
  });

  testWidgets('beta118: an episode save with a missing id logs the skip',
      (tester) async {
    await mount(tester);
    await withCapturedLogs((logs) async {
      await data.insertRecentEpisodeData(
        context: context,
        betterPlayerController: player,
        duration: 100,
        tvMetadata: TVStreamMetadata(
          tvId: 1,
          episodeId: 11,
          seriesName: 'Series',
          episodeName: 'Pilot',
          episodeNumber: null,
          seasonNumber: 1,
          posterPath: '/poster.jpg',
          elapsed: 0,
          airDate: '2020-01-01',
        ),
      );
      expect(recent.calls, isEmpty);
      expect(
        logs,
        contains(
          '[Player] Save episode skipped: missing id '
          '(episodeId=11 seriesId=1 episodeNum=null seasonNum=1)',
        ),
      );
    });
  });
}

/// Beta118: run [body] with debugPrint captured into [logs], restoring the
/// previous handler before the test body returns — the framework verifies
/// foundation debug variables are unset at the end of the body, so a
/// tearDown restore would be too late.
Future<void> withCapturedLogs(
  Future<void> Function(List<String> logs) body,
) async {
  final logs = <String>[];
  final previous = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) logs.add(message);
  };
  try {
    await body(logs);
  } finally {
    debugPrint = previous;
  }
}
