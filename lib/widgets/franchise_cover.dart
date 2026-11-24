import 'package:flutter/material.dart';

import '../models/list_theme.dart';
import 'list_theme_symbols.dart';

/// A franchise cover (beta91 item 7): a black thumbnail with the
/// franchise's own mark inside it — its hero symbol drawn with
/// [ListSymbolIcon] over plain lettering of its short label ("MCU",
/// "DC", "STAR WARS"). No logo image files, no trademarked assets:
/// the mark is a simple original shape plus text, exactly as Aadil
/// described ("a black thumbnail with the Marvel logo inside it, or
/// one that says 'MCU'").
///
/// The cover is picked in the Suggested covers row when the franchise
/// is in the list name or most of the list's titles are that
/// franchise's movies ([ListTheme.detectFranchiseForCover]); the theme
/// id is stored as the cover value, so the cover survives a rename.
class FranchiseCoverArt extends StatelessWidget {
  const FranchiseCoverArt({required this.theme, super.key});

  final ListTheme theme;

  @override
  Widget build(BuildContext context) {
    final hero = heroSymbolForTheme(theme.id);
    final saberColor = hero.kind == ListSymbolKind.lightsaber
        ? lightsaberColors.first
        : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF0B0B0B),
        border: Border.all(
          color: theme.primary.withValues(alpha: .65),
          width: 1.5,
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListSymbolIcon(
              symbol: hero,
              color: theme.primary,
              saberColor: saberColor,
              size: 64,
            ),
            const SizedBox(height: 12),
            Text(
              theme.franchiseLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w900,
                letterSpacing: 2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
