import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../mobile/widgets/details_parts.dart' show DetailsCircleAction;
import '../services/release_reminder_service.dart';
import 'award_badge.dart' show AwardMedalBadge;

/// Action-row bell icon button for unreleased titles (Beta 158, Fix 4).
/// Matches the exact circle size/style of [DetailsCircleAction] (+ / list /
/// trailer / share). Disappears completely when the title is already released.
class NotifyMeIconButton extends StatelessWidget {
  const NotifyMeIconButton({
    required this.tmdbId,
    required this.mediaType,
    required this.title,
    required this.releaseDate,
    this.leadingGap = 0,
    super.key,
  });

  final int tmdbId;
  final String mediaType; // 'movie' | 'tv'
  final String title;
  final String releaseDate;

  /// Optional horizontal spacer inserted ONLY when the bell is visible, so
  /// released titles leave zero gap in the action row.
  final double leadingGap;

  @override
  Widget build(BuildContext context) {
    final fireAt =
        ReleaseReminderService.computeReleaseNotificationTime(releaseDate);
    if (fireAt == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: ReleaseReminderService.instance,
      builder: (context, _) {
        final scheduled =
            ReleaseReminderService.instance.isScheduled(mediaType, tmdbId);
        final button = DetailsCircleAction(
          icon: scheduled
              ? PhosphorIcons.bellRinging(PhosphorIconsStyle.fill)
              : PhosphorIcons.bell(),
          tooltip: scheduled
              ? 'Reminder set for $releaseDate'
              : 'Notify me on $releaseDate',
          active: scheduled,
          onPressed: () => ReleaseReminderService.instance.toggleReminder(
            context,
            tmdbId: tmdbId,
            mediaType: mediaType,
            title: title,
            releaseDate: releaseDate,
          ),
        );
        if (leadingGap <= 0) return button;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(width: leadingGap),
            button,
          ],
        );
      },
    );
  }
}

/// "Notify me" button shown on detail pages for titles with a future release
/// date (movie release_date / TV first_air_date / next episode air date).
/// Device-local only; no server, no account.
class NotifyMeButton extends StatelessWidget {
  const NotifyMeButton({
    required this.tmdbId,
    required this.mediaType,
    required this.title,
    required this.releaseDate,
    super.key,
  });

  final int tmdbId;
  final String mediaType; // 'movie' | 'tv'
  final String title;
  final String releaseDate;

  @override
  Widget build(BuildContext context) {
    final fireAt =
        ReleaseReminderService.computeReleaseNotificationTime(releaseDate);
    if (fireAt == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: ReleaseReminderService.instance,
      builder: (context, _) {
        final scheduled =
            ReleaseReminderService.instance.isScheduled(mediaType, tmdbId);
        return Tooltip(
          message: 'Device-local alert at 09:00 on $releaseDate',
          child: OutlinedButton.icon(
            onPressed: () => ReleaseReminderService.instance.toggleReminder(
              context,
              tmdbId: tmdbId,
              mediaType: mediaType,
              title: title,
              releaseDate: releaseDate,
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: scheduled ? AwardMedalBadge.gold : null,
              side: BorderSide(
                color: scheduled
                    ? AwardMedalBadge.gold
                    : Theme.of(context).colorScheme.outlineVariant,
              ),
              shape: const StadiumBorder(),
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: Icon(
              scheduled
                  ? PhosphorIcons.bellRinging(PhosphorIconsStyle.fill)
                  : PhosphorIcons.bell(),
              size: 16,
            ),
            label: Text(
              scheduled ? 'Reminder set' : 'Notify me',
              maxLines: 1,
              softWrap: false,
            ),
          ),
        );
      },
    );
  }
}
