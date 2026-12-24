import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import 'db.dart';
import 'qr_parser.dart';
import 'research_profile.dart';
import 'session.dart';

enum NoticeKind { upcoming, minutes, action, absent, lowAttendance, newMeeting, fundingNew, fundingDeadline, profile, host }

/// One item in the 🔔 notifications list.
class Notice {
  final NoticeKind kind;
  final String title;
  final String body;
  final DateTime time; // used for "new" (unread) and for sorting
  final String? meetingId;
  final String? facultyCode;
  final String? callId;

  const Notice(this.kind, this.title, this.body, this.time, {this.meetingId, this.facultyCode, this.callId});
}

/// Builds the notifications list from the meetings and the user's own
/// attendance. Nothing extra is stored except when the user last opened it.
class NoticeCenter {
  NoticeCenter._();
  static final NoticeCenter instance = NoticeCenter._();

  final ValueNotifier<List<Notice>> notices = ValueNotifier(const []);
  List<Meeting> _meetings = const [];
  List<FundingCall> _calls = const [];
  bool _busy = false;
  bool _again = false;
  ResearchProfile? _profile;

  /// Called whenever the meeting list changes.
  Future<void> update(List<Meeting> meetings) async {
    _meetings = meetings;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        notices.value = await _build(_meetings);
      } while (_again);
    } catch (e) {
      debugPrint('Notices failed: $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> refresh() => update(_meetings);

  /// Called whenever the funding-call list changes.
  Future<void> updateCalls(List<FundingCall> calls) {
    _calls = calls;
    return update(_meetings);
  }

  int unreadCount(int seenMs) => notices.value.where((n) => n.time.millisecondsSinceEpoch > seenMs).length;

  Future<List<Notice>> _build(List<Meeting> meetings) async {
    final now = DateTime.now();
    final user = Session.instance.current;
    final day = DateFormat('EEE d MMM, h:mm a');
    final out = <Notice>[];

    for (final m in meetings) {
      final where = m.venue.isEmpty ? '' : ' • ${m.venue}';
      final created = m.createdMs > 0 ? DateTime.fromMillisecondsSinceEpoch(m.createdMs) : null;
      final untilStart = m.start.difference(now);

      // Coming up in the next 7 days.
      if (!untilStart.isNegative && untilStart <= const Duration(days: 7)) {
        final when = untilStart.inHours < 24 && m.start.day == now.day
            ? 'Today'
            : (untilStart.inHours < 48 ? 'Soon' : 'This week');
        final t = created != null && created.isAfter(m.start.subtract(const Duration(days: 7)))
            ? created
            : m.start.subtract(const Duration(days: 7));
        out.add(Notice(NoticeKind.upcoming, '$when: ${m.title}', '${day.format(m.start)}$where', t,
            meetingId: m.id));
      } else if (!untilStart.isNegative && created != null && now.difference(created).inDays <= 14) {
        // Newly scheduled, further ahead.
        out.add(Notice(NoticeKind.newMeeting, 'New meeting: ${m.title}', '${day.format(m.start)}$where', created,
            meetingId: m.id));
      }

      // You were made the host (last 14 days).
      if (user != null && m.hostUid == user.uid && m.hostHistory.isNotEmpty) {
        final h = m.hostHistory.last;
        if (h.toUid == user.uid && h.byName != user.name && now.difference(h.time).inDays <= 14) {
          out.add(Notice(NoticeKind.host, 'You are now the host: ${m.title}',
              '${h.byName} handed it over${h.reason.isNotEmpty ? ' · ${h.reason}' : ''}', h.time,
              meetingId: m.id));
        }
      }

      // Minutes added in the last 30 days.
      if (m.minutes.isNotEmpty && m.start.isBefore(now) && now.difference(m.start).inDays <= 30) {
        final t = m.updatedMs > 0 ? DateTime.fromMillisecondsSinceEpoch(m.updatedMs) : m.start;
        final draftForMe = m.autoMinutes &&
            m.hostUid == user?.uid &&
            (m.minutesDoc?.items.every((i) => i.decision.isEmpty && i.discussion.isEmpty) ?? false);
        out.add(Notice(
            NoticeKind.minutes,
            draftForMe ? 'Minutes draft ready: ${m.title}' : 'Minutes available: ${m.title}',
            draftForMe ? 'Made from the agenda and attendance. Open the meeting → Edit minutes to add decisions.' : 'Meeting of ${day.format(m.start)}',
            t,
            meetingId: m.id));
      }

      // Action items from the minutes that name me (until 7 days after the due date).
      final myCode = user?.facultyCode ?? '';
      final mm = m.minutesDoc;
      if (mm != null && myCode.isNotEmpty) {
        final dd = DateFormat('d MMM');
        for (final it in mm.items.where((i) => i.actionCode == myCode)) {
          if (it.done) continue;
          if (it.due != null && now.difference(it.due!).inDays > 7) continue;
          final t = mm.preparedAt ?? (m.updatedMs > 0 ? DateTime.fromMillisecondsSinceEpoch(m.updatedMs) : m.start);
          final overdue = it.due != null && it.due!.isBefore(now);
          out.add(Notice(
              NoticeKind.action,
              overdue ? 'Action overdue: ${it.title}' : 'Action for you: ${it.title}',
              '${it.decision.isEmpty ? m.title : it.decision}${it.due == null ? '' : '\nDue ${dd.format(it.due!)}'}',
              t.isAfter(now) ? now : t,
              meetingId: m.id));
        }
      }
    }

    // Host: actions in my meetings that are past their due date (last 14 days).
    for (final m in meetings) {
      if (m.hostUid != user?.uid) continue;
      final mm = m.minutesDoc;
      if (mm == null) continue;
      final dd = DateFormat('d MMM');
      for (final it in mm.items) {
        if (!it.hasAction || it.done || it.due == null) continue;
        final end = DateTime(it.due!.year, it.due!.month, it.due!.day, 23, 59);
        if (!end.isBefore(now) || now.difference(end).inDays > 14) continue;
        if (it.actionCode.isNotEmpty && it.actionCode == user?.facultyCode) continue; // already listed above
        out.add(Notice(NoticeKind.action, 'Overdue: ${it.title}', '${it.actionName} • was due ${dd.format(it.due!)}\n${m.title}',
            end.add(const Duration(minutes: 1)),
            meetingId: m.id));
      }
    }

    // Funding calls: new ones (last 14 days) and deadlines within 14 days.
    final uid = user?.uid ?? '';
    final dl = DateFormat('EEE d MMM, h:mm a');
    for (final c in _calls) {
      if (!c.isOpen || c.deadline == null) continue;
      final dlt = c.deadline!;
      final name = c.agency.isEmpty ? c.title : '${c.agency}: ${c.title}';
      final created = c.createdMs > 0 ? DateTime.fromMillisecondsSinceEpoch(c.createdMs) : null;
      final left = c.daysLeft!;
      if (left <= 14) {
        final when = left == 0 ? 'today' : (left == 1 ? 'tomorrow' : 'in $left days');
        final mine = c.applying.containsKey(uid) ? ' (you are applying)' : '';
        // "New" when it enters the last 14, 7 and 1 days.
        final step = left <= 1 ? 1 : (left <= 7 ? 7 : 14);
        final t = DateTime(dlt.year, dlt.month, dlt.day).subtract(Duration(days: step));
        out.add(Notice(NoticeKind.fundingDeadline, 'Funding deadline $when$mine', '$name\nCloses ${dl.format(dlt)}',
            created != null && !c.imported && created.isAfter(t) ? created : t,
            callId: c.id));
      } else if (created != null && !c.imported && now.difference(created).inDays <= 14) {
        out.add(Notice(NoticeKind.fundingNew, 'New funding call', '$name\nCloses ${dl.format(dlt)}', created,
            callId: c.id));
      }
    }

    // The user's own absences (last 30 days) and attendance %.
    final code = normalizeCode(user?.facultyCode ?? '');
    if (code.isNotEmpty) {
      final history = await AppDb.instance.historyFor(code);
      final held = history.where((r) => r.meeting.start.isBefore(now)).toList();
      for (final r in held) {
        if (r.entry == null && now.difference(r.meeting.start).inDays <= 30) {
          out.add(Notice(NoticeKind.absent, 'You were marked absent', '${r.meeting.title} • ${day.format(r.meeting.start)}',
              r.meeting.start.add(const Duration(hours: 2)),
              meetingId: r.meeting.id));
        }
      }
      if (held.length >= 3) {
        final attended = held.where((r) => r.entry != null).length;
        final pct = attended * 100 / held.length;
        if (pct < 75) {
          out.add(Notice(
            NoticeKind.lowAttendance,
            'Your attendance is ${pct.toStringAsFixed(0)}%',
            'Below 75%: $attended of ${held.length} meetings attended.',
            held.first.meeting.start.add(const Duration(hours: 2)),
            facultyCode: code,
          ));
        }
      }
    }

    // Research profile not updated for 6 months (checked once per app start).
    if (user != null) {
      try {
        _profile ??= await ResearchDb.instance.load(user.uid) ?? ResearchProfile(ownerUid: user.uid, ownerName: user.name);
        final p = _profile!;
        if (!p.isEmpty && p.isStale(now)) {
          final since = p.updated ?? now.subtract(const Duration(days: 183));
          out.add(Notice(NoticeKind.profile, 'Update your research profile',
              'Citations and h-index were last updated ${DateFormat('d MMM yyyy').format(since)}. R&D → Research profile.',
              since.add(const Duration(days: 183))));
        }
      } catch (_) {}
    }

    final list = [
      for (final n in out)
        n.time.isAfter(now)
            ? Notice(n.kind, n.title, n.body, now, meetingId: n.meetingId, facultyCode: n.facultyCode, callId: n.callId)
            : n,
    ]..sort((a, b) => b.time.compareTo(a.time));
    return list;
  }
}
