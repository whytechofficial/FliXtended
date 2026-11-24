import 'package:flutter/material.dart';

import 'occasional_theme.dart';

/// Per-list theming for the list detail screen (beta90 item 20).
///
/// A list's title is matched — case-insensitively, by keyword — to one of
/// these themes, and the detail screen alone takes that theme's colours
/// (background tint + accent) and its full effects overlay
/// ([OccasionalEffectOverlay] with the theme's [OccasionalEffectType], the
/// same overlay the seasonal Christmas/Diwali effects use). The rest of
/// the app stays on the default charcoal+gold.
///
/// Generic titles ("my favorites", "my favourites", "watch later") match
/// no keyword and get no theme: [detect] returns null and the detail
/// screen is exactly as before. The cover sheet (beta90 item 19b) reuses
/// [detect] for its themed-cover option.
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
  });

  final String id;

  /// Shown as the detail screen's kicker above the list name, and as the
  /// themed-cover caption in the cover sheet.
  final String displayName;

  /// Lowercase substrings matched against the lowercased list title.
  final List<String> keywords;

  final Color primary;
  final Color secondary;
  final Color tertiary;

  /// The full-screen effect for this theme (sparkles, bats, stars…).
  final OccasionalEffectType effectType;

  /// The detail screen's background tint in each brightness.
  final Color darkBackground;
  final Color lightBackground;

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

  /// The first theme whose keyword appears in [title] (case-insensitive),
  /// or null when nothing matches. Franchise themes are checked before
  /// the generic genre ones, so "Marvel Horror Movies" reads as Marvel
  /// and "Disney Animation" reads as animation, not as a franchise.
  static ListTheme? detect(String title) {
    final lower = title.toLowerCase();
    for (final theme in _themes) {
      for (final keyword in theme.keywords) {
        if (lower.contains(keyword)) return theme;
      }
    }
    return null;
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
      keywords: <String>['superhero', 'super hero', 'dc comics', 'batman', 'superman'],
      primary: Color(0xFF1565C0),
      secondary: Color(0xFFD32F2F),
      tertiary: Color(0xFFFFD600),
      effectType: OccasionalEffectType.fireworks,
      darkBackground: Color(0xFF0A1220),
      lightBackground: Color(0xFFF0F6FF),
    ),
  ];
}
