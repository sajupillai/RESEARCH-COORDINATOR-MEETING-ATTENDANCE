// Research & Development records: projects/grants and publications/patents.
//
// Firestore layout:
//   projects/{id}  ownerUid, ownerName, ownerCode, department, title, agency, scheme,
//                  amountLakh, status, role, startMs, endMs, notes, createdMs, updatedMs
//   pubs/{id}      ownerUid, ownerName, ownerCode, department, type, title, authors,
//                  venue, year, indexing, link, number, createdMs, updatedMs
//
// Who sees what (Firestore rules do the same):
//   faculty       → only their own records
//   HOD           → their department
//   principal, management, admin → everyone

import 'package:cloud_firestore/cloud_firestore.dart';

import 'db.dart';

const kProjectStatus = ['Submitted', 'Sanctioned', 'Ongoing', 'Completed', 'Not sanctioned'];
const kProjectRoles = ['PI', 'Co-PI', 'Team member'];
const kPubTypes = [
  'Journal paper',
  'Conference paper',
  'Book chapter',
  'Book',
  'Patent filed',
  'Patent published',
  'Patent granted',
];
const kIndexing = ['Scopus', 'Web of Science', 'SCI/SCIE', 'UGC CARE', 'Other', 'Not indexed'];

class Project {
  final String? id;
  final String ownerUid, ownerName, ownerCode, department;
  final String title, agency, scheme, status, role, notes;
  final double amountLakh;
  final DateTime? start, end;

  const Project({
    this.id,
    required this.ownerUid,
    required this.ownerName,
    this.ownerCode = '',
    this.department = '',
    required this.title,
    this.agency = '',
    this.scheme = '',
    this.status = 'Submitted',
    this.role = 'PI',
    this.notes = '',
    this.amountLakh = 0,
    this.start,
    this.end,
  });

  Map<String, Object?> toMap() => {
        'ownerUid': ownerUid,
        'ownerName': ownerName,
        'ownerCode': ownerCode,
        'department': department,
        'title': title,
        'agency': agency,
        'scheme': scheme,
        'status': status,
        'role': role,
        'notes': notes,
        'amountLakh': amountLakh,
        'startMs': start?.millisecondsSinceEpoch,
        'endMs': end?.millisecondsSinceEpoch,
      };

  factory Project.fromMap(String id, Map<String, dynamic> m) => Project(
        id: id,
        ownerUid: (m['ownerUid'] as String?) ?? '',
        ownerName: (m['ownerName'] as String?) ?? '',
        ownerCode: (m['ownerCode'] as String?) ?? '',
        department: (m['department'] as String?) ?? '',
        title: (m['title'] as String?) ?? '',
        agency: (m['agency'] as String?) ?? '',
        scheme: (m['scheme'] as String?) ?? '',
        status: (m['status'] as String?) ?? 'Submitted',
        role: (m['role'] as String?) ?? 'PI',
        notes: (m['notes'] as String?) ?? '',
        amountLakh: (m['amountLakh'] as num?)?.toDouble() ?? 0,
        start: m['startMs'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['startMs'] as num).toInt()),
        end: m['endMs'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['endMs'] as num).toInt()),
      );
}

class Publication {
  final String? id;
  final String ownerUid, ownerName, ownerCode, department;
  final String type, title, authors, venue, indexing, link, number;
  final int year;

  const Publication({
    this.id,
    required this.ownerUid,
    required this.ownerName,
    this.ownerCode = '',
    this.department = '',
    this.type = 'Journal paper',
    required this.title,
    this.authors = '',
    this.venue = '',
    this.indexing = 'Not indexed',
    this.link = '',
    this.number = '',
    required this.year,
  });

  bool get isPatent => type.startsWith('Patent');

  Map<String, Object?> toMap() => {
        'ownerUid': ownerUid,
        'ownerName': ownerName,
        'ownerCode': ownerCode,
        'department': department,
        'type': type,
        'title': title,
        'authors': authors,
        'venue': venue,
        'indexing': indexing,
        'link': link,
        'number': number,
        'year': year,
      };

  factory Publication.fromMap(String id, Map<String, dynamic> m) => Publication(
        id: id,
        ownerUid: (m['ownerUid'] as String?) ?? '',
        ownerName: (m['ownerName'] as String?) ?? '',
        ownerCode: (m['ownerCode'] as String?) ?? '',
        department: (m['department'] as String?) ?? '',
        type: (m['type'] as String?) ?? 'Journal paper',
        title: (m['title'] as String?) ?? '',
        authors: (m['authors'] as String?) ?? '',
        venue: (m['venue'] as String?) ?? '',
        indexing: (m['indexing'] as String?) ?? 'Not indexed',
        link: (m['link'] as String?) ?? '',
        number: (m['number'] as String?) ?? '',
        year: (m['year'] as num?)?.toInt() ?? DateTime.now().year,
      );
}

/// Reads and writes R&D records, showing each user only what they may see.
class RndDb {
  RndDb._();
  static final RndDb instance = RndDb._();

  final _fs = FirebaseFirestore.instance;
  CollectionReference<Map<String, dynamic>> get _projects => _fs.collection('projects');
  CollectionReference<Map<String, dynamic>> get _pubs => _fs.collection('pubs');

  /// The query this user is allowed to run.
  Future<Query<Map<String, dynamic>>> _scoped(CollectionReference<Map<String, dynamic>> c) async {
    final v = AppDb.instance.viewer;
    if (v == null) return c.where('ownerUid', isEqualTo: '-');
    if (v.viewAll || v.role == 'principal') return c;
    if (v.role == 'hod') {
      final dept = await AppDb.instance.myDepartment();
      if (dept.isNotEmpty) return c.where('department', isEqualTo: dept);
    }
    return c.where('ownerUid', isEqualTo: v.uid);
  }

  Stream<List<Project>> projectsStream() async* {
    final q = await _scoped(_projects);
    yield* q.snapshots().map((s) => s.docs.map((d) => Project.fromMap(d.id, d.data())).toList()
      ..sort((a, b) => (b.start ?? DateTime(1900)).compareTo(a.start ?? DateTime(1900))));
  }

  Stream<List<Publication>> pubsStream() async* {
    final q = await _scoped(_pubs);
    yield* q.snapshots().map((s) => s.docs.map((d) => Publication.fromMap(d.id, d.data())).toList()
      ..sort((a, b) => b.year != a.year ? b.year.compareTo(a.year) : a.title.compareTo(b.title)));
  }

  Future<void> saveProject(Project p) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (p.id == null) {
      await _projects.add({...p.toMap(), 'createdMs': now, 'updatedMs': now});
    } else {
      await _projects.doc(p.id).update({...p.toMap(), 'updatedMs': now});
    }
  }

  Future<void> deleteProject(String id) => _projects.doc(id).delete();

  Future<void> savePub(Publication p) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (p.id == null) {
      await _pubs.add({...p.toMap(), 'createdMs': now, 'updatedMs': now});
    } else {
      await _pubs.doc(p.id).update({...p.toMap(), 'updatedMs': now});
    }
  }

  Future<void> deletePub(String id) => _pubs.doc(id).delete();
}
