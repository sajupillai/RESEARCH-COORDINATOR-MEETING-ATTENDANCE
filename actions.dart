// Action items from the minutes, tracked until they are done.
//
// The action itself lives in the meeting's minutes (minutesDoc.items). Only the
// host edits the minutes, so the person responsible reports progress in a
// separate document:
//   actreports/{meetingId}_{index}
//     meetingId, idx, title, hostUid, byUid, byCode, byName, done, note, atMs
// The host sees the report and can copy it into the minutes ("Accept").

import 'package:cloud_firestore/cloud_firestore.dart';

import 'db.dart';
import 'session.dart';

/// Progress reported by the person responsible for an action.
class ActionReport {
  final String meetingId;
  final int idx;
  final String title;
  final String hostUid;
  final String byUid, byCode, byName;
  final bool done;
  final String note;
  final DateTime at;

  const ActionReport({
    required this.meetingId,
    required this.idx,
    required this.title,
    required this.hostUid,
    required this.byUid,
    required this.byCode,
    required this.byName,
    required this.done,
    required this.note,
    required this.at,
  });

  String get id => reportId(meetingId, idx);

  Map<String, Object?> toMap() => {
        'meetingId': meetingId,
        'idx': idx,
        'title': title,
        'hostUid': hostUid,
        'byUid': byUid,
        'byCode': byCode,
        'byName': byName,
        'done': done,
        'note': note,
        'atMs': at.millisecondsSinceEpoch,
      };

  factory ActionReport.fromMap(Map<String, dynamic> m) => ActionReport(
        meetingId: (m['meetingId'] as String?) ?? '',
        idx: (m['idx'] as num?)?.toInt() ?? 0,
        title: (m['title'] as String?) ?? '',
        hostUid: (m['hostUid'] as String?) ?? '',
        byUid: (m['byUid'] as String?) ?? '',
        byCode: (m['byCode'] as String?) ?? '',
        byName: (m['byName'] as String?) ?? '',
        done: (m['done'] as bool?) ?? false,
        note: (m['note'] as String?) ?? '',
        at: DateTime.fromMillisecondsSinceEpoch((m['atMs'] as num?)?.toInt() ?? 0),
      );
}

String reportId(String meetingId, int idx) => '${meetingId}_$idx';

/// State of one action, worked out from the minutes and any report.
enum ActionState { open, dueSoon, overdue, reported, done }

/// One action item, with its meeting and the latest report.
class ActionRow {
  final Meeting meeting;
  final int idx;
  final MinutesItem item;
  final ActionReport? report;

  const ActionRow(this.meeting, this.idx, this.item, this.report);

  /// The report belongs to this item only if the title still matches
  /// (the host may have reordered the items since).
  ActionReport? get validReport => report != null && report!.title == item.title ? report : null;

  bool get doneInMinutes => item.done;
  bool get reportedDone => validReport?.done ?? false;
  bool get isDone => doneInMinutes || reportedDone;

  ActionState stateAt(DateTime now) {
    if (doneInMinutes) return ActionState.done;
    if (reportedDone) return ActionState.reported;
    final due = item.due;
    if (due != null) {
      final end = DateTime(due.year, due.month, due.day, 23, 59);
      if (end.isBefore(now)) return ActionState.overdue;
      if (end.difference(now).inDays < 3) return ActionState.dueSoon;
    }
    return ActionState.open;
  }

  /// What was done: the host's note, else the reported note.
  String get doneNote => item.doneNote.isNotEmpty ? item.doneNote : (validReport?.note ?? '');
}

/// Every action item in [meetings], newest due date first among open ones.
List<ActionRow> actionRows(List<Meeting> meetings, Map<String, ActionReport> reports) {
  final out = <ActionRow>[];
  for (final m in meetings) {
    final mm = m.minutesDoc;
    if (mm == null || m.id == null) continue;
    for (var i = 0; i < mm.items.length; i++) {
      final it = mm.items[i];
      if (!it.hasAction) continue;
      out.add(ActionRow(m, i, it, reports[reportId(m.id!, i)]));
    }
  }
  final now = DateTime.now();
  int rank(ActionRow r) => switch (r.stateAt(now)) {
        ActionState.overdue => 0,
        ActionState.dueSoon => 1,
        ActionState.open => 2,
        ActionState.reported => 3,
        ActionState.done => 4,
      };
  out.sort((a, b) {
    final c = rank(a).compareTo(rank(b));
    if (c != 0) return c;
    final ad = a.item.due, bd = b.item.due;
    if (ad != null && bd != null) return ad.compareTo(bd);
    if (ad != null) return -1;
    if (bd != null) return 1;
    return b.meeting.start.compareTo(a.meeting.start);
  });
  return out;
}

class ActionsDb {
  ActionsDb._();
  static final ActionsDb instance = ActionsDb._();

  FirebaseFirestore get _fs => FirebaseFirestore.instance;
  CollectionReference<Map<String, dynamic>> get _reports => _fs.collection('actreports');

  Map<String, ActionReport> _mapOf(QuerySnapshot<Map<String, dynamic>> s) => {
        for (final d in s.docs) d.id: ActionReport.fromMap(d.data()),
      };

  /// Reports this user may read: their own, those on meetings they host,
  /// and (admin / management) all of them.
  Stream<Map<String, ActionReport>> reportsStream() {
    final me = Session.instance.current;
    if (me == null) return Stream.value(const {});
    if (me.canViewAll) {
      return _reports.snapshots().map(_mapOf).handleError((_) {});
    }
    final mine = _reports.where('byUid', isEqualTo: me.uid).snapshots().map(_mapOf);
    if (!me.canHost) return mine.handleError((_) {});
    final hosted = _reports.where('hostUid', isEqualTo: me.uid).snapshots().map(_mapOf);
    // Merge the two live lists.
    var a = <String, ActionReport>{};
    var b = <String, ActionReport>{};
    return Stream<Map<String, ActionReport>>.multi((c) {
      final s1 = mine.listen((v) {
        a = v;
        c.add({...b, ...a});
      }, onError: (_) {});
      final s2 = hosted.listen((v) {
        b = v;
        c.add({...b, ...a});
      }, onError: (_) {});
      c.onCancel = () {
        s1.cancel();
        s2.cancel();
      };
    });
  }

  /// The person responsible reports progress (done or not, and a note).
  Future<void> report(ActionRow r, {required bool done, required String note}) async {
    final me = Session.instance.current!;
    final rep = ActionReport(
      meetingId: r.meeting.id!,
      idx: r.idx,
      title: r.item.title,
      hostUid: r.meeting.hostUid,
      byUid: me.uid,
      byCode: me.facultyCode,
      byName: me.name,
      done: done,
      note: note,
      at: DateTime.now(),
    );
    final write = _reports.doc(rep.id).set(rep.toMap());
    // Offline: the write is queued and sent later.
    await write.timeout(const Duration(seconds: 8), onTimeout: () {});
  }

  /// The minutes with this action marked done or not done (the caller saves
  /// them, with the plain-text copy). Null if the minutes changed meanwhile.
  Future<(Meeting, MeetingMinutes)?> minutesWithDone(ActionRow r, {required bool done, required String note}) async {
    final m = await AppDb.instance.getMeeting(r.meeting.id!);
    final mm = m.minutesDoc;
    if (mm == null || r.idx >= mm.items.length || mm.items[r.idx].title != r.item.title) return null;
    final items = [
      for (var j = 0; j < mm.items.length; j++)
        j == r.idx ? mm.items[j].copyWith(done: done, doneNote: done ? note : '') : mm.items[j],
    ];
    return (
      m,
      MeetingMinutes(
        chair: mm.chair,
        items: items,
        otherMatters: mm.otherMatters,
        preparedBy: mm.preparedBy,
        preparedAt: mm.preparedAt,
      )
    );
  }
}
