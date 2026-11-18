import 'package:flixquest/functions/offline_up_next.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 11, 18);

EpisodeList _ep(int season, int number, {String airDate = '2020-01-01'}) =>
    EpisodeList(
      episodeId: season * 100 + number,
      episodeNumber: number,
      seasonNumber: season,
      name: 'Episode $number',
      airDate: airDate,
    );

Seasons _season(int number, int count) => Seasons(
      seasonNumber: number,
      episodeCount: count,
      name: 'Season $number',
    );

void main() {
  group('upNextForFinishedDownload', () {
    test('next episode in the same season', () {
      final next = upNextForFinishedDownload(
        seriesId: 1396,
        seriesName: 'The Gentlemen',
        season: 1,
        episode: 3,
        episodeId: 103,
        seasonEpisodes: [
          for (var i = 1; i <= 8; i++) _ep(1, i),
        ],
        allSeasons: [_season(1, 8)],
        now: _now,
      );
      expect(next, isNotNull);
      expect(next!.season, 1);
      expect(next.episode, 4);
      expect(next.episodeId, 104);
      expect(next.label, 'S1:E4');
    });

    test('last episode of a season offers the next season first episode',
        () {
      final next = upNextForFinishedDownload(
        seriesId: 1396,
        seriesName: 'The Gentlemen',
        season: 1,
        episode: 8,
        episodeId: 108,
        seasonEpisodes: [
          for (var i = 1; i <= 8; i++) _ep(1, i),
        ],
        allSeasons: [_season(1, 8), _season(2, 8)],
        now: _now,
      );
      expect(next, isNotNull);
      expect(next!.season, 2);
      expect(next.episode, 1);
      expect(next.label, 'S2:E1');
    });

    test('last episode with no next season offers nothing', () {
      final next = upNextForFinishedDownload(
        seriesId: 1396,
        seriesName: 'The Gentlemen',
        season: 1,
        episode: 8,
        episodeId: 108,
        seasonEpisodes: [
          for (var i = 1; i <= 8; i++) _ep(1, i),
        ],
        allSeasons: [_season(1, 8)],
        now: _now,
      );
      expect(next, isNull);
    });

    test('a next episode that has not aired yet offers nothing', () {
      final next = upNextForFinishedDownload(
        seriesId: 1396,
        seriesName: 'The Gentlemen',
        season: 1,
        episode: 3,
        episodeId: 103,
        seasonEpisodes: [
          for (var i = 1; i <= 8; i++)
            _ep(1, i, airDate: i == 4 ? '2099-01-01' : '2020-01-01'),
        ],
        allSeasons: [_season(1, 8)],
        now: _now,
      );
      expect(next, isNull);
    });

    test('a next season with no episodes offers nothing', () {
      final next = upNextForFinishedDownload(
        seriesId: 1396,
        seriesName: 'The Gentlemen',
        season: 1,
        episode: 8,
        episodeId: 108,
        seasonEpisodes: [
          for (var i = 1; i <= 8; i++) _ep(1, i),
        ],
        allSeasons: [_season(1, 8), _season(2, 0)],
        now: _now,
      );
      expect(next, isNull);
    });
  });
}
