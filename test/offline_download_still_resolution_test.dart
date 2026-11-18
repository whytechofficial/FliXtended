import 'package:flixquest/catalog/season_source.dart';
import 'package:flixquest/models/credits.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/models/images.dart';
import 'package:flixquest/models/offline_download.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flixquest/models/videos.dart';
import 'package:flixquest/provider/offline_download_provider.dart';
import 'package:flixquest/services/offline_download_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGateway implements OfflineDownloadGateway {
  @override
  Stream<List<OfflineDownload>> get downloadEvents =>
      const Stream<List<OfflineDownload>>.empty();

  @override
  Future<List<OfflineDownload>> getDownloads() async => const [];

  @override
  Future<void> enqueue(OfflineDownloadRequest request) =>
      throw UnimplementedError();

  @override
  Future<void> pause(String id) => throw UnimplementedError();

  @override
  Future<void> resume(String id) => throw UnimplementedError();

  @override
  Future<void> retry(String id) => throw UnimplementedError();

  @override
  Future<void> remove(String id) => throw UnimplementedError();

  @override
  Future<OfflineExportProgress> getExportProgress(String id) =>
      throw UnimplementedError();

  @override
  Future<void> openExternal(String id) => throw UnimplementedError();

  @override
  Future<bool> saveCopy(String id) => throw UnimplementedError();
}

class _FakeSeasonSource implements SeasonSource {
  _FakeSeasonSource({required this.episodesBySeason, this.throwOnEpisodes = false});

  final Map<int, List<EpisodeList>> episodesBySeason;
  final bool throwOnEpisodes;
  int episodesCalls = 0;

  @override
  Future<List<EpisodeList>> episodes(int seriesId, int season) async {
    episodesCalls++;
    if (throwOnEpisodes) throw StateError('TMDB is down');
    return episodesBySeason[season] ?? const <EpisodeList>[];
  }

  @override
  Future<TVDetails> series(int seriesId) => throw UnimplementedError();

  @override
  Future<List<Genres>> genres(int seriesId) => throw UnimplementedError();

  @override
  Future<Credits> seasonCredits(int seriesId, int season) =>
      throw UnimplementedError();

  @override
  Future<Images> seasonImages(int seriesId, int season) =>
      throw UnimplementedError();

  @override
  Future<Videos> seasonVideos(int seriesId, int season) =>
      throw UnimplementedError();

  @override
  Future<EpisodeList> episode(int seriesId, int season, int episode) =>
      throw UnimplementedError();

  @override
  Future<Credits> episodeCredits(int seriesId, int season, int episode) =>
      throw UnimplementedError();

  @override
  Future<Images> episodeImages(int seriesId, int season, int episode) =>
      throw UnimplementedError();
}

OfflineDownload download({
  required String id,
  int? contentId = 1396,
  int? seasonNumber = 1,
  int? episodeNumber = 2,
  int? episodeId,
  String? stillUrl,
}) =>
    OfflineDownload.fromMap({
      'id': id,
      'title': 'Example Show',
      'mediaType': 'episode',
      'quality': '720p',
      'state': 'completed',
      'progress': 100,
      'bytesDownloaded': 1000,
      'contentLength': 1000,
      'createdAt': 1234,
      'contentId': contentId,
      'seasonNumber': seasonNumber,
      'episodeNumber': episodeNumber,
      'episodeId': episodeId,
      'stillUrl': stillUrl,
    });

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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('OfflineDownloadProvider.resolveStill', () {
    test('resolves the still of an older download and caches it', () async {
      final source = _FakeSeasonSource(episodesBySeason: {
        1: [
          listed(episodeId: 62085, episodeNumber: 1, stillPath: '/s1.jpg'),
          listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg'),
        ],
      });
      final provider = OfflineDownloadProvider(service: _FakeGateway());
      final item = download(id: 'tv_1396_s1_e2', episodeId: 62086);

      expect(provider.stillFor(item), isNull);

      await provider.resolveStill(item, source);
      expect(
        provider.stillFor(item),
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s2.jpg',
      );

      // A second lookup does not fetch again.
      await provider.resolveStill(item, source);
      expect(source.episodesCalls, 1);
    });

    test('episodes of one season share a single season fetch', () async {
      final source = _FakeSeasonSource(episodesBySeason: {
        1: [
          listed(episodeId: 62085, episodeNumber: 1, stillPath: '/s1.jpg'),
          listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg'),
        ],
      });
      final provider = OfflineDownloadProvider(service: _FakeGateway());

      await provider.resolveStill(
        download(id: 'tv_1396_s1_e1', episodeId: 62085, episodeNumber: 1),
        source,
      );
      await provider.resolveStill(
        download(id: 'tv_1396_s1_e2', episodeId: 62086, episodeNumber: 2),
        source,
      );

      expect(source.episodesCalls, 1);
      expect(
        provider.stillFor(
          download(id: 'tv_1396_s1_e1', episodeId: 62085, episodeNumber: 1),
        ),
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s1.jpg',
      );
    });

    test('a settled miss is not re-fetched', () async {
      final source = _FakeSeasonSource(episodesBySeason: {
        1: [listed(episodeId: 62086, episodeNumber: 2)],
      });
      final provider = OfflineDownloadProvider(service: _FakeGateway());
      final item = download(id: 'tv_1396_s1_e2', episodeId: 62086);

      await provider.resolveStill(item, source);
      expect(provider.stillFor(item), isNull);

      await provider.resolveStill(item, source);
      expect(source.episodesCalls, 1);
    });

    test('a failed fetch records nothing and retries next time', () async {
      final failing = _FakeSeasonSource(
        episodesBySeason: const {},
        throwOnEpisodes: true,
      );
      final provider = OfflineDownloadProvider(service: _FakeGateway());
      final item = download(id: 'tv_1396_s1_e2', episodeId: 62086);

      await provider.resolveStill(item, failing);
      expect(provider.stillFor(item), isNull);

      final working = _FakeSeasonSource(episodesBySeason: {
        1: [listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg')],
      });
      await provider.resolveStill(item, working);
      expect(
        provider.stillFor(item),
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s2.jpg',
      );
      expect(working.episodesCalls, 1);
    });

    test('an empty season list records nothing and retries next time',
        () async {
      final empty = _FakeSeasonSource(episodesBySeason: const {});
      final provider = OfflineDownloadProvider(service: _FakeGateway());
      final item = download(id: 'tv_1396_s1_e2', episodeId: 62086);

      await provider.resolveStill(item, empty);
      expect(provider.stillFor(item), isNull);

      // The empty list was a transient response, not a missing still:
      // the next lookup fetches again instead of treating it as settled.
      final working = _FakeSeasonSource(episodesBySeason: {
        1: [listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg')],
      });
      await provider.resolveStill(item, working);
      expect(
        provider.stillFor(item),
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s2.jpg',
      );
      expect(working.episodesCalls, 1);
    });

    test('a stored still wins without any fetch', () async {
      final source = _FakeSeasonSource(episodesBySeason: {
        1: [listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg')],
      });
      final provider = OfflineDownloadProvider(service: _FakeGateway());
      final item = download(
        id: 'tv_1396_s1_e2',
        episodeId: 62086,
        stillUrl: 'https://example.test/stored.jpg',
      );

      expect(provider.stillFor(item), 'https://example.test/stored.jpg');
      await provider.resolveStill(item, source);
      expect(source.episodesCalls, 0);
    });

    test('does nothing without the ids a lookup needs', () async {
      final source = _FakeSeasonSource(episodesBySeason: {
        1: [listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg')],
      });
      final provider = OfflineDownloadProvider(service: _FakeGateway());

      await provider.resolveStill(
        download(id: 'tv_unknown', contentId: null),
        source,
      );
      expect(source.episodesCalls, 0);
    });

    test('a resolved still survives a new provider instance', () async {
      final source = _FakeSeasonSource(episodesBySeason: {
        1: [listed(episodeId: 62086, episodeNumber: 2, stillPath: '/s2.jpg')],
      });
      final item = download(id: 'tv_1396_s1_e2', episodeId: 62086);
      final first = OfflineDownloadProvider(service: _FakeGateway());

      await first.resolveStill(item, source);
      // Let the fire-and-forget persist finish.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final second = OfflineDownloadProvider(service: _FakeGateway());
      final freshSource = _FakeSeasonSource(episodesBySeason: const {});
      await second.initialize();
      // The persisted cache loads lazily on the first lookup, so the
      // still is picked up without any network fetch.
      await second.resolveStill(item, freshSource);
      expect(
        second.stillFor(item),
        'https://jiofix.aadilsamjeed.workers.dev/im/w300/s2.jpg',
      );
      expect(freshSource.episodesCalls, 0);
    });
  });
}
