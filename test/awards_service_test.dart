import 'dart:convert';
import 'dart:io';

import 'package:flixquest/services/awards_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AwardsService.instance.resetForTesting();
  });

  test('lookup hit, miss, and movie/TV multi-award priority', () {
    final sample = jsonEncode({
      'entries': [
        {
          't': 872585,
          'm': 'movie',
          'b': 'globe',
          'c': 'Best Motion Picture - Drama',
          'y': 2024,
        },
        {
          't': 872585,
          'm': 'movie',
          'b': 'oscar',
          'c': 'Best Picture',
          'y': 2024,
        },
        {
          't': 1396,
          'm': 'tv',
          'b': 'globe',
          'c': 'Best Television Series - Drama',
          'y': 2014,
        },
        {
          't': 1396,
          'm': 'tv',
          'b': 'emmy',
          'c': 'Outstanding Drama Series',
          'y': 2014,
        },
      ],
    });
    AwardsService.instance.loadFromJsonString(sample);

    // Hit & movie priority: Oscar > Globe
    expect(
      AwardsService.instance.highestAward(mediaType: 'movie', tmdbId: 872585),
      AwardBody.oscar,
    );
    final movieAwards = AwardsService.instance.awardsFor(
      mediaType: 'movie',
      tmdbId: 872585,
    );
    expect(movieAwards.length, 2);
    expect(movieAwards.first.formattedChip, 'Oscar — Best Picture (2024)');

    // TV priority: Emmy > Globe
    expect(
      AwardsService.instance.highestAward(mediaType: 'tv', tmdbId: 1396),
      AwardBody.emmy,
    );

    // Miss
    expect(
      AwardsService.instance.highestAward(mediaType: 'movie', tmdbId: 999999999),
      isNull,
    );
    expect(
      AwardsService.instance.awardsFor(mediaType: 'movie', tmdbId: 999999999),
      isEmpty,
    );
  });

  test('bundled assets/awards/awards.json parses and contains Oppenheimer & Parasite', () {
    final raw = File('assets/awards/awards.json').readAsStringSync();
    AwardsService.instance.loadFromJsonString(raw);

    expect(
      AwardsService.instance.highestAward(mediaType: 'movie', tmdbId: 872585),
      AwardBody.oscar,
    );
    expect(
      AwardsService.instance.highestAward(mediaType: 'movie', tmdbId: 496243),
      AwardBody.oscar,
    );
    expect(AwardsService.instance.topWinners(AwardBody.oscar, limit: 20).length, 20);
    expect(AwardsService.instance.topWinners(AwardBody.emmy, limit: 20).length, 20);
    expect(AwardsService.instance.topWinners(AwardBody.globe, limit: 20).length, 20);
  });

  test('bundled assets/awards/indian_awards.json parses and is detail-only', () {
    final raw = File('assets/awards/indian_awards.json').readAsStringSync();
    AwardsService.instance.loadIndianFromJsonString(raw);

    // TMDB id lookup: Nanpakal Nerathu Mayakkam (876845)
    final nnm = AwardsService.instance.indianAwardsFor(
      tmdbId: 876845,
      title: 'Nanpakal Nerathu Mayakkam',
      year: 2022,
    );
    expect(nnm.length, 3);
    expect(
      nnm.map((e) => e.formattedChip),
      contains('Kerala State Film Award · Best Film'),
    );
    expect(
      nnm.map((e) => e.formattedChip),
      contains('Filmfare South · Best Actor (Malayalam)'),
    );

    // Title + year fallback lookup: Aattam (tmdbId: null)
    final aattam = AwardsService.instance.indianAwardsFor(
      tmdbId: null,
      title: 'Aattam!',
      year: 2023,
    );
    expect(aattam, hasLength(1));
    expect(
      aattam.first.formattedChip,
      'National Film Award · Best Feature Film',
    );

    // Detail-only: Indian awards NEVER pollute Home rows or poster badges.
    expect(
      AwardsService.instance.highestAward(mediaType: 'movie', tmdbId: 876845),
      isNull,
    );
    expect(
      AwardsService.instance.topWinners(AwardBody.oscar, limit: 50),
      isEmpty,
    );
  });
}
