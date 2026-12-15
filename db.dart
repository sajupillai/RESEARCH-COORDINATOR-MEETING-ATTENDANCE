import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'qr_parser.dart';

// All data now lives in Firebase Cloud Firestore, so every phone that is
// logged in sees the same faculty list, meetings and attendance, live.
// Firestore keeps an offline copy on the phone: scans made without internet
// are saved locally and uploaded automatically when the connection returns.
//
// Collections:
//   faculty/{id}      code, name, department, phone
//   meetings/{id}     title, venue, startMs, lateAfterMin, presentCount, agenda, minutes, link
//   attendance/{id}   meetingId, facultyCode, name, department, scanMs, status, method
//   users/{uid}       email, name, facultyCode, role ('coordinator' | 'faculty'), reminders
//   photos/{id}       code, data (small JPEG, base64), updatedMs
//   config/app        firstCoordinator (set once, by the very first account)

/// Firestore document ids cannot contain "/", but faculty codes can (e.g. KCE/123).
String docIdForCode(String code) => Uri.encodeComponent(normalizeCode(code));

String attendanceId(String meetingId, String code) => '${meetingId}_${docIdForCode(code)}';

class Faculty {
  final String code;
  final String name;
  final String department;
  final String phone;

  const Faculty({
    required this.code,
    required this.name,
    this.department = '',
    this.phone = '',
  });

  Map<String, Object?> toMap() =>
      {'code': code, 'name': name, 'department': department, 'phone': phone};

  factory Faculty.fromMap(Map<String, Object?> m) => Faculty(
        code: (m['code'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        department: (m['department'] as String?) ?? '',
        phone: (m['phone'] as String?) ?? '',
      );

  bool matches(String search) {
    final q = search.trim().toLowerCase();
    if (q.isEmpty) return true;
    return code.toLowerCase().contains(q) ||
        name.toLowerCase().contains(q) ||
        department.toLowerCase().contains(q);
  }
}

class Meeting {
  final String? id;
  final String title;
  final String venue;
  final DateTime start;
  final int lateAfterMinutes; // scans after start + this are marked "Late"
  final int presentCount;
  final String agenda; // shared before the meeting
  final String minutes; // written after the meeting
  final String link; // optional link to a PDF / Drive file (agenda or minutes)

  const Meeting({
    this.id,
    required this.title,
    this.venue = '',
    required this.start,
    this.lateAfterMinutes = 10,
    this.presentCount = 0,
    this.agenda = '',
    this.minutes = '',
    this.link = '',
  });

  Meeting copyWith({String? agenda, String? minutes, String? link}) => Meeting(
        id: id,
        title: title,
        venue: venue,
        start: start,
        lateAfterMinutes: lateAfterMinutes,
        presentCount: presentCount,
        agenda: agenda ?? this.agenda,
        minutes: minutes ?? this.minutes,
        link: link ?? this.link,
      );

  DateTime get lateCutoff => start.add(Duration(minutes: lateAfterMinutes));

  Map<String, Object?> toMap() => {
        'title': title,
        'venue': venue,
        'startMs': start.millisecondsSinceEpoch,
        'lateAfterMin': lateAfterMinutes,
        'agenda': agenda,
        'minutes': minutes,
        'link': link,
      };

  factory Meeting.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? const {};
    return Meeting(
      id: d.id,
      title: (m['title'] as String?) ?? '',
      venue: (m['venue'] as String?) ?? '',
      start: DateTime.fromMillisecondsSinceEpoch((m['startMs'] as num?)?.toInt() ?? 0),
      lateAfterMinutes: (m['lateAfterMin'] as num?)?.toInt() ?? 10,
      presentCount: (m['presentCount'] as num?)?.toInt() ?? 0,
      agenda: (m['agenda'] as String?) ?? '',
      minutes: (m['minutes'] as String?) ?? '',
      link: (m['link'] as String?) ?? '',
    );
  }
}

class AttendanceEntry {
  final String meetingId;
  final String code;
  final String name;
  final String department;
  final DateTime time;
  final String status; // Present | Late
  final String method; // QR | Manual

  const AttendanceEntry({
    required this.meetingId,
    required this.code,
    required this.name,
    required this.department,
    required this.time,
    required this.status,
    required this.method,
  });

  factory AttendanceEntry.fromMap(Map<String, dynamic> m) => AttendanceEntry(
        meetingId: (m['meetingId'] as String?) ?? '',
        code: (m['facultyCode'] as String?) ?? '',
        name: (m['name'] as String?) ?? '(removed)',
        department: (m['department'] as String?) ?? '',
        time: DateTime.fromMillisecondsSinceEpoch((m['scanMs'] as num?)?.toInt() ?? 0),
        status: (m['status'] as String?) ?? 'Present',
        method: (m['method'] as String?) ?? 'QR',
      );

  /// Uses the current name from the faculty list when it is available.
  AttendanceEntry withFaculty(Faculty? f) => f == null
      ? this
      : AttendanceEntry(
          meetingId: meetingId,
          code: code,
          name: f.name,
          department: f.department,
          time: time,
          status: status,
          method: method,
        );
}

class FacultySummary {
  final Faculty faculty;
  final int attended;
  final int late;
  final int totalMeetings;

  const FacultySummary(this.faculty, this.attended, this.late, this.totalMeetings);

  double get percent => totalMeetings == 0 ? 0 : attended * 100 / totalMeetings;
}

/// One row of a faculty member's attendance history.
class HistoryRow {
  final Meeting meeting;
  final AttendanceEntry? entry; // null = absent

  const HistoryRow(this.meeting, this.entry);

  String get status => entry?.status ?? 'Absent';
}

enum MarkOutcome { present, late, duplicate, unknown }

class MarkResult {
  final MarkOutcome outcome;
  final String code;
  final Faculty? faculty;
  final DateTime? time;

  const MarkResult(this.outcome, this.code, {this.faculty, this.time});
}

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();

  FirebaseFirestore get _fs => FirebaseFirestore.instance;
  CollectionReference<Map<String, dynamic>> get _faculty => _fs.collection('faculty');
  CollectionReference<Map<String, dynamic>> get _meetings => _fs.collection('meetings');
  CollectionReference<Map<String, dynamic>> get _attendance => _fs.collection('attendance');

  /// Waits for the server to confirm a write, but not forever: when the phone
  /// is offline the write is already saved locally and will upload later.
  Future<void> _commit(Future<void> write) async {
    try {
      await write.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      // Offline or slow network: kept in the local queue, synced automatically.
    }
  }

  // ---------------- Faculty ----------------

  static int _byName(Faculty a, Faculty b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  List<Faculty> _facultyFrom(QuerySnapshot<Map<String, dynamic>> s) =>
      s.docs.map((d) => Faculty.fromMap(d.data())).toList()..sort(_byName);

  Stream<List<Faculty>> facultyStream() => _faculty.snapshots().map(_facultyFrom);

  Future<List<Faculty>> allFaculty({String search = ''}) async {
    final list = _facultyFrom(await _faculty.get());
    return list.where((f) => f.matches(search)).toList();
  }

  Future<Faculty?> getFaculty(String code) async {
    final d = await _faculty.doc(docIdForCode(code)).get();
    return d.exists ? Faculty.fromMap(d.data()!) : null;
  }

  Faculty _clean(Faculty f) => Faculty(
        code: normalizeCode(f.code),
        name: f.name.trim(),
        department: f.department.trim(),
        phone: f.phone.trim(),
      );

  Future<void> saveFaculty(Faculty f) async {
    final c = _clean(f);
    await _commit(_faculty.doc(docIdForCode(c.code)).set(c.toMap()));
  }

  Future<void> deleteFaculty(String code) async {
    await _commit(_faculty.doc(docIdForCode(code)).delete());
  }

  /// Bulk insert/update. Returns number of rows saved.
  Future<int> importFaculty(List<Faculty> list) async {
    for (var i = 0; i < list.length; i += 400) {
      final batch = _fs.batch();
      for (final f in list.skip(i).take(400)) {
        final c = _clean(f);
        batch.set(_faculty.doc(docIdForCode(c.code)), c.toMap());
      }
      await _commit(batch.commit());
    }
    return list.length;
  }

  // ---------------- Meetings ----------------

  Stream<List<Meeting>> meetingsStream() => _meetings
      .orderBy('startMs', descending: true)
      .snapshots()
      .map((s) => s.docs.map(Meeting.fromDoc).toList());

  Future<List<Meeting>> allMeetings() async {
    final s = await _meetings.orderBy('startMs', descending: true).get();
    return s.docs.map(Meeting.fromDoc).toList();
  }

  Stream<Meeting?> meetingStream(String id) =>
      _meetings.doc(id).snapshots().map((d) => d.exists ? Meeting.fromDoc(d) : null);

  Future<Meeting> getMeeting(String id) async => Meeting.fromDoc(await _meetings.doc(id).get());

  Future<String> saveMeeting(Meeting m) async {
    if (m.id == null) {
      final ref = _meetings.doc();
      await _commit(ref.set({...m.toMap(), 'presentCount': 0}));
      return ref.id;
    }
    await _commit(_meetings.doc(m.id).update(m.toMap()));
    return m.id!;
  }

  Future<void> deleteMeeting(String id) async {
    final rows = await _attendance.where('meetingId', isEqualTo: id).get();
    final refs = [for (final d in rows.docs) d.reference, _meetings.doc(id)];
    for (var i = 0; i < refs.length; i += 400) {
      final batch = _fs.batch();
      for (final r in refs.skip(i).take(400)) {
        batch.delete(r);
      }
      await _commit(batch.commit());
    }
  }

  // ---------------- Attendance ----------------

  Future<MarkResult> markAttendance(Meeting m, String rawCode, {String method = 'QR'}) async {
    final code = normalizeCode(rawCode);
    final f = await getFaculty(code);
    if (f == null) return MarkResult(MarkOutcome.unknown, code);

    final ref = _attendance.doc(attendanceId(m.id!, code));
    final existing = await ref.get();
    if (existing.exists) {
      return MarkResult(MarkOutcome.duplicate, code,
          faculty: f, time: AttendanceEntry.fromMap(existing.data()!).time);
    }

    final now = DateTime.now();
    final late = now.isAfter(m.lateCutoff);
    final batch = _fs.batch()
      ..set(ref, {
        'meetingId': m.id,
        'facultyCode': code,
        'name': f.name,
        'department': f.department,
        'scanMs': now.millisecondsSinceEpoch,
        'status': late ? 'Late' : 'Present',
        'method': method,
      })
      ..update(_meetings.doc(m.id), {'presentCount': FieldValue.increment(1)});
    await _commit(batch.commit());
    return MarkResult(late ? MarkOutcome.late : MarkOutcome.present, code, faculty: f, time: now);
  }

  Future<void> removeAttendance(String meetingId, String code) async {
    final ref = _attendance.doc(attendanceId(meetingId, code));
    if (!(await ref.get()).exists) return;
    final batch = _fs.batch()
      ..delete(ref)
      ..update(_meetings.doc(meetingId), {'presentCount': FieldValue.increment(-1)});
    await _commit(batch.commit());
  }

  List<AttendanceEntry> _entriesFrom(QuerySnapshot<Map<String, dynamic>> s) =>
      s.docs.map((d) => AttendanceEntry.fromMap(d.data())).toList()
        ..sort((a, b) => a.time.compareTo(b.time));

  /// Live list of everyone marked for one meeting (updates as others scan).
  Stream<List<AttendanceEntry>> attendanceStream(String meetingId) =>
      _attendance.where('meetingId', isEqualTo: meetingId).snapshots().map(_entriesFrom);

  Future<List<AttendanceEntry>> attendanceFor(String meetingId) async =>
      _entriesFrom(await _attendance.where('meetingId', isEqualTo: meetingId).get());

  Future<List<FacultySummary>> facultySummary() async {
    final faculty = await allFaculty();
    final meetings = (await _meetings.get()).docs.length;
    final all = _entriesFrom(await _attendance.get());
    final attended = <String, int>{};
    final late = <String, int>{};
    for (final e in all) {
      attended[e.code] = (attended[e.code] ?? 0) + 1;
      if (e.status == 'Late') late[e.code] = (late[e.code] ?? 0) + 1;
    }
    return [
      for (final f in faculty) FacultySummary(f, attended[f.code] ?? 0, late[f.code] ?? 0, meetings),
    ];
  }

  /// Everything the Dashboard needs, in one go.
  Future<DashboardData> dashboard() async {
    final results = await Future.wait([allMeetings(), allFaculty(), _attendance.get()]);
    return DashboardData(
      results[0] as List<Meeting>,
      results[1] as List<Faculty>,
      _entriesFrom(results[2] as QuerySnapshot<Map<String, dynamic>>),
    );
  }

  // ---------------- Photos ----------------
  // Small compressed photos (about 20 KB) kept in Firestore, so no paid
  // Firebase Storage is needed. Cached in memory while the app is open.

  CollectionReference<Map<String, dynamic>> get _photos => _fs.collection('photos');
  final Map<String, Uint8List?> _photoCache = {};

  /// Goes up whenever a photo changes, so photos on screen refresh.
  final ValueNotifier<int> photoVersion = ValueNotifier(0);

  Future<Uint8List?> getPhoto(String code) async {
    final c = normalizeCode(code);
    if (c.isEmpty) return null;
    if (_photoCache.containsKey(c)) return _photoCache[c];
    try {
      final d = await _photos.doc(docIdForCode(c)).get();
      final m = d.data();
      final bytes = (m != null && m['code'] == c && m['data'] is String)
          ? base64Decode(m['data'] as String)
          : null;
      return _photoCache[c] = bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> savePhoto(String code, Uint8List jpeg) async {
    final c = normalizeCode(code);
    _photoCache[c] = jpeg;
    photoVersion.value++;
    await _commit(_photos.doc(docIdForCode(c)).set({
      'code': c,
      'data': base64Encode(jpeg),
      'updatedMs': DateTime.now().millisecondsSinceEpoch,
    }));
  }

  Future<void> deletePhoto(String code) async {
    final c = normalizeCode(code);
    _photoCache[c] = null;
    photoVersion.value++;
    await _commit(_photos.doc(docIdForCode(c)).delete());
  }

  /// Every meeting, newest first, with this faculty member's status in it.
  Future<List<HistoryRow>> historyFor(String code) async {
    final c = normalizeCode(code);
    final meetings = await allMeetings();
    final mine = _entriesFrom(await _attendance.where('facultyCode', isEqualTo: c).get());
    final byMeeting = {for (final e in mine) e.meetingId: e};
    return [for (final m in meetings) HistoryRow(m, byMeeting[m.id])];
  }
}

class DashboardData {
  final List<Meeting> meetings; // newest first
  final List<Faculty> faculty;
  final List<AttendanceEntry> attendance;

  const DashboardData(this.meetings, this.faculty, this.attendance);

  /// Sorted, distinct department names ("" left out).
  List<String> get departments =>
      ({for (final f in faculty) if (f.department.trim().isNotEmpty) f.department.trim()}.toList()..sort());
}

/// Sorted distinct departments of a faculty list.
List<String> departmentsOf(Iterable<Faculty> list) =>
    ({for (final f in list) if (f.department.trim().isNotEmpty) f.department.trim()}.toList()..sort());
