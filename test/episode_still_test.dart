import 'package:flixquest/functions/episode_still.dart';
import 'package:flixquest/models/offline_download.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flixquest/models/tv_stream_metadata.dart';
import 'package:flixquest/screens/common/player.dart';
import 'package:flutter_test/flutter_test.dart';

TVStreamMetadata metadata({
  int? episodeId,
  int episodeNumber = 2,
  List<EpisodeMetadata>? seasonEpisodes,
}) =>
    TVStreamMetadata(
      elapsed: 0,
      episodeId: episodeId,
      episodeName: 'Episode 2',
      episodeNumber: episodeNumber,
      posterPath: '/poster.jpg',
      seasonNumber: 1,
      seriesName: 'Example Show',
      tvId: 1396,
      airDate: '2008-01-20',
      seasonEpisodes: seasonEpisodes,
    );

EpisodeMetadata episode({
  required int episodeId,
  required int episodeNumber,
  String? stillPath,
}) =>
    EpisodeMetadata(
      episodeId: episodeId,
      episodeName: 'Episode $episodeNumber',
      episodeNumber: episodeNumber,
      seasonNumber: 1,
      stillPath: stillPath,
    );

void main() {
  group('episodeStillUrl', () {
    test('resolves the still of the episode matched by TMDB episode id', () {
      final url = episodeStillUrl(
        metadata(
          episodeId: 62086,
          seasonEpisodes: [
            episode(episodeId: 62085, episodeNumber: 1, stillPath: '/s1.jpg'),
            episode(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg'),
          ],
        ),
        season: 1,
        episodeNumber: 2,
      );

      expect(
        url,
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s2.jpg',
      );
    });

    test('falls back to matching by season and episode number', () {
      final url = episodeStillUrl(
        metadata(
          seasonEpisodes: [
            episode(episodeId: 62085, episodeNumber: 1, stillPath: '/s1.jpg'),
            episode(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg'),
          ],
        ),
        season: 1,
        episodeNumber: 1,
      );

      expect(
        url,
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s1.jpg',
      );
    });

    test('returns null when the episode has no still', () {
      expect(
        episodeStillUrl(
          metadata(
            episodeId: 62086,
            seasonEpisodes: [
              episode(episodeId: 62086, episodeNumber: 2),
            ],
          ),
          season: 1,
          episodeNumber: 2,
        ),
        isNull,
      );
    });

    test('returns null without a season episode list', () {
      expect(
        episodeStillUrl(metadata(episodeId: 62086), season: 1, episodeNumber: 2),
        isNull,
      );
      expect(
        episodeStillUrl(
          metadata(episodeId: 62086, seasonEpisodes: const []),
          season: 1,
          episodeNumber: 2,
        ),
        isNull,
      );
    });

    test('never attaches another episode\'s still', () {
      expect(
        episodeStillUrl(
          metadata(
            episodeId: 62086,
            seasonEpisodes: [
              episode(episodeId: 62085, episodeNumber: 1, stillPath: '/s1.jpg'),
            ],
          ),
          season: 1,
          episodeNumber: 2,
        ),
        isNull,
      );
    });
  });

  group('OfflineDownload still round-trip', () {
    test('decodes the stored still URL and defaults to null without one', () {
      final withStill = OfflineDownload.fromMap({
        'id': 'tv_1396_s1_e2',
        'title': 'Example Show',
        'mediaType': 'episode',
        'quality': '720p',
        'state': 'completed',
        'progress': 100,
        'bytesDownloaded': 1000,
        'contentLength': 1000,
        'createdAt': 1234,
        'stillUrl': 'https://example.test/s2.jpg',
      });
      expect(withStill.stillUrl, 'https://example.test/s2.jpg');

      final withoutStill = OfflineDownload.fromMap({
        'id': 'tv_1396_s1_e1',
        'title': 'Example Show',
        'mediaType': 'episode',
        'quality': '720p',
        'state': 'completed',
        'progress': 100,
        'bytesDownloaded': 1000,
        'contentLength': 1000,
        'createdAt': 1234,
      });
      expect(withoutStill.stillUrl, isNull);
    });
  });

  group('buildPlayerDownloadRequest still', () {
    test('episode download carries its still URL in the request map', () {
      final request = buildPlayerDownloadRequest(
        url: 'https://example.test/master.m3u8',
        format: 'hls',
        quality: '720p',
        isMovie: false,
        movie: null,
        episode: metadata(
          episodeId: 62086,
          seasonEpisodes: [
            episode(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg'),
          ],
        ),
        season: 1,
        episodeNumber: 2,
        posterPath: '/poster.jpg',
        maxVideoHeight: 720,
        headers: const {},
        audioTrack: null,
        subtitleTrackUrl: null,
        subtitleTrackName: null,
        subtitleTrackHeaders: const {},
        providerName: 'Provider',
      );

      expect(
        request.stillUrl,
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s2.jpg',
      );
      expect(
        request.toMap()['stillUrl'],
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s2.jpg',
      );
    });

    test('episode download without a season list carries no still', () {
      final request = buildPlayerDownloadRequest(
        url: 'https://example.test/master.m3u8',
        format: 'hls',
        quality: '720p',
        isMovie: false,
        movie: null,
        episode: metadata(episodeId: 62086),
        season: 1,
        episodeNumber: 2,
        posterPath: '/poster.jpg',
        maxVideoHeight: 720,
        headers: const {},
        audioTrack: null,
        subtitleTrackUrl: null,
        subtitleTrackName: null,
        subtitleTrackHeaders: const {},
        providerName: 'Provider',
      );

      expect(request.stillUrl, isNull);
    });
  });

  group('episodeStillUrlFromEpisodes', () {
    EpisodeList listed({
      required int episodeId,
      required int episodeNumber,
      String? stillPath,
    }) =>
        EpisodeList(
          episodeId: episodeId,
          episodeNumber: episodeNumber,
          seasonNumber: 1,
          stillPath: stillPath,
        );

    test('resolves the still of the episode matched by TMDB episode id', () {
      final url = episodeStillUrlFromEpisodes(
        [
          listed(episodeId: 62085, episodeNumber: 1, stillPath: '/s1.jpg'),
          listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg'),
        ],
        episodeId: 62086,
        season: 1,
        episodeNumber: 2,
      );

      expect(
        url,
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s2.jpg',
      );
    });

    test('falls back to matching by season and episode number', () {
      final url = episodeStillUrlFromEpisodes(
        [
          listed(episodeId: 62085, episodeNumber: 1, stillPath: '/s1.jpg'),
          listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg'),
        ],
        season: 1,
        episodeNumber: 1,
      );

      expect(
        url,
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s1.jpg',
      );
    });

    test('returns null when the episode has no still', () {
      expect(
        episodeStillUrlFromEpisodes(
          [listed(episodeId: 62086, episodeNumber: 2)],
          episodeId: 62086,
          season: 1,
          episodeNumber: 2,
        ),
        isNull,
      );
    });

    test('returns null for an empty episode list', () {
      expect(
        episodeStillUrlFromEpisodes(
          const [],
          episodeId: 62086,
          season: 1,
          episodeNumber: 2,
        ),
        isNull,
      );
    });

    test('never attaches another episode\'s still', () {
      expect(
        episodeStillUrlFromEpisodes(
          [listed(episodeId: 62085, episodeNumber: 1, stillPath: '/s1.jpg')],
          episodeId: 62086,
          season: 1,
          episodeNumber: 2,
        ),
        isNull,
      );
    });
  });
}
