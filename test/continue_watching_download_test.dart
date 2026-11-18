import 'package:flixquest/catalog/continue_watching_download.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/up_next.dart';
import 'package:flixquest/catalog/watch_history.dart';
import 'package:flixquest/models/offline_download.dart';
import 'package:flixquest/models/recently_watched.dart';
import 'package:flutter_test/flutter_test.dart';

OfflineDownload _download({
  String id = 'tv_77236_s1_e8',
  String mediaType = 'episode',
  OfflineDownloadState state = OfflineDownloadState.completed,
  int? contentId = 77236,
  int? seasonNumber = 1,
  int? episodeNumber = 8,
}) =>
    OfflineDownload(
      id: id,
      title: 'A Discovery of Witches',
      mediaType: mediaType,
      quality: '1080p',
      state: state,
      progress: state == OfflineDownloadState.completed ? 100 : 40,
      bytesDownloaded: 900,
      contentLength: 900,
      createdAt: DateTime(2026, 11, 10),
      contentId: contentId,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );

MediaItem _episodeCard({int seriesId = 77236, int season = 1, int episode = 8}) =>
    MediaItem.fromRecentEpisode(
      RecentEpisode(
        dateTime: '2026-11-10 20:00:00.000',
        elapsed: 1200,
        episodeName: 'Episode 8',
        episodeNum: episode,
        id: 1572806,
        posterPath: '/p.jpg',
        remaining: 1438,
        seasonNum: season,
        seriesName: 'A Discovery of Witches',
        seriesId: seriesId,
      ),
    );

MediaItem _movieCard({int movieId = 550}) => MediaItem.fromRecentMovie(
      RecentMovie(
        backdropPath: '/b.jpg',
        dateTime: '2026-11-10 20:00:00.000',
        elapsed: 1200,
        id: movieId,
        posterPath: '/p.jpg',
        releaseYear: 2024,
        remaining: 2400,
        title: 'Movie',
      ),
    );

void main() {
  group('completedDownloadForItem', () {
    test('episode card finds its completed download', () {
      final download = _download();
      expect(
        completedDownloadForItem(
          item: _episodeCard(),
          downloads: [download],
        ),
        same(download),
      );
    });

    test('movie card finds its completed download by movie id', () {
      final download = _download(
        id: 'movie_550',
        mediaType: 'movie',
        contentId: 550,
        seasonNumber: null,
        episodeNumber: null,
      );
      expect(
        completedDownloadForItem(item: _movieCard(), downloads: [download]),
        same(download),
      );
    });

    test('next-episode card finds the download for that episode', () {
      final item = MediaItem.fromUpNext(
        UpNext(
          seriesId: 77236,
          seriesName: 'A Discovery of Witches',
          finishedSeason: 1,
          finishedEpisode: 7,
          season: 1,
          episode: 8,
          watchedAt: DateTime(2026, 11, 10, 20),
        ),
      );
      expect(
        completedDownloadForItem(item: item, downloads: [_download()]),
        isNotNull,
      );
    });

    test('finished episode card finds its completed download', () {
      final item = MediaItem.fromWatchHistory(
        WatchHistoryEntry.episode(
          contentId: 77236,
          title: 'A Discovery of Witches',
          episodeName: 'Episode 8',
          seasonNumber: 1,
          episodeNumber: 8,
          watchedAt: DateTime(2026, 11, 10, 20),
        ),
      );
      expect(
        completedDownloadForItem(item: item, downloads: [_download()]),
        isNotNull,
      );
    });

    test('finished episode card does not match another episode', () {
      final item = MediaItem.fromWatchHistory(
        WatchHistoryEntry.episode(
          contentId: 77236,
          title: 'A Discovery of Witches',
          episodeName: 'Episode 8',
          seasonNumber: 1,
          episodeNumber: 8,
          watchedAt: DateTime(2026, 11, 10, 20),
        ),
      );
      expect(
        completedDownloadForItem(
          item: item,
          downloads: [_download(episodeNumber: 7)],
        ),
        isNull,
      );
    });

    test('finished movie card finds its completed download', () {
      final item = MediaItem.fromWatchHistory(
        WatchHistoryEntry.movie(
          contentId: 550,
          title: 'Movie',
          watchedAt: DateTime(2026, 11, 10, 20),
        ),
      );
      final download = _download(
        id: 'movie_550',
        mediaType: 'movie',
        contentId: 550,
        seasonNumber: null,
        episodeNumber: null,
      );
      expect(
        completedDownloadForItem(item: item, downloads: [download]),
        same(download),
      );
    });

    test('no download at all streams as before', () {
      expect(
        completedDownloadForItem(item: _episodeCard(), downloads: const []),
        isNull,
      );
    });

    test('a download still in progress never stands in for the stream', () {
      for (final state in [
        OfflineDownloadState.downloading,
        OfflineDownloadState.queued,
        OfflineDownloadState.failed,
        OfflineDownloadState.restarting,
      ]) {
        expect(
          completedDownloadForItem(
            item: _episodeCard(),
            downloads: [_download(state: state)],
          ),
          isNull,
          reason: 'state $state must not match',
        );
      }
    });

    test('wrong season or episode does not match', () {
      expect(
        completedDownloadForItem(
          item: _episodeCard(),
          downloads: [_download(seasonNumber: 2)],
        ),
        isNull,
      );
      expect(
        completedDownloadForItem(
          item: _episodeCard(),
          downloads: [_download(episodeNumber: 7)],
        ),
        isNull,
      );
    });

    test('wrong series or movie does not match', () {
      expect(
        completedDownloadForItem(
          item: _episodeCard(),
          downloads: [_download(contentId: 999)],
        ),
        isNull,
      );
      expect(
        completedDownloadForItem(
          item: _movieCard(),
          downloads: [
            _download(
              id: 'movie_551',
              mediaType: 'movie',
              contentId: 551,
              seasonNumber: null,
              episodeNumber: null,
            ),
          ],
        ),
        isNull,
      );
    });

    test('a movie download never matches an episode card, and vice versa',
        () {
      expect(
        completedDownloadForItem(
          item: _episodeCard(),
          downloads: [
            _download(
              id: 'movie_77236',
              mediaType: 'movie',
              contentId: 77236,
              seasonNumber: null,
              episodeNumber: null,
            ),
          ],
        ),
        isNull,
      );
      expect(
        completedDownloadForItem(
          item: _movieCard(),
          downloads: [_download(contentId: 550)],
        ),
        isNull,
      );
    });

    test('a download without an identity never matches', () {
      expect(
        completedDownloadForItem(
          item: _episodeCard(),
          downloads: [
            _download(contentId: null, seasonNumber: null, episodeNumber: null),
          ],
        ),
        isNull,
      );
    });
  });
}
