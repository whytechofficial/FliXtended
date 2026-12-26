import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../catalog/media_item.dart';
import '../controllers/release_reminder_database_controller.dart';
import '../mobile/playback.dart';

/// Device-local release-day notification scheduler.
///
/// Uses `flutter_local_notifications` ^18.0.1 with **inexact** scheduling
/// (`AndroidScheduleMode.inexactAllowWhileIdle`) — never requests
/// `SCHEDULE_EXACT_ALARM`. No server, no FCM, no account required.
class ReleaseReminderService extends ChangeNotifier {
  ReleaseReminderService._();

  static final ReleaseReminderService instance = ReleaseReminderService._();

  static const _channelId = 'release_reminders';
  static const _channelName = 'Release reminders';
  static const _channelDescription =
      'Device-local alerts at 09:00 on release day for upcoming titles';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  final ReleaseReminderDatabaseController _db =
      ReleaseReminderDatabaseController.instance;

  bool _initialized = false;
  bool _deniedThisSession = false;
  Set<String> _scheduledKeys = <String>{};
  GlobalKey<NavigatorState>? _navigatorKey;

  /// Pure helper: parses a YYYY-MM-DD date string and returns 09:00 local time
  /// if it is in the future relative to [now], or `null` otherwise.
  static DateTime? computeReleaseNotificationTime(
    String? releaseDate, {
    DateTime? now,
  }) {
    if (releaseDate == null || releaseDate.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(releaseDate.trim());
    if (parsed == null) return null;
    final target = DateTime(parsed.year, parsed.month, parsed.day, 9, 0);
    final reference = now ?? DateTime.now();
    if (!target.isAfter(reference)) return null;
    return target;
  }

  /// Deterministic mediaType key for an individual series episode reminder.
  static String episodeMediaType(int seasonNumber, int episodeNumber) =>
      'tv_s${seasonNumber}_e$episodeNumber';

  /// Stable deterministic notification ID derived from `(mediaType, tmdbId)`.
  static int notificationIdFor(String mediaType, int tmdbId) {
    if (mediaType.startsWith('tv_s')) {
      final match = RegExp(r'^tv_s(\d+)_e(\d+)$').firstMatch(mediaType);
      final s = int.tryParse(match?.group(1) ?? '') ?? 0;
      final e = int.tryParse(match?.group(2) ?? '') ?? 0;
      final raw = ((tmdbId * 10000) + (s * 100) + e) & 0x01FFFFFF;
      return 30000000 + raw;
    }
    final base = mediaType == 'tv' ? 20000000 : 10000000;
    return base + (tmdbId & 0x00FFFFFF);
  }

  bool isScheduled(String mediaType, int tmdbId) =>
      _scheduledKeys.contains('$mediaType:$tmdbId');

  @visibleForTesting
  void setScheduledForTest(String mediaType, int tmdbId, bool scheduled) {
    final key = '$mediaType:$tmdbId';
    final next = Set<String>.of(_scheduledKeys);
    if (scheduled) {
      next.add(key);
    } else {
      next.remove(key);
    }
    _scheduledKeys = next;
    notifyListeners();
  }

  bool get permissionDeniedThisSession => _deniedThisSession;

  /// Initializes the local notifications plugin and re-schedules any future
  /// reminders stored in the DB (pruning past ones). Safe on app start.
  Future<void> initialize({GlobalKey<NavigatorState>? navigatorKey}) async {
    _navigatorKey = navigatorKey ?? _navigatorKey;
    if (_initialized) return;
    _initialized = true;
    try {
      tz_data.initializeTimeZones();
      const androidInit =
          AndroidInitializationSettings('@drawable/ic_notification');
      const initSettings = InitializationSettings(android: androidInit);
      await _plugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: _onNotificationTap,
      );
      await _rescheduleStored();
    } catch (error) {
      debugPrint('ReleaseReminderService: init failed ($error)');
    }
  }

  Future<void> _rescheduleStored() async {
    try {
      final all = await _db.getAll();
      final now = DateTime.now();
      final active = <String>{};
      for (final reminder in all) {
        final fireAt =
            computeReleaseNotificationTime(reminder.releaseDate, now: now);
        if (fireAt == null) {
          await _db.delete(reminder.mediaType, reminder.tmdbId);
          await _plugin.cancel(reminder.notificationId);
          continue;
        }
        active.add(reminder.key);
        await _schedulePlugin(reminder, fireAt);
      }
      _scheduledKeys = active;
      notifyListeners();
    } catch (error) {
      debugPrint('ReleaseReminderService: reschedule failed ($error)');
    }
  }

  Future<void> _schedulePlugin(
    ReleaseReminder reminder,
    DateTime fireAtLocal,
  ) async {
    final scheduled = tz.TZDateTime.from(fireAtLocal, tz.local);
    final payload = jsonEncode({
      'tmdbId': reminder.tmdbId,
      'mediaType': reminder.mediaType,
      'title': reminder.title,
      'releaseDate': reminder.releaseDate,
    });
    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDescription,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    );
    await _plugin.zonedSchedule(
      reminder.notificationId,
      'Release reminder',
      '🎬 ${reminder.title} is out today — watch it on FliXtended',
      scheduled,
      const NotificationDetails(android: androidDetails),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.wallClockTime,
      payload: payload,
    );
  }

  void _onNotificationTap(NotificationResponse response) {
    final raw = response.payload;
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final tmdbId = (map['tmdbId'] as num?)?.toInt();
      final mediaType = map['mediaType']?.toString() ?? 'movie';
      final title = map['title']?.toString() ?? '';
      final releaseDate = map['releaseDate']?.toString();
      if (tmdbId == null || tmdbId <= 0) return;
      final ctx = _navigatorKey?.currentContext;
      if (ctx == null) return;
      final item = MediaItem(
        kind: mediaType.startsWith('tv') ? MediaKind.series : MediaKind.movie,
        id: tmdbId,
        title: title,
        overview: '',
        posterPath: null,
        backdropPath: null,
        rating: null,
        releaseDate: releaseDate,
      );
      MobilePlayback.openDetails(ctx, item);
    } catch (error) {
      debugPrint('ReleaseReminderService: failed to open payload ($error)');
    }
  }

  /// Toggles a release-day reminder for [item] at [releaseDate].
  /// Returns `true` if now scheduled, `false` if cancelled/declined.
  Future<bool> toggleReminder(
    BuildContext context, {
    required int tmdbId,
    required String mediaType,
    required String title,
    required String releaseDate,
  }) async {
    await initialize();
    final key = '$mediaType:$tmdbId';
    if (_scheduledKeys.contains(key)) {
      await cancelReminder(mediaType: mediaType, tmdbId: tmdbId);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Reminder cancelled for $title')),
        );
      }
      return false;
    }

    final fireAt = computeReleaseNotificationTime(releaseDate);
    if (fireAt == null) return false;

    final status = await Permission.notification.status;
    if (!status.isGranted) {
      if (_deniedThisSession) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content: Text(
                'Notifications are turned off. Enable them in system settings for release reminders.',
              ),
            ),
          );
        }
        return false;
      }
      // Show a one-line rationale before requesting POST_NOTIFICATIONS.
      if (context.mounted) {
        final proceed = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Release reminders'),
                content: const Text(
                  'Allow notifications so FliXtended can alert you on this device on release day.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Not now'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Allow'),
                  ),
                ],
              ),
            ) ??
            false;
        if (!proceed) {
          _deniedThisSession = true;
          return false;
        }
      }
      final requested = await Permission.notification.request();
      if (!requested.isGranted) {
        _deniedThisSession = true;
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content: Text('Notification permission denied — no reminders set.'),
            ),
          );
        }
        return false;
      }
    }

    final reminder = ReleaseReminder(
      tmdbId: tmdbId,
      mediaType: mediaType,
      title: title,
      releaseDate: releaseDate,
      notificationId: notificationIdFor(mediaType, tmdbId),
    );
    await _db.upsert(reminder);
    await _schedulePlugin(reminder, fireAt);
    _scheduledKeys = {..._scheduledKeys, key};
    notifyListeners();
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Reminder set for $releaseDate at 09:00 (device-local)',
          ),
        ),
      );
    }
    return true;
  }

  Future<void> cancelReminder({
    required String mediaType,
    required int tmdbId,
  }) async {
    final id = notificationIdFor(mediaType, tmdbId);
    await _db.delete(mediaType, tmdbId);
    try {
      await _plugin.cancel(id);
    } catch (_) {}
    _scheduledKeys = Set<String>.of(_scheduledKeys)
      ..remove('$mediaType:$tmdbId');
    notifyListeners();
  }
}
