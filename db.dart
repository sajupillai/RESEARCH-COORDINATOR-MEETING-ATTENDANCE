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
//   meetingPhotos/{id} meetingId, data (geotagged JPEG), lat, lng, accuracy, address, takenMs, byName
//   fundingCalls/{id} agency, title, deadlineMs, link, amount, notes, applying{uid:{name,code,ms}}, createdMs, updatedMs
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
  final int createdMs;
  final int updatedMs;
  final MeetingMinutes? minutesDoc; // structured minutes (Prepare minutes)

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
    this.createdMs = 0,
    this.updatedMs = 0,
    this.minutesDoc,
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
        createdMs: createdMs,
        updatedMs: updatedMs,
        minutesDoc: minutesDoc,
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
      createdMs: (m['createdMs'] as num?)?.toInt() ?? 0,
      updatedMs: (m['updatedMs'] as num?)?.toInt() ?? 0,
      minutesDoc: m['minutesDoc'] is Map ? MeetingMinutes.fromMap(Map<String, dynamic>.from(m['minutesDoc'] as Map)) : null,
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
      final now = DateTime.now().millisecondsSinceEpoch;
      await _commit(ref.set({...m.toMap(), 'presentCount': 0, 'createdMs': now, 'updatedMs': now}));
      return ref.id;
    }
    await _commit(_meetings.doc(m.id).update({...m.toMap(), 'updatedMs': DateTime.now().millisecondsSinceEpoch}));
    return m.id!;
  }

  /// Saves the structured minutes, and the same as plain text in `minutes`
  /// (so it shows on the meeting screen and in the bell).
  Future<void> saveMinutes(String meetingId, MeetingMinutes mm, String plainText) => _commit(_meetings.doc(meetingId).update({
        'minutesDoc': mm.toMap(),
        'minutes': plainText,
        'updatedMs': DateTime.now().millisecondsSinceEpoch,
      }));

  Future<void> deleteMeeting(String id) async {
    final rows = await _attendance.where('meetingId', isEqualTo: id).get();
    final photos = await _meetingPhotos.where('meetingId', isEqualTo: id).get();
    final refs = [
      for (final d in rows.docs) d.reference,
      for (final d in photos.docs) d.reference,
      _meetings.doc(id),
    ];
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

  // ---------------- Geotagged meeting photos ----------------

  CollectionReference<Map<String, dynamic>> get _meetingPhotos => _fs.collection('meetingPhotos');

  Stream<List<MeetingPhoto>> meetingPhotosStream(String meetingId) => _meetingPhotos
      .where('meetingId', isEqualTo: meetingId)
      .snapshots()
      .map((s) => s.docs.map(MeetingPhoto.fromDoc).toList()..sort((a, b) => a.taken.compareTo(b.taken)));

  Future<void> addMeetingPhoto(MeetingPhoto p) async {
    await _commit(_meetingPhotos.doc().set(p.toMap()));
  }

  Future<void> deleteMeetingPhoto(String id) async {
    await _commit(_meetingPhotos.doc(id).delete());
  }

  // ---------------- Funding calls ----------------

  CollectionReference<Map<String, dynamic>> get _calls => _fs.collection('fundingCalls');

  /// All calls: nearest deadline first, then always-open calls by agency.
  Stream<List<FundingCall>> fundingCallsStream() =>
      _calls.snapshots().map((s) => s.docs.map(FundingCall.fromDoc).toList()..sort(compareCalls));

  static int compareCalls(FundingCall a, FundingCall b) {
    if (a.deadline != null && b.deadline != null) return a.deadline!.compareTo(b.deadline!);
    if (a.deadline != null) return -1;
    if (b.deadline != null) return 1;
    final c = a.agency.toLowerCase().compareTo(b.agency.toLowerCase());
    return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  /// Adds many calls at once (Import from Excel). Returns how many were added.
  Future<int> importFundingCalls(List<FundingCall> calls) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < calls.length; i += 400) {
      final batch = _fs.batch();
      for (final c in calls.skip(i).take(400)) {
        batch.set(_calls.doc(),
            {...c.toMap(), 'applying': <String, Object?>{}, 'source': 'import', 'createdMs': now, 'updatedMs': now});
      }
      await _commit(batch.commit());
    }
    return calls.length;
  }

  Future<void> saveFundingCall(FundingCall c) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (c.id == null) {
      await _commit(_calls.doc().set({...c.toMap(), 'applying': <String, Object?>{}, 'createdMs': now, 'updatedMs': now}));
    } else {
      await _commit(_calls.doc(c.id).update({...c.toMap(), 'updatedMs': now}));
    }
  }

  Future<void> deleteFundingCall(String id) => _commit(_calls.doc(id).delete());

  /// Marks (or unmarks) the user as applying to a call.
  Future<void> setApplying(String callId, String uid, {required bool on, String name = '', String code = ''}) =>
      _commit(_calls.doc(callId).update({
        'applying.$uid': on
            ? {'name': name, 'code': code, 'ms': DateTime.now().millisecondsSinceEpoch}
            : FieldValue.delete(),
      }));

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

/// A photo taken at a meeting, stamped with time, place and GPS position.
class MeetingPhoto {
  final String? id;
  final String meetingId;
  final Uint8List jpeg;
  final double? lat;
  final double? lng;
  final double? accuracy; // metres
  final String address;
  final DateTime taken;
  final String byName;

  const MeetingPhoto({
    this.id,
    required this.meetingId,
    required this.jpeg,
    this.lat,
    this.lng,
    this.accuracy,
    this.address = '',
    required this.taken,
    this.byName = '',
  });

  bool get hasLocation => lat != null && lng != null;

  String get coordinates => hasLocation ? '${lat!.toStringAsFixed(6)}, ${lng!.toStringAsFixed(6)}' : '';

  Uri? get mapsUrl => hasLocation
      ? Uri.parse('https://www.google.com/maps/search/?api=1&query=${lat!.toStringAsFixed(6)},${lng!.toStringAsFixed(6)}')
      : null;

  Map<String, Object?> toMap() => {
        'meetingId': meetingId,
        'data': base64Encode(jpeg),
        'lat': lat,
        'lng': lng,
        'accuracy': accuracy,
        'address': address,
        'takenMs': taken.millisecondsSinceEpoch,
        'byName': byName,
      };

  factory MeetingPhoto.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? const {};
    return MeetingPhoto(
      id: d.id,
      meetingId: (m['meetingId'] as String?) ?? '',
      jpeg: base64Decode((m['data'] as String?) ?? ''),
      lat: (m['lat'] as num?)?.toDouble(),
      lng: (m['lng'] as num?)?.toDouble(),
      accuracy: (m['accuracy'] as num?)?.toDouble(),
      address: (m['address'] as String?) ?? '',
      taken: DateTime.fromMillisecondsSinceEpoch((m['takenMs'] as num?)?.toInt() ?? 0),
      byName: (m['byName'] as String?) ?? '',
    );
  }
}

/// A research funding call (grant scheme). Most have a submission deadline;
/// "always open" calls (throughout the year / rolling) have none.
class FundingCall {
  final String? id;
  final String agency; // ANRF (SERB), DST, DBT, ...
  final String title;
  final DateTime? deadline; // null = always open
  final String deadlineNote; // e.g. "Not specified", "Till 2031", call windows
  final String link;
  final String amount; // free text, e.g. "Up to Rs 60 lakh / 3 years"
  final String notes; // eligibility, internal deadline, documents needed
  final Map<String, Applicant> applying; // uid -> applicant
  final int createdMs;
  final bool imported; // added in bulk from Excel (not announced as "new")

  const FundingCall({
    this.id,
    required this.agency,
    required this.title,
    this.deadline,
    this.deadlineNote = '',
    this.link = '',
    this.amount = '',
    this.notes = '',
    this.applying = const {},
    this.createdMs = 0,
    this.imported = false,
  });

  bool get alwaysOpen => deadline == null;

  bool get isOpen => deadline == null || !deadline!.isBefore(DateTime.now());

  /// Whole days left until the deadline date (0 = today, negative = closed,
  /// null = always open).
  int? get daysLeft {
    if (deadline == null) return null;
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final d = DateTime(deadline!.year, deadline!.month, deadline!.day);
    return d.difference(today).inDays;
  }

  /// Same call? (used to skip duplicates when importing)
  String get matchKey =>
      '${agency.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')}|${title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')}';

  Map<String, Object?> toMap() => {
        'agency': agency,
        'title': title,
        'deadlineMs': deadline?.millisecondsSinceEpoch,
        'alwaysOpen': deadline == null,
        'deadlineNote': deadlineNote,
        'link': link,
        'amount': amount,
        'notes': notes,
      };

  factory FundingCall.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? const {};
    final apps = <String, Applicant>{};
    final raw = m['applying'];
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v is Map) {
          apps[k.toString()] = Applicant(
            (v['name'] as String?) ?? '',
            (v['code'] as String?) ?? '',
            DateTime.fromMillisecondsSinceEpoch((v['ms'] as num?)?.toInt() ?? 0),
          );
        }
      });
    }
    final ms = (m['deadlineMs'] as num?)?.toInt();
    return FundingCall(
      id: d.id,
      agency: (m['agency'] as String?) ?? '',
      title: (m['title'] as String?) ?? '',
      deadline: (ms == null || ms == 0 || m['alwaysOpen'] == true) ? null : DateTime.fromMillisecondsSinceEpoch(ms),
      deadlineNote: (m['deadlineNote'] as String?) ?? '',
      link: (m['link'] as String?) ?? '',
      amount: (m['amount'] as String?) ?? '',
      notes: (m['notes'] as String?) ?? '',
      applying: apps,
      createdMs: (m['createdMs'] as num?)?.toInt() ?? 0,
      imported: m['source'] == 'import',
    );
  }
}

class Applicant {
  final String name;
  final String code;
  final DateTime since;
  const Applicant(this.name, this.code, this.since);
}

/// Common Indian research funding agencies (suggestions in the form).
const kFundingAgencies = [
  'ANRF (SERB)',
  'DST',
  'DBT',
  'ICMR',
  'CSIR',
  'ICSSR',
  'AICTE',
  'UGC',
  'MeitY',
  'DRDO',
  'ISRO',
  'MoE',
  'TNSCST',
  'Industry / CSR',
  'International',
  'Other',
];

/// One agenda item in the minutes.
class MinutesItem {
  final String title;
  final String discussion;
  final String decision;
  final String actionCode; // faculty responsible (optional)
  final String actionName;
  final DateTime? due;

  const MinutesItem({
    required this.title,
    this.discussion = '',
    this.decision = '',
    this.actionCode = '',
    this.actionName = '',
    this.due,
  });

  bool get hasAction => actionName.isNotEmpty;

  MinutesItem copyWith({String? title, String? discussion, String? decision, String? actionCode, String? actionName, DateTime? due, bool clearDue = false}) =>
      MinutesItem(
        title: title ?? this.title,
        discussion: discussion ?? this.discussion,
        decision: decision ?? this.decision,
        actionCode: actionCode ?? this.actionCode,
        actionName: actionName ?? this.actionName,
        due: clearDue ? null : (due ?? this.due),
      );

  Map<String, Object?> toMap() => {
        'title': title,
        'discussion': discussion,
        'decision': decision,
        'actionCode': actionCode,
        'actionName': actionName,
        'dueMs': due?.millisecondsSinceEpoch,
      };

  factory MinutesItem.fromMap(Map<String, dynamic> m) => MinutesItem(
        title: (m['title'] as String?) ?? '',
        discussion: (m['discussion'] as String?) ?? '',
        decision: (m['decision'] as String?) ?? '',
        actionCode: (m['actionCode'] as String?) ?? '',
        actionName: (m['actionName'] as String?) ?? '',
        due: m['dueMs'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['dueMs'] as num).toInt()),
      );
}

/// Minutes of one meeting, organised by agenda item.
class MeetingMinutes {
  final String chair;
  final List<MinutesItem> items;
  final String otherMatters;
  final String preparedBy;
  final DateTime? preparedAt;

  const MeetingMinutes({this.chair = '', this.items = const [], this.otherMatters = '', this.preparedBy = '', this.preparedAt});

  Map<String, Object?> toMap() => {
        'chair': chair,
        'items': [for (final i in items) i.toMap()],
        'otherMatters': otherMatters,
        'preparedBy': preparedBy,
        'preparedMs': preparedAt?.millisecondsSinceEpoch,
      };

  factory MeetingMinutes.fromMap(Map<String, dynamic> m) => MeetingMinutes(
        chair: (m['chair'] as String?) ?? '',
        items: [for (final i in (m['items'] as List? ?? const [])) MinutesItem.fromMap(Map<String, dynamic>.from(i as Map))],
        otherMatters: (m['otherMatters'] as String?) ?? '',
        preparedBy: (m['preparedBy'] as String?) ?? '',
        preparedAt: m['preparedMs'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['preparedMs'] as num).toInt()),
      );
}

/// Splits an agenda into items: one per line, numbering and bullets removed.
List<String> agendaItems(String agenda) {
  final out = <String>[];
  for (var line in agenda.split(RegExp(r'\r?\n'))) {
    line = line.trim().replaceFirst(RegExp(r'^(\(?\d{1,2}[.):]|\(?[a-zA-Z][.)]|[-•*–])\s*'), '').trim();
    if (line.isNotEmpty) out.add(line);
  }
  return out;
}
