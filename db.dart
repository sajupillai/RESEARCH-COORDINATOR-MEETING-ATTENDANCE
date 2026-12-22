import 'dart:async';
import 'dart:convert';
import 'dart:math';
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
//   meetings/{id}     title, venue, startMs, lateAfterMin, presentCount, agenda, minutes, link,
//                     hostUid, hostName, type, invitees [codes], mode, onlineLink, durationMin, minutesDoc
//   meetings/{id}/att/{code}     meetingId, facultyCode, name, department, scanMs, status, method
//   meetings/{id}/mphotos/{id}   geotagged meeting photos
//   attendance/{id}, meetingPhotos/{id}   old (before private meetings); copied once by the admin
//   users/{uid}       email, name, facultyCode, role (admin|management|principal|hod|faculty), reminders
//   codes/{code}      uid  (one account per faculty code)
//   photos/{id}       code, data (small JPEG, base64), updatedMs
//   meetingPhotos/{id} meetingId, data (geotagged JPEG), lat, lng, accuracy, address, takenMs, byName
//   fundingCalls/{id} agency, title, deadlineMs, link, amount, notes, applying{uid:{name,code,ms}}, createdMs, updatedMs
//   config/app        firstCoordinator (set once, by the very first account)

/// Firestore document ids cannot contain "/", but faculty codes can (e.g. KCE/123).
String docIdForCode(String code) => Uri.encodeComponent(normalizeCode(code));

class Faculty {
  final String code;
  final String name;
  final String department;
  final String phone;
  final String barcode; // what the ID-card barcode reads, if different from the code

  const Faculty({
    required this.code,
    required this.name,
    this.department = '',
    this.phone = '',
    this.barcode = '',
  });

  /// The value printed as this person's barcode.
  String get barcodeValue => barcode.isNotEmpty ? barcode : code;

  Map<String, Object?> toMap() =>
      {'code': code, 'name': name, 'department': department, 'phone': phone, 'barcode': barcode};

  factory Faculty.fromMap(Map<String, Object?> m) => Faculty(
        code: (m['code'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        department: (m['department'] as String?) ?? '',
        phone: (m['phone'] as String?) ?? '',
        barcode: (m['barcode'] as String?) ?? '',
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
  final String hostUid; // only the host can edit
  final String hostName;
  final String type; // see kMeetingTypes
  final List<String> invitees; // faculty codes; only they (+ host, management, admin) can see it
  final String mode; // in_person | online | hybrid
  final String onlineLink; // Google Meet / Zoom / Teams link
  final int durationMin;
  final bool autoMinutes; // minutes draft was made automatically after the meeting
  final String portfolio; // 'rnd' (Research & Development) | 'meet' (Meetings)
  final String minutesRef; // e.g. KIT/HOD-F/001 (given when the host first saves the minutes)
  final int minutesIssuedMs;
  final List<MinutesFile> minutesFiles; // handwritten minutes: scans / photos
  final int letterheadVersion; // letterhead used for this meeting's letter (0 = built-in)
  final String hostCode; // faculty code of the host (so a handed-over host stays invited)
  final bool allowTakeover; // one-to-one: the other person may take over as host
  final List<HostChange> hostHistory; // every change of host, oldest first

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
    this.hostUid = '',
    this.hostName = '',
    this.type = 'custom',
    this.invitees = const [],
    this.mode = 'in_person',
    this.onlineLink = '',
    this.durationMin = 60,
    this.autoMinutes = false,
    this.portfolio = 'meet',
    this.minutesRef = '',
    this.minutesIssuedMs = 0,
    this.minutesFiles = const [],
    this.letterheadVersion = 0,
    this.hostCode = '',
    this.allowTakeover = false,
    this.hostHistory = const [],
  });

  bool get isOneToOne => type == 'one_to_one';

  bool get hasMinutes => minutesDoc != null || minutes.trim().isNotEmpty || minutesFiles.isNotEmpty;
  DateTime? get minutesIssued => minutesIssuedMs == 0 ? null : DateTime.fromMillisecondsSinceEpoch(minutesIssuedMs);

  bool get isOnline => mode == 'online' || mode == 'hybrid';
  bool get isInPerson => mode != 'online';
  DateTime get end => start.add(Duration(minutes: durationMin));
  bool get hasEnded => DateTime.now().isAfter(end);

  /// Is this faculty member expected at the meeting? (Old meetings with no
  /// invite list count everyone.)
  bool invites(String code) => invitees.isEmpty || invitees.contains(code);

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
        hostUid: hostUid,
        hostName: hostName,
        type: type,
        invitees: invitees,
        mode: mode,
        onlineLink: onlineLink,
        durationMin: durationMin,
        autoMinutes: autoMinutes,
        portfolio: portfolio,
        minutesRef: minutesRef,
        minutesIssuedMs: minutesIssuedMs,
        minutesFiles: minutesFiles,
        letterheadVersion: letterheadVersion,
        hostCode: hostCode,
        allowTakeover: allowTakeover,
        hostHistory: hostHistory,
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
        'hostUid': hostUid,
        'hostName': hostName,
        'type': type,
        'invitees': invitees,
        'mode': mode,
        'onlineLink': onlineLink,
        'durationMin': durationMin,
        'portfolio': portfolio,
        'hostCode': hostCode,
        'allowTakeover': allowTakeover,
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
      hostUid: (m['hostUid'] as String?) ?? '',
      hostName: (m['hostName'] as String?) ?? '',
      type: (m['type'] as String?) ?? 'custom',
      invitees: [for (final c in (m['invitees'] as List? ?? const [])) c.toString()],
      mode: (m['mode'] as String?) ?? 'in_person',
      onlineLink: (m['onlineLink'] as String?) ?? '',
      durationMin: (m['durationMin'] as num?)?.toInt() ?? 60,
      autoMinutes: m['autoMinutes'] == true,
      // Older meetings have no portfolio: research-coordinator meetings
      // ("Choose people") go to R&D, the role-based ones to Meetings.
      portfolio: (m['portfolio'] as String?) ?? (((m['type'] as String?) ?? 'custom') == 'custom' ? 'rnd' : 'meet'),
      minutesRef: (m['minutesRef'] as String?) ?? '',
      minutesIssuedMs: (m['minutesIssuedMs'] as num?)?.toInt() ?? 0,
      minutesFiles: [
        for (final f in (m['minutesFiles'] as List? ?? const [])) MinutesFile.fromMap(Map<String, dynamic>.from(f as Map)),
      ],
      letterheadVersion: (m['letterheadVersion'] as num?)?.toInt() ?? 0,
      hostCode: (m['hostCode'] as String?) ?? '',
      allowTakeover: m['allowTakeover'] == true,
      hostHistory: [
        for (final h in (m['hostHistory'] as List? ?? const []))
          if (h is Map) HostChange.fromMap(Map<String, dynamic>.from(h)),
      ],
    );
  }
}

/// One change of host: who handed over to whom, by whom, when and why.
class HostChange {
  final String fromName, toName, toUid, byName, reason;
  final int ms;
  const HostChange({
    required this.fromName,
    required this.toName,
    required this.toUid,
    required this.byName,
    this.reason = '',
    required this.ms,
  });

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(ms);

  Map<String, Object?> toMap() =>
      {'fromName': fromName, 'toName': toName, 'toUid': toUid, 'byName': byName, 'reason': reason, 'ms': ms};

  factory HostChange.fromMap(Map<String, dynamic> m) => HostChange(
        fromName: (m['fromName'] as String?) ?? '',
        toName: (m['toName'] as String?) ?? '',
        toUid: (m['toUid'] as String?) ?? '',
        byName: (m['byName'] as String?) ?? '',
        reason: (m['reason'] as String?) ?? '',
        ms: (m['ms'] as num?)?.toInt() ?? 0,
      );
}

/// Invite list after a change of host: the new host leaves the list (hosts
/// are not marked), the old host joins it so they still see the meeting.
List<String> inviteesAfterHostChange(List<String> invitees, {required String newHostCode, required String oldHostCode}) {
  final out = {...invitees}..remove(newHostCode);
  if (oldHostCode.isNotEmpty && oldHostCode != newHostCode) out.add(oldHostCode);
  return out.toList()..sort();
}

/// A free Jitsi Meet link with a hard-to-guess room name.
String newJitsiLink({Random? random}) {
  const chars = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final r = random ?? Random.secure();
  final room = List.generate(12, (_) => chars[r.nextInt(chars.length)]).join();
  return 'https://meet.jit.si/CoordiNet-$room';
}

bool isJitsiLink(String link) => link.contains('meet.jit.si/');

/// Kinds of meeting, and which roles may host each.
class MeetingType {
  final String id;
  final String label;
  final List<String> hosts; // roles
  const MeetingType(this.id, this.label, this.hosts);
}

const kMeetingTypes = [
  MeetingType('hod_faculty', 'HOD → Faculty of the department', ['hod', 'admin']),
  MeetingType('principal_hod', 'Principal → HODs', ['principal', 'admin']),
  MeetingType('mgmt_all', 'Management → All faculty', ['management', 'admin']),
  MeetingType('mgmt_hod', 'Management → HODs', ['management', 'admin']),
  MeetingType('one_to_one', 'One-to-one (you and one person)', ['admin', 'management', 'principal', 'hod']),
  MeetingType('custom', 'Choose people', ['admin', 'management', 'principal', 'hod']),
];

MeetingType meetingType(String id) =>
    kMeetingTypes.firstWhere((t) => t.id == id, orElse: () => kMeetingTypes.last);

List<MeetingType> typesFor(String role) {
  final r = role == 'coordinator' ? 'admin' : role;
  return [for (final t in kMeetingTypes) if (t.hosts.contains(r)) t];
}

/// A scanned page or photo of handwritten minutes.
class MinutesFile {
  final String id, name, mime;
  final int size;
  const MinutesFile({required this.id, required this.name, required this.mime, required this.size});

  bool get isImage => mime.startsWith('image/');
  String get sizeText =>
      size >= 1024 * 1024 ? '${(size / 1024 / 1024).toStringAsFixed(1)} MB' : '${(size / 1024).ceil()} KB';

  Map<String, Object?> toMap() => {'id': id, 'name': name, 'mime': mime, 'size': size};

  factory MinutesFile.fromMap(Map<String, dynamic> m) => MinutesFile(
        id: (m['id'] as String?) ?? '',
        name: (m['name'] as String?) ?? 'file',
        mime: (m['mime'] as String?) ?? 'application/octet-stream',
        size: (m['size'] as num?)?.toInt() ?? 0,
      );
}

/// One saved letterhead (header and footer images). Letters remember the
/// version they were made with, so changing the letterhead never alters
/// letters already issued.
class Letterhead {
  final int version;
  final String name;
  final DateTime created;
  const Letterhead(this.version, this.name, this.created);
}

/// Academic year label for a date: June to May, e.g. "2026-27".
String academicYear(DateTime d) {
  final start = d.month >= 6 ? d.year : d.year - 1;
  return '$start-${(start + 1) % 100 < 10 ? '0' : ''}${(start + 1) % 100}';
}

/// Reference-number codes for minutes: PREFIX/TAG/001, one series per meeting type.
class MinutesCodes {
  final String prefix;
  final Map<String, String> tags; // meeting type id -> tag
  const MinutesCodes({this.prefix = 'KIT', this.tags = kDefaultMinutesTags});

  String tagFor(String type) => tags[type] ?? kDefaultMinutesTags[type] ?? 'MRM';

  Map<String, Object?> toMap() => {'prefix': prefix, 'tags': tags};

  factory MinutesCodes.fromMap(Map<String, dynamic>? m) => m == null
      ? const MinutesCodes()
      : MinutesCodes(
          prefix: (m['prefix'] as String?)?.trim().isNotEmpty == true ? (m['prefix'] as String).trim() : 'KIT',
          tags: {...kDefaultMinutesTags, ...Map<String, dynamic>.from((m['tags'] as Map?) ?? const {}).map((k, v) => MapEntry(k, '$v'))},
        );
}

const kDefaultMinutesTags = {
  'principal_hod': 'P-HOD',
  'mgmt_hod': 'M-HOD',
  'hod_faculty': 'HOD-F',
  'mgmt_all': 'M-AF',
  'one_to_one': '1TO1',
  'custom': 'MRM',
};

/// KIT/HOD-F/7 -> KIT/HOD-F/007
String formatMinutesRef(String prefix, String tag, int n) => '$prefix/$tag/${n.toString().padLeft(3, '0')}';

/// Who is looking: decides which meetings are loaded.
class Viewer {
  final String uid;
  final String name;
  final String code;
  final bool viewAll; // admin and management see every meeting
  final String role; // admin | management | principal | hod | faculty
  const Viewer({required this.uid, required this.name, required this.code, required this.viewAll, this.role = 'faculty'});

  /// Can see other people's attendance (lists, reports, dashboard).
  bool get seesOthers => viewAll || role == 'principal' || role == 'hod';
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
        barcode: normalizeCode(f.barcode) == normalizeCode(f.code) ? '' : normalizeCode(f.barcode),
      );

  /// Finds a faculty member from a scanned value: their code, or the
  /// separate barcode stored for their ID card.
  Future<Faculty?> facultyForScan(String raw) async {
    final c = normalizeCode(raw);
    final f = await getFaculty(c);
    if (f != null) return f;
    final q = await _faculty.where('barcode', isEqualTo: c).limit(1).get();
    return q.docs.isEmpty ? null : Faculty.fromMap(q.docs.first.data());
  }

  // ---------------- Departments ----------------
  // The admin's list (config/departments) plus any department already used
  // in the faculty list, so new and old departments are always offered.

  DocumentReference<Map<String, dynamic>> get _deptDoc => _fs.collection('config').doc('departments');

  Stream<List<String>> departmentsStream() => _deptDoc.snapshots().asyncMap((d) async {
        final names = <String>{
          for (final n in (d.data()?['names'] as List? ?? const [])) '$n'.trim(),
        };
        try {
          names.addAll([for (final f in await allFaculty()) f.department.trim()]);
        } catch (_) {
          // Faculty cannot read the whole list; the admin's list is enough.
        }
        names.removeWhere((n) => n.isEmpty);
        return names.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      });

  Future<List<String>> departments() => departmentsStream().first;

  /// Admin: copy every department used in the faculty list into the list
  /// shown on the sign-up screen.
  Future<void> syncDepartments() async {
    final names = {for (final f in await allFaculty()) f.department.trim()}..remove('');
    if (names.isNotEmpty) await _deptDoc.set({'names': FieldValue.arrayUnion(names.toList())}, SetOptions(merge: true));
  }

  Future<void> addDepartment(String name) =>
      _deptDoc.set({'names': FieldValue.arrayUnion([name.trim()])}, SetOptions(merge: true));

  Future<void> removeDepartment(String name) =>
      _deptDoc.set({'names': FieldValue.arrayRemove([name.trim()])}, SetOptions(merge: true));

  /// Renames a department in the list and on every faculty record.
  Future<int> renameDepartment(String from, String to) async {
    final rows = await _faculty.where('department', isEqualTo: from).get();
    final batch = _fs.batch()
      ..set(_deptDoc, {'names': FieldValue.arrayRemove([from])}, SetOptions(merge: true));
    for (final d in rows.docs) {
      batch.update(d.reference, {'department': to.trim()});
    }
    await batch.commit();
    await addDepartment(to);
    return rows.docs.length;
  }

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
  // Meetings are private: the host and the invited faculty see them; admin and
  // management see all. Firestore rules enforce the same.

  /// Set at login (main.dart).
  Viewer? viewer;

  DocumentReference<Map<String, dynamic>> _meetingRef(String id) => _meetings.doc(id);
  CollectionReference<Map<String, dynamic>> _att(String meetingId) => _meetings.doc(meetingId).collection('att');

  List<Meeting> _sorted(Iterable<Meeting> list) => list.toList()..sort((a, b) => b.start.compareTo(a.start));

  /// The meetings this user may see, newest first, live.
  Stream<List<Meeting>> meetingsStream() {
    final v = viewer;
    if (v == null) return Stream.value(const []);
    if (v.viewAll) {
      // One-to-one meetings are private: only the two people see them.
      return _meetings.snapshots().map((s) => _sorted(s.docs.map(Meeting.fromDoc).where((m) =>
          !m.isOneToOne || m.hostUid == v.uid || (v.code.isNotEmpty && m.invitees.contains(v.code)))));
    }
    final hosted = _meetings.where('hostUid', isEqualTo: v.uid).snapshots();
    if (v.code.isEmpty) return hosted.map((s) => _sorted(s.docs.map(Meeting.fromDoc)));
    final invited = _meetings.where('invitees', arrayContains: v.code).snapshots();
    // Merge the two live queries.
    late StreamController<List<Meeting>> ctl;
    Map<String, Meeting>? a, b;
    final subs = <StreamSubscription>[];
    // Wait until both lists have arrived, so nothing is missing.
    void emit() {
      if (a != null && b != null) ctl.add(_sorted({...a!, ...b!}.values));
    }
    ctl = StreamController<List<Meeting>>(
      onListen: () {
        subs.add(hosted.listen((s) {
          a = {for (final d in s.docs) d.id: Meeting.fromDoc(d)};
          emit();
        }, onError: ctl.addError));
        subs.add(invited.listen((s) {
          b = {for (final d in s.docs) d.id: Meeting.fromDoc(d)};
          emit();
        }, onError: ctl.addError));
      },
      onCancel: () async {
        for (final x in subs) {
          await x.cancel();
        }
      },
    );
    return ctl.stream;
  }

  Future<List<Meeting>> allMeetings() => meetingsStream().first;

  Stream<Meeting?> meetingStream(String id) =>
      _meetingRef(id).snapshots().map((d) => d.exists ? Meeting.fromDoc(d) : null);

  Future<Meeting> getMeeting(String id) async => Meeting.fromDoc(await _meetingRef(id).get());

  Future<String> saveMeeting(Meeting m) async {
    if (m.id == null) {
      final ref = _meetings.doc();
      final now = DateTime.now().millisecondsSinceEpoch;
      await _commit(ref.set({...m.toMap(), 'presentCount': 0, 'createdMs': now, 'updatedMs': now}));
      return ref.id;
    }
    await _commit(_meetingRef(m.id!).update({...m.toMap(), 'updatedMs': DateTime.now().millisecondsSinceEpoch}));
    return m.id!;
  }

  /// Hands the meeting to another invited person. [byName] is who made the
  /// change (the host, the admin, or the other person taking over).
  Future<void> changeHost(Meeting m,
      {required String newCode, required String newName, required String byName, String reason = ''}) async {
    final claim = await _fs.collection('codes').doc(docIdForCode(newCode)).get();
    final uid = (claim.data()?['uid'] as String?) ?? '';
    if (uid.isEmpty) throw Exception('$newName has not signed in to the app yet, so cannot be the host.');
    var oldCode = m.hostCode;
    if (oldCode.isEmpty && m.hostUid.isNotEmpty) {
      try {
        oldCode = ((await _fs.collection('users').doc(m.hostUid).get()).data()?['facultyCode'] as String?) ?? '';
      } catch (_) {}
    }
    final change = HostChange(
      fromName: m.hostName,
      toName: newName,
      toUid: uid,
      byName: byName,
      reason: reason.trim(),
      ms: DateTime.now().millisecondsSinceEpoch,
    );
    await _commit(_meetingRef(m.id!).update({
      'hostUid': uid,
      'hostName': newName,
      'hostCode': newCode,
      'invitees': inviteesAfterHostChange(m.invitees, newHostCode: newCode, oldHostCode: oldCode),
      'hostHistory': FieldValue.arrayUnion([change.toMap()]),
      'updatedMs': change.ms,
    }));
  }

  /// Saves the structured minutes, and the same as plain text in `minutes`
  /// (so it shows on the meeting screen and in the bell).
  Future<void> saveMinutes(String meetingId, MeetingMinutes mm, String plainText, {bool auto = false}) =>
      _commit(_meetingRef(meetingId).update({
        'minutesDoc': mm.toMap(),
        'minutes': plainText,
        if (auto) 'autoMinutes': true,
        'updatedMs': DateTime.now().millisecondsSinceEpoch,
      }));

  // ---------------- Minutes reference numbers ----------------

  DocumentReference<Map<String, dynamic>> get _codesDoc => _fs.collection('config').doc('minutes');

  Future<MinutesCodes> minutesCodes() async {
    try {
      return MinutesCodes.fromMap((await _codesDoc.get()).data());
    } catch (_) {
      return const MinutesCodes();
    }
  }

  Future<void> saveMinutesCodes(MinutesCodes c) => _codesDoc.set(c.toMap());

  // ---------------- Handwritten minutes (scans) ----------------

  CollectionReference<Map<String, dynamic>> _mfiles(String meetingId) => _meetingRef(meetingId).collection('mfiles');

  /// Saves a scan of the handwritten minutes (split into parts, up to 5 MB).
  Future<MinutesFile> addMinutesFile(String meetingId, Uint8List data, String name, String mime) async {
    const part = 900 * 1024;
    if (data.length > 5 * 1024 * 1024) {
      throw Exception('The file is ${(data.length / 1024 / 1024).toStringAsFixed(1)} MB. The limit is 5 MB.');
    }
    final ref = _mfiles(meetingId).doc();
    final parts = (data.length / part).ceil().clamp(1, 1000).toInt();
    final batch = _fs.batch()..set(ref, {'name': name, 'mime': mime, 'size': data.length, 'parts': parts});
    for (var i = 0; i < parts; i++) {
      final end = ((i + 1) * part).clamp(0, data.length).toInt();
      batch.set(ref.collection('parts').doc('$i'), {'data': Blob(Uint8List.sublistView(data, i * part, end))});
    }
    final f = MinutesFile(id: ref.id, name: name, mime: mime, size: data.length);
    batch.update(_meetingRef(meetingId), {
      'minutesFiles': FieldValue.arrayUnion([f.toMap()]),
      'updatedMs': DateTime.now().millisecondsSinceEpoch,
    });
    await _commit(batch.commit());
    return f;
  }

  Future<Uint8List> loadMinutesFile(String meetingId, String fileId) async {
    final meta = await _mfiles(meetingId).doc(fileId).get();
    final parts = (meta.data()?['parts'] as num?)?.toInt() ?? 0;
    final chunks = await Future.wait([for (var i = 0; i < parts; i++) _mfiles(meetingId).doc(fileId).collection('parts').doc('$i').get()]);
    final out = BytesBuilder(copy: false);
    for (final c in chunks) {
      out.add((c.data()!['data'] as Blob).bytes);
    }
    return out.takeBytes();
  }

  Future<void> removeMinutesFile(String meetingId, MinutesFile f) async {
    final meta = await _mfiles(meetingId).doc(f.id).get();
    final parts = (meta.data()?['parts'] as num?)?.toInt() ?? 0;
    final batch = _fs.batch();
    for (var i = 0; i < parts; i++) {
      batch.delete(_mfiles(meetingId).doc(f.id).collection('parts').doc('$i'));
    }
    batch
      ..delete(_mfiles(meetingId).doc(f.id))
      ..update(_meetingRef(meetingId), {'minutesFiles': FieldValue.arrayRemove([f.toMap()])});
    await _commit(batch.commit());
  }

  // ---------------- Letterhead versions ----------------

  DocumentReference<Map<String, dynamic>> get _lhConfig => _fs.collection('config').doc('letterhead');
  CollectionReference<Map<String, dynamic>> get _letterheads => _fs.collection('letterheads');
  final Map<int, (Uint8List?, Uint8List?)> _lhCache = {};

  Future<int> currentLetterheadVersion() async {
    try {
      return ((await _lhConfig.get()).data()?['current'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Header and footer images of a version (0 = the built-in letterhead).
  Future<(Uint8List?, Uint8List?)> letterheadImages(int version) async {
    if (version <= 0) return (null, null);
    if (_lhCache.containsKey(version)) return _lhCache[version]!;
    final h = await _letterheads.doc('$version').collection('img').doc('header').get();
    final f = await _letterheads.doc('$version').collection('img').doc('footer').get();
    final r = ((h.data()?['data'] as Blob?)?.bytes, (f.data()?['data'] as Blob?)?.bytes);
    return _lhCache[version] = r;
  }

  Future<List<Letterhead>> letterheadHistory() async {
    final q = await _letterheads.get();
    return [
      for (final d in q.docs)
        Letterhead(int.tryParse(d.id) ?? 0, (d.data()['name'] as String?) ?? '',
            DateTime.fromMillisecondsSinceEpoch((d.data()['createdMs'] as num?)?.toInt() ?? 0)),
    ]..sort((a, b) => b.version.compareTo(a.version));
  }

  /// Admin: saves a new letterhead and makes it the current one.
  Future<int> saveLetterhead({required Uint8List header, Uint8List? footer, required String name}) async {
    // Next number after every version ever saved (even if an older one is in use).
    final existing = await _letterheads.get();
    var v = await currentLetterheadVersion();
    for (final d in existing.docs) {
      final n = int.tryParse(d.id) ?? 0;
      if (n > v) v = n;
    }
    v++;
    final doc = _letterheads.doc('$v');
    final batch = _fs.batch()
      ..set(doc, {'name': name, 'createdMs': DateTime.now().millisecondsSinceEpoch, 'by': viewer?.name ?? ''})
      ..set(doc.collection('img').doc('header'), {'data': Blob(header)});
    if (footer != null) batch.set(doc.collection('img').doc('footer'), {'data': Blob(footer)});
    batch.set(_lhConfig, {'current': v});
    await batch.commit();
    return v;
  }

  /// Admin: go back to an earlier letterhead (0 = built-in).
  Future<void> useLetterhead(int version) => _lhConfig.set({'current': version});

  /// Gives the meeting's minutes the next number in its type's series
  /// (once only). Returns the reference, e.g. KIT/HOD-F/004.
  Future<String> issueMinutesRef(String meetingId) async {
    final codes = await minutesCodes();
    final letterhead = await currentLetterheadVersion();
    return _fs.runTransaction((tx) async {
      final mref = _meetingRef(meetingId);
      final m = Meeting.fromDoc(await tx.get(mref));
      if (m.minutesRef.isNotEmpty) return m.minutesRef;
      final tag = codes.tagFor(m.type);
      final counter = _fs.collection('counters').doc('${codes.prefix}_$tag'.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_'));
      final c = await tx.get(counter);
      final next = ((c.data()?['last'] as num?)?.toInt() ?? 0) + 1;
      final ref = formatMinutesRef(codes.prefix, tag, next);
      tx.set(counter, {'last': next, 'prefix': codes.prefix, 'tag': tag});
      tx.update(mref, {
        'minutesRef': ref,
        'minutesIssuedMs': DateTime.now().millisecondsSinceEpoch,
        'letterheadVersion': letterhead, // this letter keeps this letterhead
      });
      return ref;
    });
  }

  Future<void> deleteMeeting(String id) async {
    final rows = await _att(id).get();
    final photos = await _meetingRef(id).collection('mphotos').get();
    final refs = [
      for (final d in rows.docs) d.reference,
      for (final d in photos.docs) d.reference,
      _meetingRef(id),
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
    final scanned = normalizeCode(rawCode);
    final f = await facultyForScan(scanned);
    if (f == null) return MarkResult(MarkOutcome.unknown, scanned);
    final code = f.code;

    final ref = _att(m.id!).doc(docIdForCode(code));
    final existing = await ref.get();
    if (existing.exists) {
      return MarkResult(MarkOutcome.duplicate, code,
          faculty: f, time: AttendanceEntry.fromMap(existing.data()!).time);
    }

    final now = DateTime.now();
    final late = now.isAfter(m.lateCutoff);
    final batch = _fs.batch()
      ..set(ref, _attRow(m.id!, code, f.name, f.department, now, late, method))
      ..update(_meetingRef(m.id!), {'presentCount': FieldValue.increment(1)});
    await _commit(batch.commit());
    return MarkResult(late ? MarkOutcome.late : MarkOutcome.present, code, faculty: f, time: now);
  }

  Map<String, Object?> _attRow(String meetingId, String code, String name, String dept, DateTime t, bool late, String method) => {
        'meetingId': meetingId,
        'facultyCode': code,
        'name': name,
        'department': dept,
        'scanMs': t.millisecondsSinceEpoch,
        'status': late ? 'Late' : 'Present',
        'method': method,
      };

  /// Online meetings: an invited person taps Join and marks themselves.
  /// Returns null if they were already marked.
  Future<MarkOutcome?> joinOnline(Meeting m, {required String code, required String name}) async {
    final c = normalizeCode(code);
    final ref = _att(m.id!).doc(docIdForCode(c));
    try {
      if ((await ref.get()).exists) return null;
    } catch (_) {}
    final f = await getFaculty(c).catchError((Object _) => null);
    final now = DateTime.now();
    final late = now.isAfter(m.lateCutoff);
    final batch = _fs.batch()
      ..set(ref, _attRow(m.id!, c, f?.name ?? name, f?.department ?? '', now, late, 'Online'))
      ..update(_meetingRef(m.id!), {'presentCount': FieldValue.increment(1)});
    await _commit(batch.commit());
    return late ? MarkOutcome.late : MarkOutcome.present;
  }

  Future<void> removeAttendance(String meetingId, String code) async {
    final ref = _att(meetingId).doc(docIdForCode(code));
    if (!(await ref.get()).exists) return;
    final batch = _fs.batch()
      ..delete(ref)
      ..update(_meetingRef(meetingId), {'presentCount': FieldValue.increment(-1)});
    await _commit(batch.commit());
  }

  List<AttendanceEntry> _entriesFrom(QuerySnapshot<Map<String, dynamic>> s) =>
      s.docs.map((d) => AttendanceEntry.fromMap(d.data())).toList()
        ..sort((a, b) => a.time.compareTo(b.time));

  /// Live list of everyone marked for one meeting (updates as others scan).
  Stream<List<AttendanceEntry>> attendanceStream(String meetingId) =>
      _att(meetingId).snapshots().map(_entriesFrom);

  Future<List<AttendanceEntry>> attendanceFor(String meetingId) async => _entriesFrom(await _att(meetingId).get());

  /// One person's own mark in a meeting (faculty may read only their own).
  Stream<AttendanceEntry?> myAttendanceStream(String meetingId, String code) => _att(meetingId)
      .doc(docIdForCode(normalizeCode(code)))
      .snapshots()
      .map((d) => d.exists ? AttendanceEntry.fromMap(d.data()!) : null);

  Future<AttendanceEntry?> _myEntry(String meetingId, String code) async {
    try {
      final d = await _att(meetingId).doc(docIdForCode(code)).get();
      return d.exists ? AttendanceEntry.fromMap(d.data()!) : null;
    } catch (_) {
      return null;
    }
  }

  /// HOD: their department, from their own faculty record.
  Future<String> myDepartment() async {
    final c = viewer?.code ?? '';
    if (c.isEmpty) return '';
    try {
      return (await getFaculty(c))?.department ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Every attendance mark (admin / management only; used by Download all data).
  Future<List<AttendanceEntry>> allAttendance() async => _entriesFrom(await _fs.collectionGroup('att').get());

  /// Attendance of all these meetings (admin/management read it in one go).
  Future<List<AttendanceEntry>> _attendanceOf(List<Meeting> meetings) async {
    if (viewer?.viewAll ?? false) {
      final ids = {for (final m in meetings) m.id};
      final all = _entriesFrom(await _fs.collectionGroup('att').get());
      return [for (final e in all) if (ids.contains(e.meetingId)) e];
    }
    // Lists this user may not read (not host, not principal) are skipped.
    final parts = await Future.wait([
      for (final m in meetings) attendanceFor(m.id!).catchError((Object _) => <AttendanceEntry>[]),
    ]);
    return [for (final p in parts) ...p];
  }

  /// Attendance % per faculty member, counting only meetings they were invited to.
  Future<List<FacultySummary>> facultySummary() async {
    var faculty = await allFaculty();
    if (viewer?.role == 'hod') {
      final dept = await myDepartment();
      faculty = [for (final f in faculty) if (f.department.trim() == dept.trim()) f];
    }
    final now = DateTime.now();
    final meetings = [for (final m in await allMeetings()) if (!m.start.isAfter(now)) m];
    final all = await _attendanceOf(meetings);
    final attended = <String, int>{};
    final late = <String, int>{};
    for (final e in all) {
      attended[e.code] = (attended[e.code] ?? 0) + 1;
      if (e.status == 'Late') late[e.code] = (late[e.code] ?? 0) + 1;
    }
    final out = <FacultySummary>[];
    for (final f in faculty) {
      final total = meetings.where((m) => m.invites(f.code)).length;
      if (total == 0 && !(viewer?.viewAll ?? false)) continue; // not in any meeting this user can see
      out.add(FacultySummary(f, attended[f.code] ?? 0, late[f.code] ?? 0, total));
    }
    return out;
  }

  /// Everything the Dashboard needs, in one go.
  Future<DashboardData> dashboard() async {
    final results = await Future.wait([allMeetings(), allFaculty()]);
    final meetings = results[0] as List<Meeting>;
    var faculty = results[1] as List<Faculty>;
    if (!(viewer?.viewAll ?? false)) {
      faculty = [for (final f in faculty) if (meetings.any((m) => m.invites(f.code) && m.invitees.isNotEmpty)) f];
    }
    if (viewer?.role == 'hod') {
      final dept = await myDepartment();
      faculty = [for (final f in faculty) if (f.department.trim() == dept.trim()) f];
    }
    return DashboardData(meetings, faculty, await _attendanceOf(meetings));
  }

  // ---------------- One-time copy to private meetings ----------------

  /// Old meetings (before private meetings) have no host or invite list.
  /// The admin's app copies them once: host = admin, invited = every faculty
  /// member, and their attendance and photos move under the meeting.
  Future<int> migrateOldMeetings({required String adminUid, required String adminName}) async {
    final flag = _fs.collection('config').doc('migration');
    final f = await flag.get();
    if (f.exists && f.data()?['privateMeetings'] == true) return 0;
    final faculty = [for (final x in await allFaculty()) x.code];
    final old = (await _meetings.get()).docs.where((d) => !(d.data().containsKey('hostUid'))).toList();
    var n = 0;
    for (final d in old) {
      final rows = await _attendance.where('meetingId', isEqualTo: d.id).get();
      final photos = await _meetingPhotos.where('meetingId', isEqualTo: d.id).get();
      final writes = <void Function(WriteBatch)>[
        for (final r in rows.docs)
          (b) => b.set(_att(d.id).doc(docIdForCode((r.data()['facultyCode'] as String?) ?? r.id)), r.data()),
        for (final p in photos.docs) (b) => b.set(_meetingRef(d.id).collection('mphotos').doc(p.id), p.data()),
      ];
      for (var i = 0; i < writes.length; i += 400) {
        final batch = _fs.batch();
        for (final w in writes.skip(i).take(400)) {
          w(batch);
        }
        await batch.commit();
      }
      await _meetingRef(d.id).update({
        'hostUid': adminUid,
        'hostName': adminName,
        'type': 'custom',
        'invitees': faculty,
        'mode': 'in_person',
        'presentCount': rows.docs.length,
      });
      n++;
    }
    await flag.set({'privateMeetings': true, 'byUid': adminUid, 'ms': DateTime.now().millisecondsSinceEpoch});
    return n;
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

  CollectionReference<Map<String, dynamic>> get _meetingPhotos => _fs.collection('meetingPhotos'); // old
  CollectionReference<Map<String, dynamic>> _mphotos(String meetingId) => _meetingRef(meetingId).collection('mphotos');

  Stream<List<MeetingPhoto>> meetingPhotosStream(String meetingId) => _mphotos(meetingId)
      .snapshots()
      .map((s) => s.docs.map(MeetingPhoto.fromDoc).toList()..sort((a, b) => a.taken.compareTo(b.taken)));

  Future<void> addMeetingPhoto(MeetingPhoto p) async {
    await _commit(_mphotos(p.meetingId).doc().set(p.toMap()));
  }

  Future<void> deleteMeetingPhoto(MeetingPhoto p) async {
    await _commit(_mphotos(p.meetingId).doc(p.id).delete());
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
  /// Meetings this person was invited to, newest first, with their status.
  Future<List<HistoryRow>> historyFor(String code) async {
    final c = normalizeCode(code);
    final meetings = [for (final m in await allMeetings()) if (m.invites(c)) m];
    final List<AttendanceEntry> mine;
    if (c == normalizeCode(viewer?.code ?? '') && !(viewer?.seesOthers ?? false)) {
      // Faculty read only their own mark in each meeting.
      mine = [for (final e in await Future.wait([for (final m in meetings) _myEntry(m.id!, c)])) if (e != null) e];
    } else {
      mine = [for (final e in await _attendanceOf(meetings)) if (e.code == c) e];
    }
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
  final bool done; // action completed (for the Action Taken Report)
  final String doneNote; // what was done

  const MinutesItem({
    required this.title,
    this.discussion = '',
    this.decision = '',
    this.actionCode = '',
    this.actionName = '',
    this.due,
    this.done = false,
    this.doneNote = '',
  });

  bool get hasAction => actionName.isNotEmpty;

  MinutesItem copyWith({
    String? title,
    String? discussion,
    String? decision,
    String? actionCode,
    String? actionName,
    DateTime? due,
    bool clearDue = false,
    bool? done,
    String? doneNote,
  }) =>
      MinutesItem(
        title: title ?? this.title,
        discussion: discussion ?? this.discussion,
        decision: decision ?? this.decision,
        actionCode: actionCode ?? this.actionCode,
        actionName: actionName ?? this.actionName,
        due: clearDue ? null : (due ?? this.due),
        done: done ?? this.done,
        doneNote: doneNote ?? this.doneNote,
      );

  Map<String, Object?> toMap() => {
        'title': title,
        'discussion': discussion,
        'decision': decision,
        'actionCode': actionCode,
        'actionName': actionName,
        'dueMs': due?.millisecondsSinceEpoch,
        'done': done,
        'doneNote': doneNote,
      };

  factory MinutesItem.fromMap(Map<String, dynamic> m) => MinutesItem(
        title: (m['title'] as String?) ?? '',
        discussion: (m['discussion'] as String?) ?? '',
        decision: (m['decision'] as String?) ?? '',
        actionCode: (m['actionCode'] as String?) ?? '',
        actionName: (m['actionName'] as String?) ?? '',
        due: m['dueMs'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['dueMs'] as num).toInt()),
        done: m['done'] == true,
        doneNote: (m['doneNote'] as String?) ?? '',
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
