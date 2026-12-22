import 'package:flixquest/services/release_reminder_service.dart';
import 'package:flixquest/widgets/notify_me_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('computes 09:00 local time for future dates and null for past', () {
    final now = DateTime(2026, 12, 21, 10, 0);
    final future = ReleaseReminderService.computeReleaseNotificationTime(
      '2026-12-25',
      now: now,
    );
    expect(future, DateTime(2026, 12, 25, 9, 0));

    // Same day after 09:00 is past.
    expect(
      ReleaseReminderService.computeReleaseNotificationTime(
        '2026-12-21',
        now: now,
      ),
      isNull,
    );
    expect(
      ReleaseReminderService.computeReleaseNotificationTime(
        '2025-01-01',
        now: now,
      ),
      isNull,
    );
    expect(
      ReleaseReminderService.computeReleaseNotificationTime('', now: now),
      isNull,
    );
  });

  test('notification IDs are deterministic and separated by media type', () {
    final m1 = ReleaseReminderService.notificationIdFor('movie', 872585);
    final m2 = ReleaseReminderService.notificationIdFor('movie', 872585);
    final t1 = ReleaseReminderService.notificationIdFor('tv', 872585);
    expect(m1, m2);
    expect(m1, isNot(t1));
  });

  testWidgets('NotifyMeIconButton renders bell only for unreleased titles', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              NotifyMeIconButton(
                tmdbId: 1,
                mediaType: 'movie',
                title: 'Released',
                releaseDate: '2020-01-01',
              ),
              NotifyMeIconButton(
                tmdbId: 2,
                mediaType: 'movie',
                title: 'Upcoming',
                releaseDate: '2030-05-01',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byTooltip('Notify me on 2030-05-01'), findsOneWidget);
    expect(find.byTooltip('Notify me on 2020-01-01'), findsNothing);
  });
}
