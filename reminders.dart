import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'db.dart';

/// Meeting reminders, scheduled on this phone:
///   - the day before, at the same time as the meeting
///   - 1 hour before the meeting
///
/// They are rescheduled every time the meeting list changes, so a new or
/// moved meeting is picked up as soon as the app has been opened once.
/// No server is needed (works on Firebase's free plan).
class Reminders {
  Reminders._();
  static final Reminders instance = Reminders._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool enabled = true;
  String _lastKey = '';
  List<Meeting> _meetings = const [];
  bool _asked = false;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'meeting_reminders',
      'Meeting reminders',
      channelDescription: 'Reminders before RC meetings',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  Future<void> init() async {
    if (_ready) return;
    try {
      tzdata.initializeTimeZones();
      // The college is in India; meetings are entered in Indian time.
      tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_rc') // white bell, res/drawable/ic_stat_rc.xml,
        ),
      );
      _ready = true;
    } catch (e) {
      debugPrint('Reminders init failed: $e');
    }
  }

  /// Asks for permission to show notifications (Android 13 and newer).
  Future<void> askPermission() async {
    await init();
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } catch (_) {}
  }

  /// Replaces all scheduled reminders with ones for the upcoming meetings.
  Future<void> sync(List<Meeting> meetings) async {
    _meetings = meetings;
    await init();
    if (!_ready) return;
    final now = DateTime.now();
    final upcoming = meetings.where((m) => m.start.isAfter(now)).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final next = enabled ? upcoming.take(20).toList() : <Meeting>[];

    // Skip the work if nothing relevant changed since last time.
    final key = next.map((m) => '${m.id}|${m.title}|${m.venue}|${m.start.millisecondsSinceEpoch}').join(';');
    if (key == _lastKey) return;
    _lastKey = key;

    try {
      await _plugin.cancelAll();
      final time = DateFormat('h:mm a');
      final day = DateFormat('EEE d MMM, h:mm a');
      var id = 1;
      for (final m in next) {
        final where = m.venue.isEmpty ? '' : ' at ${m.venue}';
        final dayBefore = m.start.subtract(const Duration(days: 1));
        final hourBefore = m.start.subtract(const Duration(hours: 1));
        if (dayBefore.isAfter(now)) {
          await _schedule(id, dayBefore, 'Tomorrow: ${m.title}', '${day.format(m.start)}$where');
        }
        id++;
        if (hourBefore.isAfter(now)) {
          await _schedule(id, hourBefore, 'In 1 hour: ${m.title}', 'Starts at ${time.format(m.start)}$where');
        }
        id++;
      }
    } catch (e) {
      debugPrint('Scheduling reminders failed: $e');
    }
  }

  Future<void> _schedule(int id, DateTime when, String title, String body) => _plugin.zonedSchedule(
        id: id,
        scheduledDate: tz.TZDateTime.from(when, tz.local),
        notificationDetails: _details,
        // Inexact: may arrive a few minutes late, but needs no special permission.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: body,
      );

  /// Turns reminders on or off for this user (saved in their profile).
  Future<void> setEnabled(bool on) async {
    if (on && !_asked) {
      _asked = true;
      await askPermission();
    }
    if (on == enabled && _lastKey.isNotEmpty) return;
    enabled = on;
    _lastKey = '-';
    await sync(_meetings);
  }
}
