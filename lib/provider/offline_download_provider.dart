import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../catalog/season_source.dart';
import '../functions/episode_still.dart';
import '../models/offline_download.dart';
import '../models/tv.dart';
import '../services/offline_download_service.dart';

class OfflineDownloadProvider extends ChangeNotifier {
  OfflineDownloadProvider({OfflineDownloadGateway? service})
      : _service = service ?? OfflineDownloadService.instance;

  final OfflineDownloadGateway _service;
  StreamSubscription<List<OfflineDownload>>? _subscription;
  List<OfflineDownload> _downloads = const [];
  final Map<String, _DownloadRateSample> _rateSamples = {};
  final Map<String, OfflineExportProgress> _exports = {};
  bool _initialized = false;
  bool _loading = false;
  String? _error;

  /// Stills resolved on demand for downloads enqueued before stills were
  /// stored (beta76), by download id. A value of '' means the lookup
  /// settled and TMDB has no still for that episode, so it is not
  /// re-fetched on every scroll. Loaded lazily on the first lookup and
  /// saved to SharedPreferences, so a resolved still survives a restart.
  /// The load is deliberately lazy: reading preferences here must never
  /// block provider initialisation.
  static const _resolvedStillsKey = 'offline_download_resolved_stills';
  Map<String, String> _resolvedStills = {};
  Future<void>? _stillCacheLoad;

  /// One in-flight season fetch per show-season, shared by every episode
  /// row of that season expanded at once.
  final Map<String, Future<List<EpisodeList>>> _seasonLoads = {};
  final Set<String> _resolvingStills = {};

  List<OfflineDownload> get downloads => _downloads;
  bool get loading => _loading;
  String? get error => _error;
  OfflineExportProgress? exportFor(String id) => _exports[id];

  /// The still to show for [download]: the URL stored at enqueue time,
  /// or one resolved on demand for an older download. Null when no still
  /// is known yet — the row falls back to the E-number badge.
  String? stillFor(OfflineDownload download) {
    final stored = download.stillUrl;
    if (stored != null && stored.isNotEmpty) return stored;
    final resolved = _resolvedStills[download.id];
    if (resolved == null || resolved.isEmpty) return null;
    return resolved;
  }

  /// Whether a still lookup has already settled for [download] — either
  /// it was stored at enqueue time or an on-demand lookup finished.
  bool _stillSettled(OfflineDownload download) =>
      (download.stillUrl?.isNotEmpty ?? false) ||
      _resolvedStills.containsKey(download.id);

  /// Resolves the still for an older download that was enqueued without
  /// one, from the episode's TMDB data, and caches the result. Safe to
  /// call from every row build: a settled lookup and an in-flight one
  /// both return immediately, and episodes of one season share a single
  /// season fetch. A failed fetch records nothing, so the badge stays
  /// and the next time the row is shown it tries again.
  Future<void> resolveStill(
    OfflineDownload download,
    SeasonSource source,
  ) async {
    if (_stillSettled(download)) return;
    if (_resolvingStills.contains(download.id)) return;
    final seriesId = download.contentId;
    final season = download.seasonNumber;
    final episodeNumber = download.episodeNumber;
    if (seriesId == null || season == null || episodeNumber == null) return;
    await _ensureStillCacheLoaded();
    if (_stillSettled(download)) {
      // The persisted cache may have settled it; let the row rebuild
      // with the still instead of the badge.
      notifyListeners();
      return;
    }
    _resolvingStills.add(download.id);
    try {
      final episodes = await _seasonEpisodes(source, seriesId, season);
      if (episodes.isEmpty) {
        // An empty season list says nothing about the episode — a
        // transient TMDB response, not a missing still — so record
        // nothing: the next time the row is shown it tries again.
        return;
      }
      final url = episodeStillUrlFromEpisodes(
        episodes,
        episodeId: download.episodeId,
        season: season,
        episodeNumber: episodeNumber,
      );
      // An empty value records a settled miss, so the lookup is not
      // repeated on every scroll or restart.
      _resolvedStills[download.id] = url ?? '';
      unawaited(_saveStillCache());
      notifyListeners();
    } catch (_) {
      // A failed lookup (offline, TMDB down) records nothing: the badge
      // stays and the next time the row is shown it tries again.
    } finally {
      _resolvingStills.remove(download.id);
    }
  }

  /// A season's episodes, fetched once per show-season; a failure is
  /// forgotten so the next row asks again, and so is an empty list: it
  /// says nothing about the episodes, so caching it would strand every
  /// row of that season on the badge until an app restart.
  Future<List<EpisodeList>> _seasonEpisodes(
    SeasonSource source,
    int seriesId,
    int season,
  ) {
    final key = '$seriesId:$season';
    final cached = _seasonLoads[key];
    if (cached != null) return cached;
    final load = source
        .episodes(seriesId, season)
        .timeout(const Duration(seconds: 45));
    _seasonLoads[key] = load;
    // A block body on purpose: returning the removed future would make
    // this derived future complete with the same error, unhandled, even
    // though the awaiter catches it.
    load.then<void>(
      (episodes) {
        if (episodes.isEmpty) _seasonLoads.remove(key);
      },
      onError: (Object _) {
        _seasonLoads.remove(key);
      },
    );
    return load;
  }

  Future<void> _ensureStillCacheLoaded() {
    return _stillCacheLoad ??= _loadStillCache();
  }

  Future<void> _loadStillCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_resolvedStillsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _resolvedStills = decoded.map(
          (key, value) => MapEntry(key.toString(), value?.toString() ?? ''),
        );
      }
    } catch (_) {
      _resolvedStills = {};
    }
  }

  Future<void> _saveStillCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_resolvedStillsKey, jsonEncode(_resolvedStills));
    } catch (_) {
      // The in-memory cache still serves this session; the lookup just
      // repeats after a restart.
    }
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    _subscription = _service.downloadEvents.listen(
      _replaceDownloads,
      onError: (Object error) {
        _error = error.toString();
        notifyListeners();
      },
    );
    await refresh();
  }

  Future<void> refresh() async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      _replaceDownloads(await _service.getDownloads());
    } catch (error) {
      _error = error.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> enqueue(OfflineDownloadRequest request) async {
    _error = null;
    try {
      await _service.enqueue(request);
      await refresh();
    } catch (error) {
      _error = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> pause(String id) => _perform(() => _service.pause(id));
  Future<void> resume(String id) => _perform(() => _service.resume(id));
  Future<void> retry(String id) => _perform(() => _service.retry(id));
  Future<void> remove(String id) => _perform(() => _service.remove(id));
  Future<OfflineExportProgress> getExportProgress(String id) =>
      _service.getExportProgress(id);
  Future<void> openExternal(String id) =>
      _runExport(id, () => _service.openExternal(id));
  Future<bool> saveCopy(String id) =>
      _runExport(id, () => _service.saveCopy(id));

  Future<T> _runExport<T>(String id, Future<T> Function() operation) async {
    _exports[id] = const OfflineExportProgress(state: 'starting');
    notifyListeners();
    var polling = true;
    var querying = false;

    Future<void> updateProgress() async {
      if (!polling || querying) return;
      querying = true;
      try {
        final next = await _service.getExportProgress(id);
        if (!polling) return;
        if (next.state == 'idle') {
          _exports.remove(id);
        } else {
          _exports[id] = next;
        }
        notifyListeners();
      } catch (_) {
        // The export method reports the actionable error. A transient progress
        // query failure should not abort the export itself.
      } finally {
        querying = false;
      }
    }

    final timer = Timer.periodic(
      const Duration(milliseconds: 350),
      (_) => unawaited(updateProgress()),
    );
    unawaited(updateProgress());
    try {
      return await operation();
    } finally {
      polling = false;
      timer.cancel();
      _exports.remove(id);
      notifyListeners();
    }
  }

  Future<void> _perform(Future<void> Function() operation) async {
    _error = null;
    try {
      await operation();
      await refresh();
    } catch (error) {
      _error = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  void _replaceDownloads(List<OfflineDownload> downloads) {
    final now = DateTime.now();
    final activeIds = downloads.map((download) => download.id).toSet();
    _rateSamples.removeWhere((id, _) => !activeIds.contains(id));

    final withRates = downloads.map((download) {
      if (download.state != OfflineDownloadState.downloading) {
        _rateSamples.remove(download.id);
        return download.copyWith(networkRateBytesPerSecond: 0);
      }

      final previous = _rateSamples[download.id];
      var rate = download.networkRateBytesPerSecond;
      if (previous == null || download.bytesDownloaded < previous.bytes) {
        _rateSamples[download.id] = _DownloadRateSample(
          bytes: download.bytesDownloaded,
          sampledAt: now,
          rate: rate,
        );
      } else {
        final elapsed = now.difference(previous.sampledAt).inMilliseconds;
        if (elapsed >= 400) {
          final bytesAdded = download.bytesDownloaded - previous.bytes;
          final measuredRate = bytesAdded * 1000 / elapsed;
          rate = previous.rate <= 0
              ? measuredRate
              : (measuredRate * .65) + (previous.rate * .35);
          if (rate < 1024) rate = 0;
          _rateSamples[download.id] = _DownloadRateSample(
            bytes: download.bytesDownloaded,
            sampledAt: now,
            rate: rate,
          );
        } else {
          rate = previous.rate;
        }
      }
      return download.copyWith(networkRateBytesPerSecond: rate);
    });

    final sorted = List<OfflineDownload>.of(withRates)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _downloads = List.unmodifiable(sorted);
    notifyListeners();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

class _DownloadRateSample {
  const _DownloadRateSample({
    required this.bytes,
    required this.sampledAt,
    required this.rate,
  });

  final int bytes;
  final DateTime sampledAt;
  final double rate;
}
