import 'package:flutter_test/flutter_test.dart';

import 'package:flixquest/models/list_theme.dart';

void main() {
  group('ListTheme.detect (beta91 item 5: whole-phrase name matching)',
      () {
    test('franchise names resolve to their franchise theme', () {
      expect(ListTheme.detect('My favorite Marvel movies')?.id, 'marvel');
      expect(ListTheme.detect('MCU ranked')?.id, 'marvel');
      expect(ListTheme.detect('Batman films')?.id, 'dc');
      expect(ListTheme.detect('The Dark Knight trilogy')?.id, 'dc');
      expect(ListTheme.detect('Star Wars saga')?.id, 'star-wars');
      expect(ListTheme.detect('John Wick trilogy')?.id, 'john-wick');
      expect(ListTheme.detect('Christopher Nolan')?.id, 'nolan');
      expect(ListTheme.detect('Disney Princess movies')?.id,
          'disney-princess');
    });

    test('genre names still resolve', () {
      expect(ListTheme.detect('Oscar Winning Horror Movies')?.id, 'horror');
      expect(ListTheme.detect('Best horror')?.id, 'horror');
    });

    test('generic lists get no theme', () {
      expect(ListTheme.detect('my favorites'), isNull);
      expect(ListTheme.detect('My Favourites'), isNull);
      expect(ListTheme.detect('watch later'), isNull);
      expect(ListTheme.detect(''), isNull);
    });

    test('whole phrases only: common words do not misfire', () {
      // "Lovely" contains "love" but is not the word "love".
      expect(ListTheme.detect('Lovely films'), isNull);
      // "Wicker" contains "wick" but is not John Wick.
      expect(ListTheme.detect('Wicker Man'), isNull);
    });

    test('franchise themes win over genre themes', () {
      expect(ListTheme.detect('Marvel Horror Movies')?.id, 'marvel');
    });
  });

  group('ListTheme.detectFranchiseForCover (beta91 item 7)', () {
    test('name wins outright', () {
      expect(
        ListTheme.detectFranchiseForCover(
          'My favorite Marvel movies',
          const <String>['Inception', 'Dunkirk'],
        )?.id,
        'marvel',
      );
    });

    test('most-titles fallback: a mostly-Marvel list with a plain name',
        () {
      expect(
        ListTheme.detectFranchiseForCover(
          'Weekend watches',
          const <String>[
            'Iron Man',
            'Thor',
            'Captain America: The First Avenger',
            'The Avengers',
            'Guardians of the Galaxy',
            'Inception',
          ],
        )?.id,
        'marvel',
      );
    });

    test('one franchise film in a mixed list is not a majority', () {
      expect(
        ListTheme.detectFranchiseForCover(
          'Mixed bag',
          const <String>[
            'Iron Man',
            'Inception',
            'Dunkirk',
            'The Godfather',
            'Pulp Fiction',
            'Spirited Away',
          ],
        ),
        isNull,
      );
    });

    test('Dark Knight trilogy reads as DC, not Nolan (tie: DC first)', () {
      expect(
        ListTheme.detectFranchiseForCover(
          'Trilogy',
          const <String>[
            'Batman Begins',
            'The Dark Knight',
            'The Dark Knight Rises',
          ],
        )?.id,
        'dc',
      );
    });

    test('byId round-trips the stored cover value', () {
      expect(ListTheme.byId('marvel')?.franchiseLabel, 'MCU');
      expect(ListTheme.byId('dc')?.franchiseLabel, 'DC');
      expect(ListTheme.byId('nope'), isNull);
    });
  });
}
