import 'dart:math';

import '../catalog/media_item.dart';

/// Picks one random title from [candidates] excluding any `stableId` present
/// in [excludedStableIds] (Continue Watching / seen / watchlist).
///
/// Returns `null` when no eligible title is available (e.g. offline first
/// launch or everything already watched/saved).
MediaItem? pickSurpriseTitle({
  required Iterable<MediaItem> candidates,
  Set<String> excludedStableIds = const <String>{},
  Random? random,
}) {
  final seen = <String>{};
  final pool = <MediaItem>[];
  for (final item in candidates) {
    final key = item.stableId;
    if (excludedStableIds.contains(key)) continue;
    if (!seen.add(key)) continue;
    pool.add(item);
  }
  if (pool.isEmpty) return null;
  final rng = random ?? Random();
  return pool[rng.nextInt(pool.length)];
}
