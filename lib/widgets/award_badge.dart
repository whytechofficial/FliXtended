import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../services/awards_service.dart';

/// Gold `#D89838` on charcoal `#111315` pill badge shown on award-winning
/// posters in the corner opposite existing recency/quality badges.
///
/// Renders nothing (zero layout shift) when [body] is null.
class AwardMedalBadge extends StatelessWidget {
  const AwardMedalBadge({required this.body, super.key});

  final AwardBody body;

  static const gold = Color(0xFFD89838);
  static const charcoal = Color(0xFF111315);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: charcoal.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: gold.withValues(alpha: 0.85), width: 0.8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              PhosphorIcons.medal(PhosphorIconsStyle.fill),
              size: 10,
              color: gold,
            ),
            const SizedBox(width: 2.5),
            Text(
              body.shortLabel,
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(
                color: gold,
                fontFamily: 'FigtreeBold',
                fontSize: 9.5,
                height: 1.1,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Detail-page award chips listing each win (`"Oscar — Best Picture (2024)"`
/// and Indian wins `"National Film Award · Best Feature Film"`).
/// Tapping a chip is a no-op in v1.
class AwardChipsRow extends StatelessWidget {
  const AwardChipsRow({
    required this.entries,
    this.indianEntries = const <IndianAwardEntry>[],
    super.key,
  });

  final List<AwardEntry> entries;
  final List<IndianAwardEntry> indianEntries;

  Widget _chip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: AwardMedalBadge.charcoal,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: AwardMedalBadge.gold.withValues(alpha: 0.8),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              PhosphorIcons.trophy(PhosphorIconsStyle.fill),
              size: 12,
              color: AwardMedalBadge.gold,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AwardMedalBadge.gold,
                  fontFamily: 'FigtreeSB',
                  fontSize: 11.5,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty && indianEntries.isEmpty) {
      return const SizedBox.shrink();
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final entry in entries) _chip(entry.formattedChip),
        for (final entry in indianEntries) _chip(entry.formattedChip),
      ],
    );
  }
}
