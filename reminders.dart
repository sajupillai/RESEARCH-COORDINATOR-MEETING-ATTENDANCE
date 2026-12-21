import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'db.dart';
import 'session.dart';

/// Meeting and funding-deadline reminders, scheduled on this phone:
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
  List<FundingCall> _calls = const [];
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
    if (_ready || kIsWeb) return; // the browser version uses only the 🔔 list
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
    if (kIsWeb) return;
    await init();
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } catch (_) {}
  }

  /// Called when the meeting list changes.
  Future<void> sync(List<Meeting> meetings) {
    _meetings = meetings;
    return _resync();
  }

  /// Called when the funding-call list changes.
  Future<void> syncCalls(List<FundingCall> calls) {
    _calls = calls;
    return _resync();
  }

  /// Replaces all scheduled reminders: upcoming meetings and funding deadlines.
  Future<void> _resync() async {
    await init();
    if (!_ready) return;
    final now = DateTime.now();
    final upcoming = _meetings.where((m) => m.start.isAfter(now)).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final next = enabled ? upcoming.take(20).toList() : <Meeting>[];
    final uid = Session.instance.current?.uid ?? '';
    final calls = enabled
        ? _calls.where((c) => c.deadline != null && c.deadline!.isAfter(now)).take(30).toList()
        : <FundingCall>[];

    // My open action items with a due date still ahead.
    final myCode = Session.instance.current?.facultyCode ?? '';
    final actions = <(Meeting, MinutesItem)>[
      if (enabled && myCode.isNotEmpty)
        for (final m in _meetings)
          for (final it in m.minutesDoc?.items ?? const <MinutesItem>[])
            if (it.actionCode == myCode && !it.done && it.due != null && !it.due!.isBefore(DateTime(now.year, now.month, now.day)))
              (m, it),
    ];

    // Skip the work if nothing relevant changed since last time.
    final key = [
      ...actions.take(40).map((a) => 'a${a.$1.id}|${a.$2.title}|${a.$2.due!.millisecondsSinceEpoch}'),
      ...next.map((m) => 'm${m.id}|${m.title}|${m.venue}|${m.start.millisecondsSinceEpoch}'),
      ...calls.map((c) => 'c${c.id}|${c.title}|${c.deadline!.millisecondsSinceEpoch}|${c.applying.containsKey(uid)}'),
    ].join(';');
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

      // Funding deadlines: 7 days before for everyone; 1 day before and on the
      // morning of the deadline for people applying (and coordinators).
      final isCoord = Session.instance.current?.isCoordinator ?? false;
      final date = DateFormat('EEE d MMM, h:mm a');
      id = 1000;
      for (final c in calls) {
        final close = isCoord || c.applying.containsKey(uid);
        final name = c.agency.isEmpty ? c.title : '${c.agency}: ${c.title}';
        DateTime at9(DateTime d) => DateTime(d.year, d.month, d.day, 9);
        final dl = c.deadline!;
        final week = at9(dl.subtract(const Duration(days: 7)));
        final dayB = at9(dl.subtract(const Duration(days: 1)));
        final same = at9(dl);
        if (week.isAfter(now)) {
          await _schedule(id, week, 'Funding deadline in 7 days', '$name\nCloses ${date.format(dl)}');
        }
        id++;
        if (close && dayB.isAfter(now)) {
          await _schedule(id, dayB, 'Funding deadline tomorrow', '$name\nCloses ${date.format(dl)}');
        }
        id++;
        if (close && same.isAfter(now) && same.isBefore(dl)) {
          await _schedule(id, same, 'Funding deadline today', '$name\nCloses at ${time.format(dl)}');
        }
        id++;
      }

      // Action items: 2 days before and on the due date, at 9 am.
      id = 3000;
      final dm = DateFormat('EEE d MMM');
      for (final (m, it) in actions.take(40)) {
        final due = it.due!;
        final twoDays = DateTime(due.year, due.month, due.day - 2, 9);
        final onDay = DateTime(due.year, due.month, due.day, 9);
        if (twoDays.isAfter(now)) {
          await _schedule(id, twoDays, 'Action due in 2 days', '${it.title}\nDue ${dm.format(due)} • ${m.title}');
        }
        id++;
        if (onDay.isAfter(now)) {
          await _schedule(id, onDay, 'Action due today', '${it.title}\n${m.title}');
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
    await _resync();
  }
}
