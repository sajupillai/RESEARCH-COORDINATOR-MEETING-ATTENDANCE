import 'package:faculty_attendance/csv_utils.dart';
import 'package:faculty_attendance/db.dart';
import 'package:faculty_attendance/qr_parser.dart';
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
    expect(attendanceId('m1', 'KCE/123'), 'm1_KCE%2F123');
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

  test('funding call days left and open/closed', () {
    final n = DateTime.now();
    final soon = FundingCall(agency: 'DST', title: 'X', deadline: DateTime(n.year, n.month, n.day + 3, 23, 59));
    expect(soon.daysLeft, 3);
    expect(soon.isOpen, isTrue);
    final past = FundingCall(agency: 'DST', title: 'Y', deadline: n.subtract(const Duration(days: 2)));
    expect(past.isOpen, isFalse);
    expect(soon.toMap()['agency'], 'DST');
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
}
