import 'package:flixquest/functions/download_grouping.dart';
import 'package:flixquest/models/offline_download.dart';
import 'package:flutter_test/flutter_test.dart';

OfflineDownload download({
  required String id,
  required OfflineDownloadState state,
  String mediaType = 'episode',
  String title = 'Peaky Blinders',
  int? contentId = 60574,
  int? seasonNumber = 1,
  int? episodeNumber,
  int bytesDownloaded = 1000,
  int contentLength = 1000,
  DateTime? createdAt,
}) {
  return OfflineDownload(
    id: id,
    title: title,
    mediaType: mediaType,
    quality: '720p',
    state: state,
    progress: state == OfflineDownloadState.completed ? 100 : 0,
    bytesDownloaded: bytesDownloaded,
    contentLength: contentLength,
    createdAt: createdAt ?? DateTime.utc(2026, 11, 10),
    contentId: contentId,
    seasonNumber: seasonNumber,
    episodeNumber: episodeNumber,
  );
}

void main() {
  group('groupDownloadsForList', () {
    test('groups completed episodes of one show-season into one card', () {
      final items = groupDownloadsForList([
        download(
          id: 'tv_60574_s1_e3',
          state: OfflineDownloadState.completed,
          episodeNumber: 3,
        ),
        download(
          id: 'tv_60574_s1_e1',
          state: OfflineDownloadState.completed,
          episodeNumber: 1,
        ),
        download(
          id: 'tv_60574_s1_e2',
          state: OfflineDownloadState.completed,
          episodeNumber: 2,
        ),
      ]);

      expect(items, hasLength(1));
      final group = (items.first as EpisodeGroupItem).group;
      expect(group.title, 'Peaky Blinders');
      expect(group.seasonNumber, 1);
      expect(group.count, 3);
      expect(group.firstEpisodeNumber, 1);
      expect(group.lastEpisodeNumber, 3);
      expect(
        group.episodes.map((e) => e.episodeNumber).toList(),
        [1, 2, 3],
      );
    });

    test('keeps seasons and shows apart', () {
      final items = groupDownloadsForList([
        download(
          id: 'tv_60574_s1_e1',
          state: OfflineDownloadState.completed,
          episodeNumber: 1,
        ),
        download(
          id: 'tv_60574_s2_e1',
          state: OfflineDownloadState.completed,
          seasonNumber: 2,
          episodeNumber: 1,
        ),
        download(
          id: 'tv_999_s1_e1',
          state: OfflineDownloadState.completed,
          contentId: 999,
          title: 'Other Show',
          episodeNumber: 1,
        ),
      ]);

      expect(items, hasLength(3));
      expect(items.every((i) => i is EpisodeGroupItem), isTrue);
    });

    test('active downloads stay individual rows at the top', () {
      final items = groupDownloadsForList([
        download(
          id: 'tv_60574_s1_e1',
          state: OfflineDownloadState.completed,
          episodeNumber: 1,
        ),
        download(
          id: 'tv_60574_s1_e2',
          state: OfflineDownloadState.downloading,
          episodeNumber: 2,
        ),
        download(
          id: 'tv_60574_s1_e3',
          state: OfflineDownloadState.completed,
          episodeNumber: 3,
        ),
      ]);

      expect(items, hasLength(2));
      expect(items.first, isA<SingleDownloadItem>());
      expect(
        (items.first as SingleDownloadItem).download.id,
        'tv_60574_s1_e2',
      );
      expect(items.last, isA<EpisodeGroupItem>());
      expect((items.last as EpisodeGroupItem).group.count, 2);
    });

    test('movies and identity-less episodes stay individual', () {
      final items = groupDownloadsForList([
        download(
          id: 'movie_1',
          state: OfflineDownloadState.completed,
          mediaType: 'movie',
          title: 'A Movie',
          contentId: 1,
          seasonNumber: null,
          episodeNumber: null,
        ),
        download(
          id: 'tv_x_s1_e1',
          state: OfflineDownloadState.completed,
          contentId: null,
          seasonNumber: null,
          episodeNumber: null,
        ),
        download(
          id: 'tv_60574_s1_e1',
          state: OfflineDownloadState.failed,
          episodeNumber: 1,
        ),
      ]);

      expect(items, hasLength(3));
      expect(items.every((i) => i is SingleDownloadItem), isTrue);
    });

    test('finished rows order newest first', () {
      final items = groupDownloadsForList([
        download(
          id: 'old',
          state: OfflineDownloadState.completed,
          createdAt: DateTime.utc(2026, 11, 8),
          episodeNumber: 1,
        ),
        download(
          id: 'movie_new',
          state: OfflineDownloadState.completed,
          mediaType: 'movie',
          title: 'New Movie',
          contentId: 7,
          seasonNumber: null,
          episodeNumber: null,
          createdAt: DateTime.utc(2026, 11, 10),
        ),
      ]);

      expect(items, hasLength(2));
      expect(
        (items.first as SingleDownloadItem).download.id,
        'movie_new',
      );
    });

    test('group totals storage across its episodes', () {
      final items = groupDownloadsForList([
        download(
          id: 'tv_60574_s1_e1',
          state: OfflineDownloadState.completed,
          episodeNumber: 1,
          bytesDownloaded: 400,
          contentLength: 400,
        ),
        download(
          id: 'tv_60574_s1_e2',
          state: OfflineDownloadState.completed,
          episodeNumber: 2,
          bytesDownloaded: 600,
          contentLength: 600,
        ),
      ]);

      final group = (items.first as EpisodeGroupItem).group;
      expect(group.totalBytes, 1000);
    });
  });
}
