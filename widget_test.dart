import 'dart:convert';
import 'dart:typed_data';

import 'package:faculty_attendance/actions.dart';
import 'package:faculty_attendance/csv_utils.dart';
import 'package:faculty_attendance/doi.dart';
import 'package:faculty_attendance/institution.dart';
import 'package:faculty_attendance/login_log.dart';
import 'package:faculty_attendance/campus_photo.dart';
import 'package:image/image.dart' as img;
import 'package:faculty_attendance/naac.dart';
import 'package:faculty_attendance/research_profile.dart';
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
    expect(typesFor('hod').map((t) => t.id), ['hod_faculty', 'one_to_one', 'custom']);
    expect(typesFor('principal').map((t) => t.id), ['principal_hod', 'one_to_one', 'custom']);
    expect(typesFor('management').map((t) => t.id), ['mgmt_all', 'mgmt_hod', 'one_to_one', 'custom']);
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

  test('DOI is found in links and text', () {
    expect(normalizeDoi('https://doi.org/10.1016/j.matpr.2024.01.123'), '10.1016/j.matpr.2024.01.123');
    expect(normalizeDoi('doi: 10.1109/ACCESS.2023.1234567.'), '10.1109/ACCESS.2023.1234567');
    expect(normalizeDoi('not a doi'), isNull);
  });

  test('CrossRef record fills the publication', () {
    final d = parseCrossref('10.1/x', {
      'type': 'journal-article',
      'title': ['Modelling of a <i>DC</i> motor'],
      'author': [
        {'given': 'A', 'family': 'Kumar'},
        {'given': 'B', 'family': 'Devi'},
      ],
      'container-title': ['Journal of Control'],
      'published-print': {
        'date-parts': [
          [2024, 3]
        ]
      },
      'volume': '12',
      'issue': '3',
      'page': '101-110',
      'ISSN': ['1234-5678'],
    });
    expect(d.title, 'Modelling of a DC motor');
    expect(d.authors, 'A Kumar, B Devi');
    expect(d.venue, 'Journal of Control');
    expect(d.year, 2024);
    expect(d.number, 'Vol 12(3), pp 101-110, ISSN 1234-5678');
    expect(d.type, 'Journal paper');
    expect(parseCrossref('10.1/y', {'type': 'proceedings-article'}).type, 'Conference paper');
  });

  test('CrossRef gives the college and ORCID of each author', () {
    final d = parseCrossref('10.1234/x', {
      'author': [
        {
          'given': 'S.',
          'family': 'Saju',
          'ORCID': 'http://orcid.org/0000-0002-1825-0097',
          'affiliation': [
            {'name': 'Dept of Biomedical Engineering, KIT'}
          ],
        },
        {'given': 'B', 'family': 'Devi', 'affiliation': <Object>[]},
        {'name': 'Sensor Study Group'},
      ],
    });
    expect(d.authors, 'S. Saju, B Devi, Sensor Study Group');
    expect(d.authorList.first.affiliation, 'Dept of Biomedical Engineering, KIT');
    expect(d.authorList.first.orcid, '0000-0002-1825-0097');
    expect(d.authorList[1].affiliation, '');

    final p = Publication(ownerUid: 'u', ownerName: 'A', title: 'T', year: 2026, authorDetails: d.authorList);
    final back = Publication.fromMap('1', Map<String, dynamic>.from(p.toMap()));
    expect(back.authorDetails.first.orcid, '0000-0002-1825-0097');
    expect(Publication.fromMap('2', {'title': 'Old record'}).authorDetails, isEmpty);
  });

  test('author names are matched with faculty names', () {
    expect(maybeSamePerson('Saju S', 'Dr. S. Saju'), isTrue);
    expect(maybeSamePerson('Saju', 'S. Saju'), isTrue);
    expect(maybeSamePerson('Anita Kumar', 'A. Kumar'), isTrue);
    expect(maybeSamePerson('A Kumar', 'B Kumar'), isFalse);
    expect(maybeSamePerson('Anita Kumar', 'Arun Kumar'), isFalse);
    expect(maybeSamePerson('Kumar', 'Arun Kumar'), isFalse);
    expect(maybeSamePerson('S', 'S'), isFalse);
  });

  test('the same DOI is found in different forms', () {
    expect(sameDoi('https://doi.org/10.1016/J.X.2024.1', '10.1016/j.x.2024.1'), isTrue);
    expect(sameDoi('10.1016/j.x.2024.1', '10.1016/j.x.2024.2'), isFalse);
    expect(sameDoi('', ''), isFalse);
  });

  test('papers are read from an ORCID page', () {
    Map<String, Object?> work(String type, String title, List<List<String>> ids, {String? year}) => {
          'type': type,
          'title': {
            'title': {'value': title}
          },
          'journal-title': {'value': 'Journal of Control'},
          'publication-date': year == null
              ? null
              : {
                  'year': {'value': year}
                },
          'external-ids': {
            'external-id': [
              for (final i in ids) {'external-id-type': i[0], 'external-id-value': i[1], 'external-id-relationship': i[2]}
            ]
          },
        };
    final list = parseOrcidWorks({
      'group': [
        {
          'work-summary': [
            work('journal-article', 'Paper one', [
              ['issn', '1234-5678', 'part-of'],
              ['doi', 'https://doi.org/10.1016/J.X.2024.1', 'self'],
            ], year: '2024')
          ]
        },
        {
          'work-summary': [
            work('book-chapter', 'A chapter', [
              ['doi', '10.1007/978-1', 'part-of']
            ])
          ]
        },
        {
          'work-summary': [work('data-set', 'Some data', [], year: '2023')]
        },
        {'work-summary': <Object>[]},
      ]
    });
    expect(list.map((p) => p.title), ['Paper one', 'A chapter']);
    expect(list.first.doi, '10.1016/J.X.2024.1');
    expect(list.first.year, 2024);
    expect(list.first.venue, 'Journal of Control');
    expect(list.last.doi, ''); // the DOI of the whole book is not the chapter's
    expect(list.last.year, isNull);
    expect(parseOrcidWorks({}), isEmpty);
  });

  test('papers from OpenAlex are joined without repeats', () {
    final oa = parseOpenAlexWorks({
      'results': [
        {'display_name': 'Paper one', 'type': 'article', 'doi': 'https://doi.org/10.1016/j.x.2024.1', 'publication_year': 2024},
        {
          'display_name': 'Conference talk',
          'type': 'article',
          'publication_year': 2025,
          'primary_location': {
            'source': {'display_name': 'ICC', 'type': 'conference'}
          },
        },
        {'display_name': 'A dataset', 'type': 'dataset'},
      ]
    });
    expect(oa.length, 2);
    expect(oa.last.type, 'Conference paper');
    final all = mergeFound(const [FoundPaper(title: 'Paper one', doi: '10.1016/J.X.2024.1', year: 2024)], oa);
    expect(all.map((p) => p.title), ['Conference talk', 'Paper one']); // newest first
    expect(all.last.onOrcid, isTrue);
    expect(all.first.onOrcid, isFalse);
  });

  test('a recorded paper is recognised by DOI, or by title when there is no DOI', () {
    expect(samePaper(doiA: '', titleA: 'Modelling of a DC-Motor.', doiB: '10.1016/x1', titleB: 'Modelling of a <i>DC</i> motor'), isTrue);
    expect(samePaper(doiA: '10.1016/x1', titleA: 'Editorial', doiB: '10.1016/x2', titleB: 'Editorial'), isFalse);
    expect(samePaper(doiA: '', titleA: '', doiB: '', titleB: ''), isFalse);
  });

  test('handwritten minutes are read into items', () {
    Map<String, dynamic> answer(String text, {String finish = 'STOP'}) => {
          'candidates': [
            {
              'finishReason': finish,
              'content': {
                'parts': [
                  {'text': 'thinking {', 'thought': true},
                  {'text': text},
                ]
              },
            }
          ]
        };
    final r = parseHandwriting(
      answer('```json\n{"chair":"Principal","items":['
          '{"title":"Funding calls","discussion":"DST call was explained.","decision":"Send a proposal.","actionBy":"Saju S","due":"2027-01-12"},'
          '{"title":"","discussion":"","decision":"Buy [?] sensors","actionBy":"Purchase committee","due":"2027-02-31"},'
          '{"title":"","discussion":"","decision":""}],'
          '"otherMatters":"","unclear":["Is it 12 or 17 January?"]}\n```'),
      faculty: const [Faculty(code: 'KIT1', name: 'Dr. S. Saju'), Faculty(code: 'KIT2', name: 'A. Kumar')],
    );
    expect(r.items.length, 2);
    expect(r.items.first.actionCode, 'KIT1');
    expect(r.items.first.due, DateTime(2027, 1, 12, 17));
    expect(r.items.last.actionCode, '');
    expect(r.items.last.actionName, 'Purchase committee');
    expect(r.items.last.due, isNull);
    expect(r.unclear.length, 3); // the question, the linked name and the committee
    expect(() => parseHandwriting(answer('Sorry')), throwsA(isA<String>()));
    expect(() => parseHandwriting(answer('{"items":[]}')), throwsA(isA<String>()));
    expect(() => parseHandwriting(answer('{"items":[', finish: 'MAX_TOKENS')), throwsA(isA<String>()));
    expect(() => parseHandwriting(const {}), throwsA(isA<String>()));
  });

  test('reading handwriting never replaces what is already typed', () {
    const read = ReadMinutes(chair: 'HOD', items: [
      MinutesItem(title: 'Funding Calls', decision: 'Send a proposal.'),
      MinutesItem(title: 'Patents', decision: 'File two.'),
    ]);
    const now = MeetingMinutes(chair: 'Principal', otherMatters: 'Tea', items: [
      MinutesItem(title: 'Funding calls'),
      MinutesItem(title: 'Patents', decision: 'Typed by hand'),
      MinutesItem(title: 'AOB'),
    ]);
    final mm = addReadMinutes(now, read);
    expect(mm.chair, 'Principal');
    expect(mm.otherMatters, 'Tea');
    expect(mm.items.map((i) => i.title), ['Funding calls', 'Patents', 'AOB', 'Patents']);
    expect(mm.items.first.decision, 'Send a proposal.');
    expect(mm.items[1].decision, 'Typed by hand');
    final fresh = addReadMinutes(const MeetingMinutes(items: [MinutesItem(title: 'General discussion')]), read);
    expect(fresh.items.length, 2);
    expect(fresh.chair, 'HOD');
  });

  test('NAAC tables count by year', () {
    final projects = [
      Project(ownerUid: 'u', ownerName: 'A', title: 'P1', status: 'Sanctioned', amountLakh: 10, start: DateTime(2025, 7, 1), end: DateTime(2027, 7, 1)),
      Project(ownerUid: 'u', ownerName: 'A', title: 'P2', status: 'Submitted', amountLakh: 5, start: DateTime(2025, 8, 1)),
      Project(ownerUid: 'u', ownerName: 'A', title: 'P3', status: 'Completed', amountLakh: 2.5, start: DateTime(2025, 3, 1)),
    ];
    final pubs = [
      const Publication(ownerUid: 'u', ownerName: 'A', title: 'J1', year: 2025, number: 'Vol 1, ISSN 2345-678X'),
      const Publication(ownerUid: 'u', ownerName: 'A', title: 'C1', type: 'Conference paper', year: 2025),
      const Publication(ownerUid: 'u', ownerName: 'A', title: 'Pt', type: 'Patent granted', year: 2024),
    ];
    final d = NaacData.build(projects, pubs, range: const YearRange(2025, 2025), teachers: 4);
    expect(d.grants.map((p) => p.title), ['P1']); // P3 started in AY 2024-25
    expect(d.grantLakh, 10);
    expect(d.journals.length, 1);
    expect(d.papersPerTeacher, '0.25');
    expect(d.booksConf.length, 1);
    expect(d.patents, isEmpty);
    expect(d.journalRows()[1][6], '2345-678X');
    expect(d.grantRows()[1][7], '2 years');
    final all = NaacData.build(projects, pubs, range: const YearRange(2021, 2025), teachers: 4);
    expect(all.grants.length, 2);
    expect(all.patents.length, 1);
  });

  test('action item states', () {
    final now = DateTime(2027, 1, 10, 12);
    final m = Meeting(id: 'm1', title: 'HOD meeting', venue: '', start: DateTime(2027, 1, 1));
    ActionRow row(MinutesItem it, [ActionReport? r]) => ActionRow(m, 0, it, r);
    const base = MinutesItem(title: 'Lab manual', actionCode: 'F1', actionName: 'A Kumar');
    expect(row(base.copyWith(due: DateTime(2027, 1, 9))).stateAt(now), ActionState.overdue);
    expect(row(base.copyWith(due: DateTime(2027, 1, 11))).stateAt(now), ActionState.dueSoon);
    expect(row(base.copyWith(due: DateTime(2027, 2, 11))).stateAt(now), ActionState.open);
    expect(row(base.copyWith(done: true)).stateAt(now), ActionState.done);
    final rep = ActionReport(
        meetingId: 'm1', idx: 0, title: 'Lab manual', hostUid: 'h', byUid: 'u', byCode: 'F1', byName: 'A Kumar',
        done: true, note: 'Sent', at: now);
    expect(row(base, rep).stateAt(now), ActionState.reported);
    expect(row(base, rep).doneNote, 'Sent');
    // A report for an item that was renamed / reordered is ignored.
    expect(row(base.copyWith(title: 'Other'), rep).stateAt(now), ActionState.open);
  });

  test('institution settings', () {
    expect(Institution.fromMap(null).short, 'KIT');
    expect(Institution.fromMap(null).usesBuiltInLetterhead, isTrue);
    final i = Institution.fromMap({'name': 'ABC College of Engineering', 'short': 'ABC', 'city': 'Salem'});
    expect(i.usesBuiltInLetterhead, isFalse);
    expect(i.letterheadLabel, 'ABC letterhead');
    expect(i.fullAddress, 'Salem');
  });

  test('research profile helpers', () {
    expect(normalizeOrcid('https://orcid.org/0000-0002-1825-0097'), '0000-0002-1825-0097');
    expect(normalizeOrcid('0000 0002 1694 233X'), '0000-0002-1694-233X');
    expect(normalizeOrcid('12345'), isNull);
    expect(normalizeScopusId('https://www.scopus.com/authid/detail.uri?authorId=57212345678'), '57212345678');
    expect(parseCount('1,234'), 1234);
    expect(parseCount(''), isNull);
    final s = parseOpenAlexAuthor({
      'cited_by_count': 321,
      'works_count': 25,
      'summary_stats': {'h_index': 9, 'i10_index': 7},
      'ids': {'scopus': 'http://www.scopus.com/inward/authorDetails.url?authorID=57212345678&partnerID=MN8TOARS'},
    });
    expect(s.citations, 321);
    expect(s.hIndex, 9);
    expect(s.i10, 7);
    expect(s.scopusId, '57212345678');
    final p = ResearchProfile(ownerUid: 'u', ownerName: 'A', scholarCitations: 400, scopusCitations: 250, scopusH: 8, scholarH: 10,
        updated: DateTime(2026, 1, 1));
    expect(p.bestCitations, 400);
    expect(p.bestH, 10);
    expect(p.isStale(DateTime(2026, 12, 22)), isTrue);
    expect(p.isStale(DateTime(2026, 3, 1)), isFalse);
    expect(ResearchProfile.fromMap(p.toMap()).scholarCitations, 400);
    expect(profileRows([p])[1][1], 'A');
  });

  test('research dashboard numbers by source', () {
    const a = ResearchProfile(ownerUid: 'a', ownerName: 'A', scopusCitations: 100, scopusH: 5, scholarCitations: 200, scholarH: 8);
    const b = ResearchProfile(ownerUid: 'b', ownerName: 'B', scholarCitations: 50, scholarH: 4);
    const c = ResearchProfile(ownerUid: 'c', ownerName: 'C', orcid: '0000-0002-1825-0097');
    expect(b.citationsFrom(ProfileSource.scopus), isNull);
    expect(a.citationsFrom(ProfileSource.best), 200);
    expect(c.citationsFrom(ProfileSource.best), isNull);
    expect(c.hFrom(ProfileSource.best), isNull);
    expect(totalCitations(const [a, b, c], ProfileSource.best), 250);
    expect(totalCitations(const [a, b, c], ProfileSource.scopus), 100);
    expect(averageH(const [a, b, c], ProfileSource.scholar), 6);
    expect(averageH(const [], ProfileSource.best), 0);
    expect([0, 4, 5, 9, 10, 14, 15, 40].map(hBand), [0, 0, 1, 1, 2, 2, 3, 3]);
  });

  test('Scopus author answer', () {
    final s = parseScopusAuthor({
      'author-retrieval-response': [
        {
          'coredata': {'citation-count': '512', 'cited-by-count': '480', 'document-count': '37', 'orcid': '0000-0002-1825-0097'},
          'h-index': '11',
          'author-profile': {
            'preferred-name': {'given-name': 'Saju', 'surname': 'S'}
          },
        }
      ]
    });
    expect(s.citations, 512);
    expect(s.hIndex, 11);
    expect(s.documents, 37);
    expect(s.name, 'Saju S');
    expect(s.orcid, '0000-0002-1825-0097');
    const p = ResearchProfile(ownerUid: 'u', ownerName: 'A', scopusId: '57212345678');
    final q = p.withScopus(s);
    expect(q.scopusCitations, 512);
    expect(q.scopusDocs, 37);
    expect(q.orcid, '0000-0002-1825-0097');
    expect(() => parseScopusAuthor({}), throwsA(isA<String>()));
  });

  test('change of host: invite list and history', () {
    expect(inviteesAfterHostChange(['B', 'C'], newHostCode: 'B', oldHostCode: 'A'), ['A', 'C']);
    expect(inviteesAfterHostChange(['B'], newHostCode: 'B', oldHostCode: ''), <String>[]);
    const h = HostChange(fromName: 'Dr. K. Mani', toName: 'Saju S', toUid: 'u2', byName: 'Dr. K. Mani', reason: 'Leave', ms: 5);
    final back = HostChange.fromMap(Map<String, dynamic>.from(h.toMap()));
    expect(back.toName, 'Saju S');
    expect(back.reason, 'Leave');
    expect(back.ms, 5);
    expect(meetingType('one_to_one').label, startsWith('One-to-one'));
    expect(typesFor('hod').any((t) => t.id == 'one_to_one'), isTrue);
    expect(typesFor('faculty'), isEmpty);
  });

  test('free Jitsi link', () {
    final a = newJitsiLink(), b = newJitsiLink();
    expect(a, startsWith('https://meet.jit.si/CoordiNet-'));
    expect(a.length, 'https://meet.jit.si/CoordiNet-'.length + 12);
    expect(a == b, isFalse);
    expect(isJitsiLink(a), isTrue);
    expect(isJitsiLink('https://meet.google.com/abc'), isFalse);
  });

  test('login activity: online, last seen and duration', () {
    final now = DateTime(2026, 12, 22, 10, 0);
    final inMs = DateTime(2026, 12, 22, 9, 2).millisecondsSinceEpoch;
    final open = LoginSession(id: 'a', uid: 'u', name: 'M', inMs: inMs, lastSeenMs: DateTime(2026, 12, 22, 9, 58).millisecondsSinceEpoch);
    expect(open.isOnline(now), isTrue);
    expect(loginDurationText(open.length), '56 m');
    final closed = LoginSession(id: 'b', uid: 'u', name: 'M', inMs: inMs, lastSeenMs: DateTime(2026, 12, 22, 9, 30).millisecondsSinceEpoch);
    expect(closed.isOnline(now), isFalse);
    final out = LoginSession(id: 'c', uid: 'u', name: 'M', inMs: inMs, outMs: DateTime(2026, 12, 22, 11, 37).millisecondsSinceEpoch);
    expect(out.isOnline(now), isFalse);
    expect(loginDurationText(out.length), '2 h 35 m');
    expect(loginDurationText(Duration.zero), 'under 1 m');
    expect(LoginSession.fromMap('x', {'uid': 'u', 'name': 'N', 'inMs': 5}).platform, '');
  });

  test('college photo is shrunk to fit one document', () {
    final big = img.Image(width: 2400, height: 1600);
    img.fill(big, color: img.ColorRgb8(30, 120, 200));
    final out = shrinkCampusPhoto(Uint8List.fromList(img.encodePng(big)));
    final back = img.decodeJpg(out)!;
    expect(back.width, 1080);
    expect(back.height, 720);
    expect(out.length, lessThan(600 * 1024));
    expect(() => shrinkCampusPhoto(Uint8List.fromList([1, 2, 3])), throwsA(isA<String>()));
  });
}
