import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/mobile/widgets/award_rows.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flutter_test/flutter_test.dart';

MediaItem _movie(int id, {String? poster, String? backdrop}) =>
    MediaItem.fromMovie(
      Movie(
        id: id,
        title: 'Movie $id',
        posterPath: poster,
        backdropPath: backdrop,
      ),
    );

void main() {
  test('award rows drop poster-less items and backfill up to target', () async {
    final ids = List<int>.generate(40, (i) => i + 1);
    var attempts = 0;

    final result = await AwardWinnerRows.resolveWithBackfill<int>(
      candidates: ids,
      targetCount: 20,
      maxAttempts: 40,
      resolve: (id) async {
        attempts++;
        // First 5 have neither poster nor backdrop; #6 has backdrop only.
        if (id <= 5) return _movie(id);
        if (id == 6) return _movie(id, backdrop: '/b6.jpg');
        if (id == 10) return _movie(id, poster: '   ', backdrop: '');
        return _movie(id, poster: '/p$id.jpg');
      },
    );

    expect(result.length, 20);
    expect(result.every(AwardWinnerRows.hasArtwork), isTrue);
    expect(result.any((item) => item.id <= 5 || item.id == 10), isFalse);
    expect(result.first.id, 6);
    expect(attempts, 26);
  });

  test('award rows respect maxAttempts bound when pool lacks artwork', () async {
    final ids = List<int>.generate(80, (i) => i + 1);
    var attempts = 0;

    final result = await AwardWinnerRows.resolveWithBackfill<int>(
      candidates: ids,
      targetCount: 20,
      maxAttempts: 40,
      resolve: (id) async {
        attempts++;
        return _movie(id); // always missing artwork
      },
    );

    expect(result, isEmpty);
    expect(attempts, 40);
  });
}
