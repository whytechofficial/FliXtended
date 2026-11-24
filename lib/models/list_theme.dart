import 'package:flutter/material.dart';

import 'occasional_theme.dart';

/// Per-list theming for the list detail screen (beta90 item 20, beta91
/// item 5).
///
/// A list's title is matched — case-insensitively, by whole phrase — to
/// one of these themes, and the detail screen alone takes that theme's
/// colours (background tint + accent) and its floating symbols (the
/// subject's OWN icons, painted by [ListThemeSymbolsOverlay] in
/// `lib/widgets/list_theme_symbols.dart`) plus the full effects overlay
/// ([OccasionalEffectOverlay] with the theme's [OccasionalEffectType],
/// the same overlay the seasonal Christmas/Diwali effects use). The rest
/// of the app stays on the default charcoal+gold.
///
/// A theme is the subject's own symbols floating around the list screen
/// plus its colours — generic sparkles/effects alone are not a theme.
/// The symbols are simple ORIGINAL shapes/silhouettes drawn with
/// CustomPainter, never copied logo image files.
///
/// Generic titles ("my favorites", "my favourites", "watch later")
/// match no keyword and get no theme: [detect] returns null and the
/// detail screen is exactly as before. Matching uses whole phrases, not
/// single common words, so "Lovely films" does not read as romance and
/// "Wicker Man" does not read as John Wick. The cover sheet (beta90
/// item 19b, beta91 item 7) reuses [detect] for its themed-cover option
/// and [detectFranchiseForCover] for its franchise-cover option.
@immutable
class ListTheme {
  const ListTheme({
    required this.id,
    required this.displayName,
    required this.keywords,
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.effectType,
    required this.darkBackground,
    required this.lightBackground,
    this.isFranchise = false,
    this.franchiseLabel = '',
    this.titleKeywords = const <String>[],
  });

  final String id;

  /// Shown as the detail screen's kicker above the list name, and as the
  /// themed-cover caption in the cover sheet.
  final String displayName;

  /// Lowercase phrases matched against the lowercased list title, on
  /// word boundaries (see [detect]).
  final List<String> keywords;

  final Color primary;
  final Color secondary;
  final Color tertiary;

  /// The full-screen effect for this theme (sparkles, bats, stars…).
  final OccasionalEffectType effectType;

  /// The detail screen's background tint in each brightness.
  final Color darkBackground;
  final Color lightBackground;

  /// True for a franchise/IP theme (Marvel, DC, Star Wars, John Wick,
  /// Nolan, Disney Princess): only these get a franchise cover in the
  /// cover sheet (beta91 item 7). Genre themes (horror, Oscar…) keep
  /// the poster-under-a-wash themed cover instead.
  final bool isFranchise;

  /// The short mark lettered on the franchise cover ("MCU", "DC",
  /// "STAR WARS"): plain text, not a logo image.
  final String franchiseLabel;

  /// Film-title phrases that identify this franchise's movies, for the
  /// cover sheet's majority-content check ([detectFranchiseFromTitles]):
  /// "Iron Man" and "Thor" read as Marvel, "The Dark Knight" as DC.
  /// Only used for covers — themes themselves are name-only in beta91
  /// (content-based theme detection is phase 2, explicitly out of
  /// scope), so a list whose NAME matches nothing stays default even
  /// when most of its titles are one franchise.
  final List<String> titleKeywords;

  Color backgroundFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkBackground : lightBackground;

  /// The seasonal-theme shape the effects overlay already understands:
  /// enabled, with this theme's colours and effect. The overlay itself
  /// still honours reduced motion and the app being backgrounded.
  OccasionalTheme toOccasionalTheme() => OccasionalTheme(
        id: 'list-$id',
        displayName: displayName,
        enabled: true,
        userSelectable: false,
        priority: 0,
        primaryColor: primary,
        secondaryColor: secondary,
        tertiaryColor: tertiary,
        lightBackgroundColor: lightBackground,
        darkBackgroundColor: darkBackground,
        effect: OccasionalEffect(
          enabled: true,
          type: effectType,
          colors: <Color>[primary, secondary, tertiary],
        ),
      );

  /// A title with every non-alphanumeric run collapsed to one space,
  /// so "Sci-Fi", "sci fi" and "SCI-FI" all read the same, and a
  /// keyword only matches as a whole phrase ("love" matches "Love
  /// stories" but not "Lovely films"; "dc" matches "DC movies" but
  /// not a word that merely contains those letters).
  static String _normalized(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');

  static bool _matchesPhrase(String normalizedTitle, String keyword) {
    final normalizedKeyword = _normalized(keyword);
    if (normalizedKeyword.isEmpty) return false;
    return ' $normalizedTitle '.contains(' $normalizedKeyword ');
  }

  /// The first theme whose keyword appears in [title] as a whole
  /// phrase (case-insensitive), or null when nothing matches.
  /// Franchise themes are checked before the generic genre ones, so
  /// "Marvel Horror Movies" reads as Marvel and "Disney Animation"
  /// reads as animation, not as a franchise.
  static ListTheme? detect(String title) {
    final normalized = _normalized(title);
    if (normalized.isEmpty) return null;
    for (final theme in _themes) {
      for (final keyword in theme.keywords) {
        if (_matchesPhrase(normalized, keyword)) return theme;
      }
    }
    return null;
  }

  /// The theme with this [id], or null. Franchise covers store their
  /// theme id as the cover value, so the cover renders even if the
  /// list is later renamed.
  static ListTheme? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final theme in _themes) {
      if (theme.id == id) return theme;
    }
    return null;
  }

  /// The franchise most of [titles] belong to, or null. One vote per
  /// title per franchise (a title matching several of a franchise's
  /// phrases still counts once), sampled from the first 8 titles —
  /// the same sample and dominance rule as the cover sheet's person
  /// suggestion (count >= 2 AND count*2 >= sampled), so a single
  /// Marvel film in a mixed list does not make it a Marvel list.
  /// Ties go to the franchise listed first in [_themes]. This is the
  /// signal for Suggested franchise covers (beta91 item 7): the app
  /// does NOT store production-company data on list titles
  /// ([NamedListItem] keeps only display fields), and fetching full
  /// TMDB details per title just for a cover would add a network
  /// request per title, so title-keyword matching on the film titles
  /// is the best signal available. Its limit: it only knows the
  /// franchises in [titleKeywords] — an unlisted franchise film, or
  /// a title that shares a word with another franchise ("The Flash"
  /// vs "Flash Gordon"), can be missed or misread.
  static ListTheme? detectFranchiseFromTitles(Iterable<String> titles) {
    final sampled = titles.take(8).toList(growable: false);
    if (sampled.isEmpty) return null;
    final normalizedTitles =
        sampled.map(_normalized).toList(growable: false);
    ListTheme? best;
    var bestCount = 0;
    for (final theme in _themes) {
      if (!theme.isFranchise) continue;
      final phrases = <String>{...theme.keywords, ...theme.titleKeywords};
      var count = 0;
      for (final title in normalizedTitles) {
        for (final phrase in phrases) {
          if (_matchesPhrase(title, phrase)) {
            count++;
            break;
          }
        }
      }
      if (count > bestCount) {
        bestCount = count;
        best = theme;
      }
    }
    if (best == null || bestCount < 2 || bestCount * 2 < sampled.length) {
      return null;
    }
    return best;
  }

  /// The franchise for a Suggested franchise cover (beta91 item 7):
  /// the list NAME first (a franchise keyword in the name wins
  /// outright), then most-titles as the fallback — so "My favorite
  /// Marvel movies" and an untitled list that is mostly Marvel films
  /// both get a Marvel cover, while a genre-named list ("Oscar
  /// Winning Horror") only gets one when its titles say so.
  static ListTheme? detectFranchiseForCover(
    String name,
    Iterable<String> titles,
  ) {
    final byName = detect(name);
    if (byName != null && byName.isFranchise) return byName;
    return detectFranchiseFromTitles(titles);
  }

  static const List<ListTheme> _themes = <ListTheme>[
    ListTheme(
      id: 'marvel',
      displayName: 'Marvel',
      keywords: <String>['marvel', 'mcu', 'avengers'],
      primary: Color(0xFFE62429),
      secondary: Color(0xFFD4AF37),
      tertiary: Color(0xFF3A6EA5),
      effectType: OccasionalEffectType.sparkles,
      darkBackground: Color(0xFF1A0D0E),
      lightBackground: Color(0xFFFFF5F5),
      isFranchise: true,
      franchiseLabel: 'MCU',
      titleKeywords: <String>[
        'iron man',
        'thor',
        'captain america',
        'avengers',
        'guardians of the galaxy',
        'black panther',
        'doctor strange',
        'spider-man',
        'ant-man',
        'hulk',
        'x-men',
        'deadpool',
        'wolverine',
        'fantastic four',
        'daredevil',
        'eternals',
        'shang-chi',
        'black widow',
        'hawkeye',
        'loki',
        'wakanda',
        'captain marvel',
        'venom',
        'the incredible hulk',
      ],
    ),
    ListTheme(
      id: 'dc',
      displayName: 'DC',
      keywords: <String>[
        'dc',
        'dc comics',
        'batman',
        'superman',
        'justice league',
        'wonder woman',
        'the flash',
        'dark knight',
      ],
      primary: Color(0xFF1565C0),
      secondary: Color(0xFFD32F2F),
      tertiary: Color(0xFFFFD600),
      effectType: OccasionalEffectType.fireworks,
      darkBackground: Color(0xFF0A1220),
      lightBackground: Color(0xFFF0F6FF),
      isFranchise: true,
      franchiseLabel: 'DC',
      titleKeywords: <String>[
        'batman',
        'superman',
        'wonder woman',
        'aquaman',
        'the flash',
        'joker',
        'justice league',
        'shazam',
        'black adam',
        'suicide squad',
        'green lantern',
        'harley quinn',
        'birds of prey',
        'man of steel',
        'dark knight',
        'batgirl',
        'cyborg',
        'watchmen',
        'constantine',
        'the batman',
      ],
    ),
    ListTheme(
      id: 'star-wars',
      displayName: 'Star Wars',
      keywords: <String>['star wars', 'starwars'],
      primary: Color(0xFFFFE81F),
      secondary: Color(0xFF4A90D9),
      tertiary: Color(0xFFFFFFFF),
      effectType: OccasionalEffectType.stars,
      darkBackground: Color(0xFF0B0B12),
      lightBackground: Color(0xFFFFFBEB),
      isFranchise: true,
      franchiseLabel: 'STAR WARS',
      titleKeywords: <String>[
        'star wars',
        'the force awakens',
        'the last jedi',
        'the rise of skywalker',
        'rogue one',
        'the phantom menace',
        'attack of the clones',
        'revenge of the sith',
        'a new hope',
        'the empire strikes back',
        'return of the jedi',
        'mandalorian',
        'andor',
        'obi-wan',
        'ahsoka',
        'clone wars',
        'boba fett',
      ],
    ),
    ListTheme(
      id: 'john-wick',
      displayName: 'John Wick',
      keywords: <String>['john wick', 'wick'],
      primary: Color(0xFFD4AF37),
      secondary: Color(0xFF212121),
      tertiary: Color(0xFFB71C1C),
      effectType: OccasionalEffectType.sparkles,
      darkBackground: Color(0xFF12100A),
      lightBackground: Color(0xFFFFFBF0),
      isFranchise: true,
      franchiseLabel: 'JOHN WICK',
      titleKeywords: <String>['john wick'],
    ),
    ListTheme(
      id: 'nolan',
      displayName: 'Christopher Nolan',
      keywords: <String>['christopher nolan', 'nolan'],
      primary: Color(0xFF3949AB),
      secondary: Color(0xFF00BCD4),
      tertiary: Color(0xFFFFD54F),
      effectType: OccasionalEffectType.stars,
      darkBackground: Color(0xFF0D1020),
      lightBackground: Color(0xFFF2F4FF),
      isFranchise: true,
      franchiseLabel: 'NOLAN',
      titleKeywords: <String>[
        'inception',
        'interstellar',
        'tenet',
        'oppenheimer',
        'the dark knight',
        'the prestige',
        'memento',
        'dunkirk',
        'insomnia',
        'batman begins',
        'the dark knight rises',
      ],
    ),
    ListTheme(
      id: 'disney-princess',
      displayName: 'Disney Princess',
      keywords: <String>[
        'disney princess',
        'disney princesses',
        'princess movies',
        'princess films',
      ],
      primary: Color(0xFFEC407A),
      secondary: Color(0xFF7E57C2),
      tertiary: Color(0xFFFFD54F),
      effectType: OccasionalEffectType.sparkles,
      darkBackground: Color(0xFF1B0F1E),
      lightBackground: Color(0xFFFFF5FA),
      isFranchise: true,
      franchiseLabel: 'DISNEY PRINCESS',
      titleKeywords: <String>[
        'cinderella',
        'snow white',
        'sleeping beauty',
        'the little mermaid',
        'beauty and the beast',
        'aladdin',
        'tangled',
        'moana',
        'frozen',
        'brave',
        'mulan',
        'pocahontas',
        'the princess and the frog',
      ],
    ),
    ListTheme(
      id: 'horror',
      displayName: 'Horror',
      keywords: <String>['horror', 'scary', 'creepy', 'haunted'],
      primary: Color(0xFFFF6D00),
      secondary: Color(0xFF6A1B9A),
      tertiary: Color(0xFF212121),
      effectType: OccasionalEffectType.bats,
      darkBackground: Color(0xFF140B18),
      lightBackground: Color(0xFFFFF8F0),
    ),
    ListTheme(
      id: 'oscar',
      displayName: 'Oscar Winners',
      keywords: <String>['oscar', 'award', 'academy award'],
      primary: Color(0xFFD4AF37),
      secondary: Color(0xFFFFF3C4),
      tertiary: Color(0xFF8C6D1F),
      effectType: OccasionalEffectType.sparkles,
      darkBackground: Color(0xFF171204),
      lightBackground: Color(0xFFFFFDF2),
    ),
    ListTheme(
      id: 'comedy',
      displayName: 'Comedy',
      keywords: <String>['comedy', 'funny', 'humour', 'humor'],
      primary: Color(0xFFFFD54F),
      secondary: Color(0xFFFF7043),
      tertiary: Color(0xFF66BB6A),
      effectType: OccasionalEffectType.confetti,
      darkBackground: Color(0xFF191408),
      lightBackground: Color(0xFFFFFBEB),
    ),
    ListTheme(
      id: 'action',
      displayName: 'Action',
      keywords: <String>['action'],
      primary: Color(0xFFFF3D00),
      secondary: Color(0xFFFFC400),
      tertiary: Color(0xFFD50000),
      effectType: OccasionalEffectType.fireworks,
      darkBackground: Color(0xFF1A0D08),
      lightBackground: Color(0xFFFFF6F0),
    ),
    ListTheme(
      id: 'romance',
      displayName: 'Romance',
      keywords: <String>['romance', 'romantic', 'love', 'valentine'],
      primary: Color(0xFFD81B60),
      secondary: Color(0xFFAD1457),
      tertiary: Color(0xFFF48FB1),
      effectType: OccasionalEffectType.hearts,
      darkBackground: Color(0xFF1B0B12),
      lightBackground: Color(0xFFFFF7FA),
    ),
    ListTheme(
      id: 'sci-fi',
      displayName: 'Sci-Fi',
      keywords: <String>['sci-fi', 'scifi', 'science fiction', 'cyberpunk'],
      primary: Color(0xFF00B0FF),
      secondary: Color(0xFF7C4DFF),
      tertiary: Color(0xFF00E5FF),
      effectType: OccasionalEffectType.stars,
      darkBackground: Color(0xFF08131C),
      lightBackground: Color(0xFFF0F9FF),
    ),
    ListTheme(
      id: 'thriller',
      displayName: 'Thriller',
      keywords: <String>['thriller', 'suspense', 'mystery'],
      primary: Color(0xFF90A4AE),
      secondary: Color(0xFF37474F),
      tertiary: Color(0xFF00BCD4),
      effectType: OccasionalEffectType.sparkles,
      darkBackground: Color(0xFF0D1214),
      lightBackground: Color(0xFFF2F5F6),
    ),
    ListTheme(
      id: 'animation',
      displayName: 'Animation',
      keywords: <String>['animation', 'animated', 'anime', 'pixar', 'disney'],
      primary: Color(0xFF7E57C2),
      secondary: Color(0xFF26A69A),
      tertiary: Color(0xFFFFCA28),
      effectType: OccasionalEffectType.confetti,
      darkBackground: Color(0xFF15101C),
      lightBackground: Color(0xFFFFFBFF),
    ),
    ListTheme(
      id: 'crime',
      displayName: 'Crime',
      keywords: <String>['crime', 'gangster', 'mafia', 'heist'],
      primary: Color(0xFFB71C1C),
      secondary: Color(0xFF616161),
      tertiary: Color(0xFFD4AF37),
      effectType: OccasionalEffectType.sparkles,
      darkBackground: Color(0xFF120B0B),
      lightBackground: Color(0xFFFFF7F7),
    ),
    ListTheme(
      id: 'fantasy',
      displayName: 'Fantasy',
      keywords: <String>['fantasy', 'magic', 'wizard', 'dragon'],
      primary: Color(0xFF7B1FA2),
      secondary: Color(0xFF00BCD4),
      tertiary: Color(0xFFFFD54F),
      effectType: OccasionalEffectType.stars,
      darkBackground: Color(0xFF120A1C),
      lightBackground: Color(0xFFFBF5FF),
    ),
    ListTheme(
      id: 'superhero',
      displayName: 'Superhero',
      keywords: <String>['superhero', 'super hero'],
      primary: Color(0xFF1565C0),
      secondary: Color(0xFFD32F2F),
      tertiary: Color(0xFFFFD600),
      effectType: OccasionalEffectType.fireworks,
      darkBackground: Color(0xFF0A1220),
      lightBackground: Color(0xFFF0F6FF),
    ),
  ];
}
