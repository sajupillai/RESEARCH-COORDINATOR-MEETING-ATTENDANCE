import 'dart:convert';
import 'dart:typed_data';

import 'package:faculty_attendance/csv_utils.dart';
import 'package:faculty_attendance/db.dart';
import 'package:faculty_attendance/screens/funding_import.dart';
import 'package:faculty_attendance/screens/minutes_screen.dart';
import 'package:faculty_attendance/qr_parser.dart';
import 'package:faculty_attendance/session.dart';
import 'package:faculty_attendance/rnd.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('plain faculty code', () {
    expect(extractFacultyCode(' fac1023 '), 'FAC1023');
  });

  test('URL with query parameter', () {
    expect(extractFacultyCode('https://college.edu/verify?code=FAC1023'), 'FAC1023');
    expect(extractFacultyCode('https://college.edu/v?EmpID=1023'), '1023');
  });

  test('URL path', () {
    expect(extractFacultyCode('https://college.edu/staff/FAC1023'), 'FAC1023');
  });

  test('labelled multi-line text', () {
    expect(extractFacultyCode('Name: Dr. A Kumar\nEmp Code: FAC1023\nDept: CSE'), 'FAC1023');
    expect(extractFacultyCode('Faculty Code - KCE/123'), 'KCE/123');
  });

  test('separated fields', () {
    expect(extractFacultyCode('FAC1023|Dr. A Kumar|CSE'), 'FAC1023');
  });

  test('faculty codes with "/" make valid Firestore document ids', () {
    expect(docIdForCode('kce/123'), 'KCE%2F123');
    expect(docIdForCode(' fac1 '), 'FAC1');
  });

  test('editing minutes keeps the rest of the meeting', () {
    final m = Meeting(id: 'm1', title: 'RC', start: DateTime(2026, 12, 20, 15), agenda: 'A');
    final e = m.copyWith(minutes: 'Approved');
    expect(e.id, 'm1');
    expect(e.agenda, 'A');
    expect(e.minutes, 'Approved');
    expect(e.toMap()['startMs'], m.toMap()['startMs']);
  });

  test('funding call days left, open/closed and always open', () {
    final n = DateTime.now();
    final soon = FundingCall(agency: 'DST', title: 'X', deadline: DateTime(n.year, n.month, n.day + 3, 23, 59));
    expect(soon.daysLeft, 3);
    expect(soon.isOpen, isTrue);
    final past = FundingCall(agency: 'DST', title: 'Y', deadline: n.subtract(const Duration(days: 2)));
    expect(past.isOpen, isFalse);
    const always = FundingCall(agency: 'BIRAC', title: 'ETA');
    expect(always.alwaysOpen, isTrue);
    expect(always.isOpen, isTrue);
    expect(always.daysLeft, isNull);
    expect(always.toMap()['alwaysOpen'], isTrue);
    final list = [always, past, soon]..sort(AppDb.compareCalls);
    expect(list.map((c) => c.title), ['Y', 'X', 'ETA']);
  });

  test('deadline formats from the KIT call list are understood', () {
    DateTime? d(String s) => parseDeadline(s).date;
    expect(d('11.12.2026'), DateTime(2026, 12, 11, 23, 59));
    expect(d('16-12-2026'), DateTime(2026, 12, 16, 23, 59));
    expect(d('31/07/2027'), DateTime(2027, 7, 31, 23, 59));
    expect(d('22 December 2026'), DateTime(2026, 12, 22, 23, 59));
    expect(d('31st Jan 2027.'), DateTime(2027, 1, 31, 23, 59));
    expect(d('Jan. 20, 2027'), DateTime(2027, 1, 20, 23, 59));
    expect(d('4 March 2027'), DateTime(2027, 3, 4, 23, 59));
    expect(d('26.2.2027'), DateTime(2027, 2, 26, 23, 59));
    expect(d('#serial:46387'), DateTime(2026, 12, 31, 23, 59));
    final range = parseDeadline('20.04.2027 to 23-09-2027');
    expect(range.date, DateTime(2027, 9, 23, 23, 59));
    expect(range.note, 'Opens 20.04.2027');
    for (final s in ['Throughout the year', 'Open / Rolling', 'Always Open', 'open', 'Open for throughout the year']) {
      final p = parseDeadline(s);
      expect(p.date, isNull, reason: s);
      expect(p.unreadable, isFalse, reason: s);
      expect(p.note, '', reason: s);
    }
    expect(parseDeadline('TILL 2031').note, 'TILL 2031');
    expect(parseDeadline('Not specified').date, isNull);
    expect(parseDeadline('soon-ish').unreadable, isTrue);
  });

  test('CSV import finds headings and builds calls', () {
    const csv = 'List of calls\n'
        'SI. No,Funding Agency,Scheme,Deadline,Reference Link\n'
        '1,DST,"CSRI-Post Doctoral Fellowship, 2026",31 December 2026,https://www.dst.gov.in/x\n'
        '2,BIRAC,Extramural Research Grant,Throughout the year,https://birac.nic.in/cfp.php\n'
        '3,ICMR,,20.01.2027,\n';
    final t = parseFundingTable(readCsvTable(Uint8List.fromList(utf8.encode(csv))));
    expect(t.error, isNull);
    expect(t.rows.length, 3);
    expect(t.rows[0].call!.agency, 'DST');
    expect(t.rows[0].call!.title, 'CSRI-Post Doctoral Fellowship, 2026');
    expect(t.rows[0].call!.deadline, DateTime(2026, 12, 31, 23, 59));
    expect(t.rows[0].call!.link, 'https://www.dst.gov.in/x');
    expect(t.rows[1].call!.alwaysOpen, isTrue);
    expect(t.rows[2].call, isNull); // no scheme name
  });

  test('departments list is sorted and distinct', () {
    final list = [
      const Faculty(code: 'A', name: 'a', department: 'ECE'),
      const Faculty(code: 'B', name: 'b', department: 'CSE'),
      const Faculty(code: 'C', name: 'c', department: 'ECE'),
      const Faculty(code: 'D', name: 'd'),
    ];
    expect(departmentsOf(list), ['CSE', 'ECE']);
  });

  test('faculty search matches code, name or department', () {
    const f = Faculty(code: 'FAC1', name: 'Dr. Anita Rao', department: 'CSE');
    expect(f.matches('anita'), isTrue);
    expect(f.matches('cse'), isTrue);
    expect(f.matches('ece'), isFalse);
  });

  test('CSV import skips header and handles quotes/tabs', () {
    final l = parseFacultyCsv(
        'Faculty Code,Name,Department\nFAC1,"Rao, Anita",CSE\nFAC2\tRavi Kumar\tECE');
    expect(l.length, 2);
    expect(l[0].name, 'Rao, Anita');
    expect(l[1].department, 'ECE');
  });

  test('agenda is split into minutes items', () {
    expect(agendaItems('1. Welcome\n2) Funding calls\n\n- Patents\n• AOB\na. Review'),
        ['Welcome', 'Funding calls', 'Patents', 'AOB', 'Review']);
    expect(agendaItems('   '), isEmpty);
  });

  test('minutes text and PDF are generated', () async {
    final m = Meeting(id: 'm1', title: 'RC Meeting', venue: 'Board room', start: DateTime(2026, 12, 18, 10), agenda: '1. Welcome\n2. Funding');
    final d = draftMinutes(m);
    expect(d.items.map((e) => e.title), ['Welcome', 'Funding']);
    final mm = MeetingMinutes(chair: 'Principal', items: [
      d.items[0].copyWith(decision: 'Noted'),
      d.items[1].copyWith(decision: 'Apply to DST – SERB', actionCode: 'F01', actionName: 'Dr. A', due: DateTime(2026, 12, 30)),
    ]);
    const a = MinutesAttendance([], [], []);
    final t = minutesText(m, mm, a);
    expect(t, contains('2. Funding'));
    expect(t, contains('Action: Dr. A, by 30 Dec 2026'));
    final pdf = await minutesPdf(m, mm, a);
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    final back = MeetingMinutes.fromMap(mm.toMap());
    expect(back.items[1].actionCode, 'F01');
  });

  test('meeting types follow the role', () {
    expect(typesFor('hod').map((t) => t.id), ['hod_faculty', 'custom']);
    expect(typesFor('principal').map((t) => t.id), ['principal_hod', 'custom']);
    expect(typesFor('management').map((t) => t.id), ['mgmt_all', 'mgmt_hod', 'custom']);
    expect(typesFor('faculty'), isEmpty);
    expect(typesFor('coordinator').length, kMeetingTypes.length);
    expect(roleName('coordinator'), 'Admin');
    expect(roleName('hod'), 'HOD');
  });

  test('only invited people are expected at a meeting', () {
    final m = Meeting(title: 'x', start: DateTime(2026, 12, 18, 10), invitees: const ['F1', 'F2'], durationMin: 90, mode: 'online');
    expect(m.invites('F1'), isTrue);
    expect(m.invites('F3'), isFalse);
    expect(Meeting(title: 'old', start: DateTime(2026)).invites('F3'), isTrue);
    expect(m.end, DateTime(2026, 12, 18, 11, 30));
    expect(m.isOnline, isTrue);
    expect(m.isInPerson, isFalse);
  });

  test('R&D records survive a save and load', () {
    const p = Project(ownerUid: 'u1', ownerName: 'Dr. A', department: 'EEE', title: 'Smart grid', agency: 'DST', amountLakh: 25.5, status: 'Sanctioned');
    final back = Project.fromMap('x', Map<String, dynamic>.from(p.toMap()));
    expect(back.title, 'Smart grid');
    expect(back.amountLakh, 25.5);
    expect(back.department, 'EEE');
    const pub = Publication(ownerUid: 'u1', ownerName: 'Dr. A', type: 'Patent granted', title: 'Sensor', year: 2026);
    expect(Publication.fromMap('y', Map<String, dynamic>.from(pub.toMap())).isPatent, isTrue);
  });

  test('viewer roles decide who sees others', () {
    expect(const Viewer(uid: 'a', name: 'A', code: 'F1', viewAll: false).seesOthers, isFalse);
    expect(const Viewer(uid: 'a', name: 'A', code: 'F1', viewAll: false, role: 'hod').seesOthers, isTrue);
    expect(const Viewer(uid: 'a', name: 'A', code: 'F1', viewAll: true, role: 'management').seesOthers, isTrue);
  });

  test('attachments and impact factor are kept', () {
    const a = Attachment(id: 'f1', name: 'uc.pdf', mime: 'application/pdf', kind: 'uc', size: 2400000);
    const p = Publication(ownerUid: 'u', ownerName: 'A', title: 'T', year: 2026, impactFactor: 4.632, attachments: [a]);
    final back = Publication.fromMap('x', Map<String, dynamic>.from(p.toMap()));
    expect(back.impactFactor, 4.632);
    expect(back.attachments.single.kind, 'uc');
    expect(a.sizeText, '2.3 MB');
    expect(mimeFor('Front.JPG'), 'image/jpeg');
  });

  test('minutes reference numbers', () {
    expect(formatMinutesRef('KIT', 'HOD-F', 7), 'KIT/HOD-F/007');
    expect(formatMinutesRef('KIT', 'MRM', 123), 'KIT/MRM/123');
    final c = MinutesCodes.fromMap({'prefix': 'KIT', 'tags': {'hod_faculty': 'DEPT'}});
    expect(c.tagFor('hod_faculty'), 'DEPT');
    expect(c.tagFor('principal_hod'), 'P-HOD');
  });

  test('faculty barcode falls back to the code', () {
    const f = Faculty(code: 'KIT123', name: 'A', department: 'EEE');
    expect(f.barcodeValue, 'KIT123');
    final g = Faculty.fromMap({'code': 'KIT124', 'name': 'B', 'barcode': '99887766'});
    expect(g.barcodeValue, '99887766');
  });

  test('academic year runs June to May', () {
    expect(academicYear(DateTime(2026, 6, 1)), '2026-27');
    expect(academicYear(DateTime(2027, 5, 31)), '2026-27');
    expect(academicYear(DateTime(2026, 12, 20)), '2026-27');
    expect(academicYear(DateTime(2026, 3, 1)), '2025-26');
  });

  test('action status is kept in the minutes', () {
    const it = MinutesItem(title: 'Lab upgrade', actionName: 'Dr. A', done: true, doneNote: 'Ordered');
    final back = MinutesItem.fromMap(Map<String, dynamic>.from(it.toMap()));
    expect(back.done, isTrue);
    expect(back.doneNote, 'Ordered');
  });
}
