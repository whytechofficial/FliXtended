import 'dart:math';

import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/services/surprise_me.dart';
import 'package:flutter_test/flutter_test.dart';

MediaItem _item(int id, {MediaKind kind = MediaKind.movie}) => MediaItem(
      kind: kind,
      id: id,
      title: 'Title $id',
      overview: '',
      posterPath: null,
      backdropPath: null,
      rating: 7.0,
      releaseDate: '2024-01-01',
    );

void main() {
  test('excludes Continue Watching and deduplicates candidates', () {
    final a = _item(1);
    final b = _item(2);
    final c = _item(3);

    final picked = <int>{};
    final rng = Random(42);
    for (var i = 0; i < 30; i++) {
      final result = pickSurpriseTitle(
        candidates: [a, a, b, b, c],
        excludedStableIds: {a.stableId},
        random: rng,
      );
      expect(result, isNotNull);
      expect(result!.id, isNot(1));
      picked.add(result.id);
    }
    expect(picked, {2, 3});
  });

  test('returns null when pool is empty or all excluded', () {
    final a = _item(1);
    expect(pickSurpriseTitle(candidates: const []), isNull);
    expect(
      pickSurpriseTitle(candidates: [a], excludedStableIds: {a.stableId}),
      isNull,
    );
  });
}
