// Research & Development records: projects/grants and publications/patents.
//
// Firestore layout:
//   projects/{id}  ownerUid, ownerName, ownerCode, department, title, agency, scheme,
//                  amountLakh, status, role, startMs, endMs, notes, createdMs, updatedMs
//   pubs/{id}      ownerUid, ownerName, ownerCode, department, type, title, authors,
//                  authorDetails: [{name, affiliation, orcid}] (from the DOI),
//                  venue, year, indexing, impactFactor, link, number, createdMs, updatedMs
//   (both carry attachments: [{id, name, mime, size, kind}])
//   rndfiles/{id}            ownerUid, department, name, mime, size, parts
//   rndfiles/{id}/parts/{n}  data (bytes, up to 900 KB each)
//   Files are kept in Firestore (free plan has no Cloud Storage), up to 5 MB each.
//
// Who sees what (Firestore rules do the same):
//   faculty       → only their own records
//   HOD           → their department
//   principal, management, admin → everyone

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

import 'db.dart';
import 'doi.dart';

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

/// Largest file that can be attached.
const kMaxFileBytes = 5 * 1024 * 1024;
const _partBytes = 900 * 1024;

/// A file attached to a project or publication.
/// kind: 'frontpage' (paper's first page), 'proof' (submission proof / patent
/// filing), 'uc' (utilisation certificate).
class Attachment {
  final String id, name, mime, kind;
  final int size;
  const Attachment({required this.id, required this.name, required this.mime, required this.kind, required this.size});

  bool get isImage => mime.startsWith('image/');

  String get sizeText => size >= 1024 * 1024
      ? '${(size / 1024 / 1024).toStringAsFixed(1)} MB'
      : '${(size / 1024).ceil()} KB';

  Map<String, Object?> toMap() => {'id': id, 'name': name, 'mime': mime, 'kind': kind, 'size': size};

  factory Attachment.fromMap(Map<String, dynamic> m) => Attachment(
        id: (m['id'] as String?) ?? '',
        name: (m['name'] as String?) ?? 'file',
        mime: (m['mime'] as String?) ?? 'application/octet-stream',
        kind: (m['kind'] as String?) ?? 'proof',
        size: (m['size'] as num?)?.toInt() ?? 0,
      );
}

List<Attachment> _attachmentsFrom(Object? v) =>
    [for (final a in (v as List? ?? const [])) Attachment.fromMap(Map<String, dynamic>.from(a as Map))];

String mimeFor(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
  return 'application/octet-stream';
}

/// Photos of a page are made smaller (1600 px wide, JPEG) before upload.
Uint8List shrinkImage(Uint8List raw) {
  var image = img.decodeImage(raw);
  if (image == null) return raw;
  image = img.bakeOrientation(image);
  if (image.width > 1600) image = img.copyResize(image, width: 1600, interpolation: img.Interpolation.average);
  return Uint8List.fromList(img.encodeJpg(image, quality: 80));
}

class Project {
  final String? id;
  final String ownerUid, ownerName, ownerCode, department;
  final String title, agency, scheme, status, role, notes;
  final double amountLakh;
  final DateTime? start, end;
  final List<Attachment> attachments;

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
    this.attachments = const [],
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
        'attachments': [for (final a in attachments) a.toMap()],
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
        attachments: _attachmentsFrom(m['attachments']),
      );
}

class Publication {
  final String? id;
  final String ownerUid, ownerName, ownerCode, department;
  final String type, title, authors, venue, indexing, link, number;
  final int year;
  final double? impactFactor; // journal impact factor
  final List<DoiAuthor> authorDetails; // college and ORCID of each author, from the DOI
  final List<Attachment> attachments;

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
    this.impactFactor,
    this.authorDetails = const [],
    this.attachments = const [],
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
        'impactFactor': impactFactor,
        'authorDetails': [for (final a in authorDetails) a.toMap()],
        'attachments': [for (final a in attachments) a.toMap()],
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
        impactFactor: (m['impactFactor'] as num?)?.toDouble(),
        authorDetails: [
          for (final a in (m['authorDetails'] as List? ?? const [])) DoiAuthor.fromMap(Map<String, dynamic>.from(a as Map)),
        ],
        attachments: _attachmentsFrom(m['attachments']),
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

  Future<void> deleteProject(Project p) async {
    for (final a in p.attachments) {
      await deleteFile(a.id).catchError((Object _) {});
    }
    await _projects.doc(p.id).delete();
  }

  /// A record of the same paper, among the records this user may see
  /// (faculty: their own; HOD: the department; others: everyone).
  Future<Publication?> findByDoi(String doi, {String? exceptId}) async {
    if (normalizeDoi(doi) == null) return null;
    final s = await (await _scoped(_pubs)).get();
    for (final d in s.docs) {
      if (d.id == exceptId) continue;
      final p = Publication.fromMap(d.id, d.data());
      if (sameDoi(p.link, doi)) return p;
    }
    return null;
  }

  /// The signed-in person's own publications (for any role).
  Future<List<Publication>> myPubs() async {
    final uid = AppDb.instance.viewer?.uid ?? '-';
    final s = await _pubs.where('ownerUid', isEqualTo: uid).get();
    return [for (final d in s.docs) Publication.fromMap(d.id, d.data())];
  }

  Future<void> savePub(Publication p) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (p.id == null) {
      await _pubs.add({...p.toMap(), 'createdMs': now, 'updatedMs': now});
    } else {
      await _pubs.doc(p.id).update({...p.toMap(), 'updatedMs': now});
    }
  }

  Future<void> deletePub(Publication p) async {
    for (final a in p.attachments) {
      await deleteFile(a.id).catchError((Object _) {});
    }
    await _pubs.doc(p.id).delete();
  }

  // ---------------- Attachments ----------------

  CollectionReference<Map<String, dynamic>> get _files => _fs.collection('rndfiles');

  /// Saves a file (split into parts) and returns its attachment entry.
  Future<Attachment> uploadFile({
    required Uint8List bytes,
    required String name,
    required String kind,
    required String department,
  }) async {
    var data = bytes;
    var mime = mimeFor(name);
    var fileName = name;
    if (mime.startsWith('image/')) {
      data = await compute(shrinkImage, bytes);
      mime = 'image/jpeg';
      fileName = name.replaceAll(RegExp(r'\.(png|jpe?g)$', caseSensitive: false), '.jpg');
    }
    if (data.length > kMaxFileBytes) {
      throw Exception('The file is ${(data.length / 1024 / 1024).toStringAsFixed(1)} MB. The limit is 5 MB.');
    }
    final uid = AppDb.instance.viewer!.uid;
    final ref = _files.doc();
    final parts = (data.length / _partBytes).ceil().clamp(1, 1000).toInt();
    final batch = _fs.batch()
      ..set(ref, {
        'ownerUid': uid,
        'department': department,
        'name': fileName,
        'mime': mime,
        'size': data.length,
        'parts': parts,
        'createdMs': DateTime.now().millisecondsSinceEpoch,
      });
    for (var i = 0; i < parts; i++) {
      final end = ((i + 1) * _partBytes).clamp(0, data.length).toInt();
      batch.set(ref.collection('parts').doc('$i'), {'data': Blob(Uint8List.sublistView(data, i * _partBytes, end))});
    }
    await batch.commit();
    return Attachment(id: ref.id, name: fileName, mime: mime, kind: kind, size: data.length);
  }

  /// Reads a file back.
  Future<Uint8List> loadFile(String id) async {
    final meta = await _files.doc(id).get();
    final parts = (meta.data()?['parts'] as num?)?.toInt() ?? 0;
    final chunks = await Future.wait([for (var i = 0; i < parts; i++) _files.doc(id).collection('parts').doc('$i').get()]);
    final out = BytesBuilder(copy: false);
    for (final c in chunks) {
      out.add((c.data()!['data'] as Blob).bytes);
    }
    return out.takeBytes();
  }

  Future<void> deleteFile(String id) async {
    final meta = await _files.doc(id).get();
    final parts = (meta.data()?['parts'] as num?)?.toInt() ?? 0;
    final batch = _fs.batch();
    for (var i = 0; i < parts; i++) {
      batch.delete(_files.doc(id).collection('parts').doc('$i'));
    }
    batch.delete(_files.doc(id));
    await batch.commit();
  }
}
