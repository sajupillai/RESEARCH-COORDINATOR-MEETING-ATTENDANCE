import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'qr_parser.dart';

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
        code: m['code'] as String,
        name: (m['name'] as String?) ?? '',
        department: (m['department'] as String?) ?? '',
        phone: (m['phone'] as String?) ?? '',
      );
}

class Meeting {
  final int? id;
  final String title;
  final String venue;
  final DateTime start;
  final int lateAfterMinutes; // scans after start + this are marked "Late"
  final int presentCount; // filled in by list queries

  const Meeting({
    this.id,
    required this.title,
    this.venue = '',
    required this.start,
    this.lateAfterMinutes = 10,
    this.presentCount = 0,
  });

  DateTime get lateCutoff => start.add(Duration(minutes: lateAfterMinutes));

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'title': title,
        'venue': venue,
        'start_ms': start.millisecondsSinceEpoch,
        'late_after_min': lateAfterMinutes,
      };

  factory Meeting.fromMap(Map<String, Object?> m) => Meeting(
        id: m['id'] as int,
        title: m['title'] as String,
        venue: (m['venue'] as String?) ?? '',
        start: DateTime.fromMillisecondsSinceEpoch(m['start_ms'] as int),
        lateAfterMinutes: (m['late_after_min'] as int?) ?? 10,
        presentCount: (m['present_count'] as int?) ?? 0,
      );
}

class AttendanceEntry {
  final String code;
  final String name;
  final String department;
  final DateTime time;
  final String status; // Present | Late
  final String method; // QR | Manual

  const AttendanceEntry({
    required this.code,
    required this.name,
    required this.department,
    required this.time,
    required this.status,
    required this.method,
  });
}

class FacultySummary {
  final Faculty faculty;
  final int attended;
  final int late;
  final int totalMeetings;

  const FacultySummary(this.faculty, this.attended, this.late, this.totalMeetings);

  double get percent => totalMeetings == 0 ? 0 : attended * 100 / totalMeetings;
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

  Database? _db;

  Future<Database> get db async => _db ??= await _open();

  Future<Database> _open() async {
    final path = p.join(await getDatabasesPath(), 'faculty_attendance.db');
    return openDatabase(
      path,
      version: 1,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE faculty(
            code TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            department TEXT,
            phone TEXT
          )''');
        await db.execute('''
          CREATE TABLE meetings(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            venue TEXT,
            start_ms INTEGER NOT NULL,
            late_after_min INTEGER NOT NULL DEFAULT 10
          )''');
        await db.execute('''
          CREATE TABLE attendance(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            meeting_id INTEGER NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
            faculty_code TEXT NOT NULL,
            scan_ms INTEGER NOT NULL,
            status TEXT NOT NULL,
            method TEXT NOT NULL,
            UNIQUE(meeting_id, faculty_code)
          )''');
      },
    );
  }

  // ---------------- Faculty ----------------

  Future<List<Faculty>> allFaculty({String search = ''}) async {
    final d = await db;
    final q = '%${search.trim()}%';
    final rows = search.trim().isEmpty
        ? await d.query('faculty', orderBy: 'name COLLATE NOCASE')
        : await d.query('faculty',
            where: 'code LIKE ? OR name LIKE ? OR department LIKE ?',
            whereArgs: [q, q, q],
            orderBy: 'name COLLATE NOCASE');
    return rows.map(Faculty.fromMap).toList();
  }

  Future<Faculty?> getFaculty(String code) async {
    final d = await db;
    final rows = await d.query('faculty',
        where: 'code = ?', whereArgs: [normalizeCode(code)], limit: 1);
    return rows.isEmpty ? null : Faculty.fromMap(rows.first);
  }

  Future<void> saveFaculty(Faculty f) async {
    final d = await db;
    await d.insert(
      'faculty',
      Faculty(
        code: normalizeCode(f.code),
        name: f.name.trim(),
        department: f.department.trim(),
        phone: f.phone.trim(),
      ).toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteFaculty(String code) async {
    final d = await db;
    await d.delete('faculty', where: 'code = ?', whereArgs: [code]);
  }

  /// Bulk insert/update. Returns number of rows saved.
  Future<int> importFaculty(List<Faculty> list) async {
    final d = await db;
    final batch = d.batch();
    for (final f in list) {
      batch.insert(
        'faculty',
        Faculty(
          code: normalizeCode(f.code),
          name: f.name.trim(),
          department: f.department.trim(),
          phone: f.phone.trim(),
        ).toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
    return list.length;
  }

  // ---------------- Meetings ----------------

  Future<List<Meeting>> allMeetings() async {
    final d = await db;
    final rows = await d.rawQuery('''
      SELECT m.*, (SELECT COUNT(*) FROM attendance a WHERE a.meeting_id = m.id) AS present_count
      FROM meetings m ORDER BY m.start_ms DESC''');
    return rows.map(Meeting.fromMap).toList();
  }

  Future<Meeting> getMeeting(int id) async {
    final d = await db;
    final rows = await d.rawQuery('''
      SELECT m.*, (SELECT COUNT(*) FROM attendance a WHERE a.meeting_id = m.id) AS present_count
      FROM meetings m WHERE m.id = ?''', [id]);
    return Meeting.fromMap(rows.first);
  }

  Future<int> saveMeeting(Meeting m) async {
    final d = await db;
    if (m.id == null) return d.insert('meetings', m.toMap());
    await d.update('meetings', m.toMap(), where: 'id = ?', whereArgs: [m.id]);
    return m.id!;
  }

  Future<void> deleteMeeting(int id) async {
    final d = await db;
    await d.delete('meetings', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------- Attendance ----------------

  Future<MarkResult> markAttendance(Meeting m, String rawCode,
      {String method = 'QR'}) async {
    final code = normalizeCode(rawCode);
    final d = await db;
    final f = await getFaculty(code);
    if (f == null) return MarkResult(MarkOutcome.unknown, code);

    final existing = await d.query('attendance',
        where: 'meeting_id = ? AND faculty_code = ?',
        whereArgs: [m.id, code],
        limit: 1);
    if (existing.isNotEmpty) {
      return MarkResult(MarkOutcome.duplicate, code,
          faculty: f,
          time: DateTime.fromMillisecondsSinceEpoch(
              existing.first['scan_ms'] as int));
    }

    final now = DateTime.now();
    final late = now.isAfter(m.lateCutoff);
    await d.insert('attendance', {
      'meeting_id': m.id,
      'faculty_code': code,
      'scan_ms': now.millisecondsSinceEpoch,
      'status': late ? 'Late' : 'Present',
      'method': method,
    });
    return MarkResult(late ? MarkOutcome.late : MarkOutcome.present, code,
        faculty: f, time: now);
  }

  Future<void> removeAttendance(int meetingId, String code) async {
    final d = await db;
    await d.delete('attendance',
        where: 'meeting_id = ? AND faculty_code = ?',
        whereArgs: [meetingId, code]);
  }

  Future<List<AttendanceEntry>> attendanceFor(int meetingId) async {
    final d = await db;
    final rows = await d.rawQuery('''
      SELECT a.faculty_code, a.scan_ms, a.status, a.method,
             COALESCE(f.name, '(removed)') AS name, COALESCE(f.department, '') AS department
      FROM attendance a LEFT JOIN faculty f ON f.code = a.faculty_code
      WHERE a.meeting_id = ? ORDER BY a.scan_ms''', [meetingId]);
    return rows
        .map((r) => AttendanceEntry(
              code: r['faculty_code'] as String,
              name: r['name'] as String,
              department: r['department'] as String,
              time: DateTime.fromMillisecondsSinceEpoch(r['scan_ms'] as int),
              status: r['status'] as String,
              method: r['method'] as String,
            ))
        .toList();
  }

  Future<List<Faculty>> absentFor(int meetingId) async {
    final d = await db;
    final rows = await d.rawQuery('''
      SELECT * FROM faculty f
      WHERE f.code NOT IN (SELECT faculty_code FROM attendance WHERE meeting_id = ?)
      ORDER BY f.name COLLATE NOCASE''', [meetingId]);
    return rows.map(Faculty.fromMap).toList();
  }

  Future<List<FacultySummary>> facultySummary() async {
    final d = await db;
    final total = Sqflite.firstIntValue(
            await d.rawQuery('SELECT COUNT(*) FROM meetings')) ??
        0;
    final rows = await d.rawQuery('''
      SELECT f.*,
        (SELECT COUNT(*) FROM attendance a WHERE a.faculty_code = f.code) AS attended,
        (SELECT COUNT(*) FROM attendance a WHERE a.faculty_code = f.code AND a.status = 'Late') AS late
      FROM faculty f ORDER BY f.name COLLATE NOCASE''');
    return rows
        .map((r) => FacultySummary(Faculty.fromMap(r), r['attended'] as int,
            r['late'] as int, total))
        .toList();
  }
}
