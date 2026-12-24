// Admin: download all data as one ZIP of spreadsheets (CSV, opens in Excel).
// Attached files (PDFs, photos) are listed but not included, to keep the
// download small; open them from the app.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import 'csv_utils.dart';
import 'db.dart';
import 'download.dart';
import 'research_profile.dart';
import 'rnd.dart';
import 'session.dart';

String _d(DateTime? t) => t == null ? '' : DateFormat('yyyy-MM-dd HH:mm').format(t);

/// Builds the ZIP and opens the share / save sheet. Returns how many records.
Future<int> downloadAllData() async {
  final db = AppDb.instance;
  final users = await Session.instance.allUsers().first;
  final faculty = await db.allFaculty();
  final meetings = await db.allMeetings();
  final att = await db.allAttendance();
  final calls = await db.fundingCallsStream().first;
  final projects = await RndDb.instance.projectsStream().first;
  final pubs = await RndDb.instance.pubsStream().first;
  final profiles = await ResearchDb.instance.allStream().first;
  final byMeeting = {for (final m in meetings) m.id: m};

  final sheets = <String, List<List<Object?>>>{
    '1_App_users.csv': [
      ['Name', 'Email', 'Faculty code', 'Role'],
      for (final u in users) [u.name, u.email, u.facultyCode, roleName(u.role)],
    ],
    '2_Faculty.csv': [
      ['Code', 'Name', 'Department', 'Phone'],
      for (final f in faculty) [f.code, f.name, f.department, f.phone],
    ],
    '3_Meetings.csv': [
      ['Portfolio', 'Title', 'Type', 'Host', 'Start', 'End', 'Mode', 'Venue', 'Online link', 'Invited', 'Present', 'Agenda', 'Minutes'],
      for (final m in meetings)
        [
          m.portfolio == 'rnd' ? 'R&D' : 'Meetings',
          m.title,
          meetingType(m.type).label,
          m.hostName,
          _d(m.start),
          _d(m.end),
          m.mode,
          m.venue,
          m.onlineLink,
          m.invitees.length,
          m.presentCount,
          m.agenda,
          m.minutes,
        ],
    ],
    '4_Attendance.csv': [
      ['Meeting', 'Meeting date', 'Faculty code', 'Name', 'Department', 'Status', 'Marked at', 'How'],
      for (final e in att)
        [
          byMeeting[e.meetingId]?.title ?? e.meetingId,
          _d(byMeeting[e.meetingId]?.start),
          e.code,
          e.name,
          e.department,
          e.status,
          _d(e.time),
          e.method,
        ],
    ],
    '5_Funding_calls.csv': [
      ['Agency', 'Title', 'Deadline', 'Deadline note', 'Amount', 'Link', 'Notes', 'Applying'],
      for (final c in calls)
        [
          c.agency,
          c.title,
          c.deadline == null ? 'Always open' : DateFormat('yyyy-MM-dd').format(c.deadline!),
          c.deadlineNote,
          c.amount,
          c.link,
          c.notes,
          c.applying.values.map((a) => a.name).join('; '),
        ],
    ],
    '6_Projects.csv': [
      ['Faculty', 'Code', 'Department', 'Title', 'Agency', 'Scheme', 'Role', 'Amount (lakh)', 'Status', 'Start', 'End', 'Notes', 'Attached files'],
      for (final p in projects)
        [
          p.ownerName, p.ownerCode, p.department, p.title, p.agency, p.scheme, p.role, p.amountLakh, p.status,
          p.start == null ? '' : DateFormat('yyyy-MM-dd').format(p.start!),
          p.end == null ? '' : DateFormat('yyyy-MM-dd').format(p.end!),
          p.notes,
          p.attachments.map((a) => a.name).join('; '),
        ],
    ],
    '7_Publications_patents.csv': [
      ['Faculty', 'Code', 'Department', 'Type', 'Title', 'Authors', 'Journal / conference / office', 'Year', 'Indexing', 'Impact factor', 'Number', 'Link', 'Attached files'],
      for (final p in pubs)
        [
          p.ownerName, p.ownerCode, p.department, p.type, p.title, p.authors, p.venue, p.year, p.indexing,
          p.impactFactor ?? '', p.number, p.link, p.attachments.map((a) => a.name).join('; '),
        ],
    ],
    '8_Research_profiles_citations.csv': profileRows(profiles.where((p) => !p.isEmpty).toList()),
  };

  final zip = Archive();
  for (final e in sheets.entries) {
    // BOM so Excel shows Tamil/Hindi names and ₹ correctly.
    zip.addFile(ArchiveFile.bytes(e.key, utf8.encode('\uFEFF${toCsv(e.value)}')));
  }
  zip.addFile(ArchiveFile.string(
      'README.txt',
      'CoordiNet data, downloaded ${_d(DateTime.now())}.\n'
          'Each .csv file opens in Excel. Attached PDFs and photos are listed by name; open them in the app.\n'));
  final bytes = Uint8List.fromList(ZipEncoder().encodeBytes(zip));
  final name = 'CoordiNet_all_data_${DateFormat('yyyy-MM-dd').format(DateTime.now())}.zip';
  if (!downloadBytes(bytes, name, 'application/zip')) {
   await SharePlus.instance.share(ShareParams(
    files: [XFile.fromData(bytes, mimeType: 'application/zip', name: name)],
    fileNameOverrides: [name],
    subject: 'CoordiNet – all data',
   ));
  }
  return users.length + faculty.length + meetings.length + att.length + calls.length + projects.length + pubs.length;
}
