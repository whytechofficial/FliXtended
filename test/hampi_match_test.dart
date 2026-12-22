import 'package:flixquest/video_providers/castle.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Hampi rejects wrong-year Premalu (Aha movie mismatch) and keeps exact match', () {
    final rows = [
      {'id': 'wrong-aha', 'title': 'Premalu', 'publishTime': '2021-05-10', 'duration': 95},
      {'id': 'right-2024', 'title': 'Premalu', 'publishTime': '2024-02-09', 'duration': 156, 'language': 'ml'},
    ];
    final picked = Castle.pickBestMatch(
      rows,
      'Premalu',
      releaseYear: 2024,
      runtimeMinutes: 156,
      originalLanguage: 'ml',
    );
    expect(picked, isNotNull);
    expect(picked!['id'], 'right-2024');
  });

  test('Hampi returns honest no-match when only wrong year exists', () {
    final rows = [
      {'id': 'wrong-aha', 'title': 'Premalu', 'publishTime': '2020-01-01', 'duration': 156},
    ];
    final picked = Castle.pickBestMatch(
      rows,
      'Premalu',
      releaseYear: 2024,
      runtimeMinutes: 156,
    );
    expect(picked, isNull);
  });

  test('Hampi rejects gross runtime mismatch', () {
    final rows = [
      {'id': 'wrong-rt', 'title': 'Premalu', 'publishTime': '2024-02-09', 'duration': 80},
    ];
    final picked = Castle.pickBestMatch(
      rows,
      'Premalu',
      releaseYear: 2024,
      runtimeMinutes: 156,
    );
    expect(picked, isNull);
  });
}
