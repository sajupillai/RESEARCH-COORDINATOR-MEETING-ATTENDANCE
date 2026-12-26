// Each faculty member's research profile: Scopus, Google Scholar,
// ResearchGate, ORCID and Web of Science IDs / links, and citation metrics.
//
//   rprofiles/{uid}   ownerUid, ownerName, department, scopusId, scholarUrl,
//                     rgUrl, orcid, wosId, scopusCitations, scopusH,
//                     scholarCitations, scholarH, scholarI10, rgCitations,
//                     oaCitations, oaH, oaI10, oaWorks, oaUpdatedMs, updatedMs
//   config/openalex   key (free OpenAlex API key, set by the admin)
//
// Google Scholar, ResearchGate and Scopus give no free way for an app to read
// the numbers, so faculty type them. OpenAlex (free) is read automatically
// from the ORCID iD.

import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;

import 'db.dart';

class ResearchProfile {
  final String ownerUid, ownerName, department;
  final String scopusId, scholarUrl, rgUrl, orcid, wosId;
  final int? scopusCitations, scopusH, scopusDocs;
  final DateTime? scopusUpdated;
  final int? scholarCitations, scholarH, scholarI10;
  final int? rgCitations;
  final int? oaCitations, oaH, oaI10, oaWorks;
  final DateTime? oaUpdated;
  final DateTime? updated;

  const ResearchProfile({
    required this.ownerUid,
    required this.ownerName,
    this.department = '',
    this.scopusId = '',
    this.scholarUrl = '',
    this.rgUrl = '',
    this.orcid = '',
    this.wosId = '',
    this.scopusCitations,
    this.scopusH,
    this.scopusDocs,
    this.scopusUpdated,
    this.scholarCitations,
    this.scholarH,
    this.scholarI10,
    this.rgCitations,
    this.oaCitations,
    this.oaH,
    this.oaI10,
    this.oaWorks,
    this.oaUpdated,
    this.updated,
  });

  bool get isEmpty =>
      scopusId.isEmpty && scholarUrl.isEmpty && rgUrl.isEmpty && orcid.isEmpty && wosId.isEmpty &&
      scopusCitations == null && scholarCitations == null && oaCitations == null;

  /// The best citation count we have (Google Scholar is usually highest).
  int get bestCitations => [scholarCitations, scopusCitations, oaCitations, rgCitations]
      .whereType<int>()
      .fold(0, (a, b) => b > a ? b : a);

  int get bestH => [scholarH, scopusH, oaH].whereType<int>().fold(0, (a, b) => b > a ? b : a);

  /// Not updated for 6 months (or never).
  bool isStale(DateTime now) => updated == null || now.difference(updated!).inDays > 182;

  String get scopusUrl =>
      scopusId.isEmpty ? '' : 'https://www.scopus.com/authid/detail.uri?authorId=${Uri.encodeComponent(scopusId)}';
  String get orcidUrl => orcid.isEmpty ? '' : 'https://orcid.org/$orcid';
  String get wosUrl =>
      wosId.isEmpty ? '' : 'https://www.webofscience.com/wos/author/record/${Uri.encodeComponent(wosId)}';

  Map<String, Object?> toMap() => {
        'ownerUid': ownerUid,
        'ownerName': ownerName,
        'department': department,
        'scopusId': scopusId,
        'scholarUrl': scholarUrl,
        'rgUrl': rgUrl,
        'orcid': orcid,
        'wosId': wosId,
        'scopusCitations': scopusCitations,
        'scopusH': scopusH,
        'scopusDocs': scopusDocs,
        'scopusUpdatedMs': scopusUpdated?.millisecondsSinceEpoch,
        'scholarCitations': scholarCitations,
        'scholarH': scholarH,
        'scholarI10': scholarI10,
        'rgCitations': rgCitations,
        'oaCitations': oaCitations,
        'oaH': oaH,
        'oaI10': oaI10,
        'oaWorks': oaWorks,
        'oaUpdatedMs': oaUpdated?.millisecondsSinceEpoch,
        'updatedMs': updated?.millisecondsSinceEpoch,
      };

  factory ResearchProfile.fromMap(Map<String, dynamic> m) {
    int? n(String k) => (m[k] as num?)?.toInt();
    String s(String k) => (m[k] as String?) ?? '';
    DateTime? t(String k) => m[k] == null ? null : DateTime.fromMillisecondsSinceEpoch((m[k] as num).toInt());
    return ResearchProfile(
      ownerUid: s('ownerUid'),
      ownerName: s('ownerName'),
      department: s('department'),
      scopusId: s('scopusId'),
      scholarUrl: s('scholarUrl'),
      rgUrl: s('rgUrl'),
      orcid: s('orcid'),
      wosId: s('wosId'),
      scopusCitations: n('scopusCitations'),
      scopusH: n('scopusH'),
      scopusDocs: n('scopusDocs'),
      scopusUpdated: t('scopusUpdatedMs'),
      scholarCitations: n('scholarCitations'),
      scholarH: n('scholarH'),
      scholarI10: n('scholarI10'),
      rgCitations: n('rgCitations'),
      oaCitations: n('oaCitations'),
      oaH: n('oaH'),
      oaI10: n('oaI10'),
      oaWorks: n('oaWorks'),
      oaUpdated: t('oaUpdatedMs'),
      updated: t('updatedMs'),
    );
  }

  ResearchProfile withOpenAlex(OpenAlexStats s) => ResearchProfile(
        ownerUid: ownerUid,
        ownerName: ownerName,
        department: department,
        scopusId: scopusId.isEmpty ? s.scopusId : scopusId,
        scholarUrl: scholarUrl,
        rgUrl: rgUrl,
        orcid: orcid,
        wosId: wosId,
        scopusCitations: scopusCitations,
        scopusH: scopusH,
        scopusDocs: scopusDocs,
        scopusUpdated: scopusUpdated,
        scholarCitations: scholarCitations,
        scholarH: scholarH,
        scholarI10: scholarI10,
        rgCitations: rgCitations,
        oaCitations: s.citations,
        oaH: s.hIndex,
        oaI10: s.i10,
        oaWorks: s.works,
        oaUpdated: DateTime.now(),
        updated: DateTime.now(),
      );
}

/// Where the numbers on the research dashboard come from. 'Best' is the
/// highest number the person has from any source.
enum ProfileSource {
  best('Best'),
  scopus('Scopus'),
  scholar('Scholar'),
  openAlex('OpenAlex');

  final String label;
  const ProfileSource(this.label);
}

/// The h-index columns of the dashboard: 0–4, 5–9, 10–14, 15+.
const kHBands = ['0–4', '5–9', '10–14', '15+'];
int hBand(int h) => h >= 15 ? 3 : (h < 0 ? 0 : h ~/ 5);

extension ProfileNumbers on ResearchProfile {
  /// Citations from [s]; null when the person has not given them.
  int? citationsFrom(ProfileSource s) => switch (s) {
        ProfileSource.scopus => scopusCitations,
        ProfileSource.scholar => scholarCitations,
        ProfileSource.openAlex => oaCitations,
        ProfileSource.best => scholarCitations == null && scopusCitations == null && oaCitations == null && rgCitations == null
            ? null
            : bestCitations,
      };

  int? hFrom(ProfileSource s) => switch (s) {
        ProfileSource.scopus => scopusH,
        ProfileSource.scholar => scholarH,
        ProfileSource.openAlex => oaH,
        ProfileSource.best => scholarH == null && scopusH == null && oaH == null ? null : bestH,
      };
}

int totalCitations(Iterable<ResearchProfile> list, ProfileSource s) =>
    list.fold(0, (sum, p) => sum + (p.citationsFrom(s) ?? 0));

/// Average h-index of those who have one (0 is left out, as on the profiles page).
double averageH(Iterable<ResearchProfile> list, ProfileSource s) {
  final hs = [for (final p in list) p.hFrom(s) ?? 0].where((h) => h > 0).toList();
  return hs.isEmpty ? 0 : hs.fold<int>(0, (a, b) => a + b) / hs.length;
}

extension ScopusUpdate on ResearchProfile {
  ResearchProfile withScopus(ScopusStats s) => ResearchProfile(
        ownerUid: ownerUid,
        ownerName: ownerName,
        department: department,
        scopusId: scopusId,
        scholarUrl: scholarUrl,
        rgUrl: rgUrl,
        orcid: orcid.isEmpty ? s.orcid : orcid,
        wosId: wosId,
        scopusCitations: s.citations,
        scopusH: s.hIndex,
        scopusDocs: s.documents,
        scopusUpdated: DateTime.now(),
        scholarCitations: scholarCitations,
        scholarH: scholarH,
        scholarI10: scholarI10,
        rgCitations: rgCitations,
        oaCitations: oaCitations,
        oaH: oaH,
        oaI10: oaI10,
        oaWorks: oaWorks,
        oaUpdated: oaUpdated,
        updated: DateTime.now(),
      );
}

class ScopusStats {
  final int citations, hIndex, documents;
  final String name, orcid;
  const ScopusStats({required this.citations, required this.hIndex, required this.documents, this.name = '', this.orcid = ''});
}

/// Reads Elsevier's Author Retrieval answer (view=METRICS or ENHANCED).
ScopusStats parseScopusAuthor(Map<String, dynamic> body) {
  int toInt(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim()) ?? 0;
  var r = body['author-retrieval-response'];
  if (r is List) r = r.isEmpty ? null : r.first;
  if (r is! Map) throw 'Scopus returned no author for this ID.';
  final core = (r['coredata'] as Map?) ?? const {};
  final profile = (r['author-profile'] as Map?) ?? const {};
  final pref = (profile['preferred-name'] as Map?) ?? const {};
  final name = [pref['given-name'], pref['surname']].where((x) => x != null && '$x'.isNotEmpty).join(' ');
  final orcid = '${core['orcid'] ?? ''}';
  return ScopusStats(
    citations: toInt(core['citation-count'] ?? core['cited-by-count']),
    hIndex: toInt(r['h-index']),
    documents: toInt(core['document-count']),
    name: name,
    orcid: orcid.isEmpty ? '' : (normalizeOrcid(orcid) ?? ''),
  );
}

/// "https://orcid.org/0000-0002-1825-0097", "0000 0002 1825 0097" → "0000-0002-1825-0097".
String? normalizeOrcid(String input) {
  final digits = input.toUpperCase().replaceAll(RegExp(r'[^0-9X]'), '');
  final m = RegExp(r'(\d{15}[\dX])').firstMatch(digits);
  if (m == null) return null;
  final d = m.group(1)!;
  return '${d.substring(0, 4)}-${d.substring(4, 8)}-${d.substring(8, 12)}-${d.substring(12)}';
}

/// "https://www.scopus.com/authid/detail.uri?authorId=57212345678" → "57212345678".
String normalizeScopusId(String input) {
  final m = RegExp(r'authorId=(\d+)').firstMatch(input) ?? RegExp(r'(\d{8,13})').firstMatch(input);
  return m?.group(1) ?? input.trim();
}

/// Turns "1,234" or "1234" into 1234; empty → null.
int? parseCount(String s) {
  final t = s.replaceAll(RegExp(r'[,\s]'), '');
  return t.isEmpty ? null : int.tryParse(t);
}

class OpenAlexStats {
  final int citations, hIndex, i10, works;
  final String scopusId;
  const OpenAlexStats({required this.citations, required this.hIndex, required this.i10, required this.works, this.scopusId = ''});
}

OpenAlexStats parseOpenAlexAuthor(Map<String, dynamic> m) {
  final stats = (m['summary_stats'] as Map?) ?? const {};
  final ids = (m['ids'] as Map?) ?? const {};
  final scopus = '${ids['scopus'] ?? ''}';
  return OpenAlexStats(
    citations: (m['cited_by_count'] as num?)?.toInt() ?? 0,
    hIndex: (stats['h_index'] as num?)?.toInt() ?? 0,
    i10: (stats['i10_index'] as num?)?.toInt() ?? 0,
    works: (m['works_count'] as num?)?.toInt() ?? 0,
    scopusId: scopus.isEmpty ? '' : normalizeScopusId(scopus),
  );
}

class ResearchDb {
  ResearchDb._();
  static final ResearchDb instance = ResearchDb._();

  FirebaseFirestore get _fs => FirebaseFirestore.instance;
  CollectionReference<Map<String, dynamic>> get _col => _fs.collection('rprofiles');
  DocumentReference<Map<String, dynamic>> get _keyDoc => _fs.collection('config').doc('openalex');
  DocumentReference<Map<String, dynamic>> get _scopusDoc => _fs.collection('config').doc('scopus');

  Future<ResearchProfile?> load(String uid) async {
    final d = await _col.doc(uid).get();
    return d.exists ? ResearchProfile.fromMap(d.data()!) : null;
  }

  Stream<ResearchProfile?> myStream(String uid) =>
      _col.doc(uid).snapshots().map((d) => d.exists ? ResearchProfile.fromMap(d.data()!) : null);

  /// Profiles this user may see: all (management), their department (HOD),
  /// or only their own.
  /// [fresh]: read from the server now instead of the phone's copy.
  Stream<List<ResearchProfile>> allStream({bool fresh = false}) async* {
    final v = AppDb.instance.viewer;
    Query<Map<String, dynamic>> q = _col;
    if (v == null) {
      q = q.where('ownerUid', isEqualTo: '-');
    } else if (v.viewAll || v.role == 'principal') {
      // all
    } else if (v.role == 'hod') {
      final dept = await AppDb.instance.myDepartment();
      q = dept.isEmpty ? q.where('ownerUid', isEqualTo: v.uid) : q.where('department', isEqualTo: dept);
    } else {
      q = q.where('ownerUid', isEqualTo: v.uid);
    }
    List<ResearchProfile> sorted(QuerySnapshot<Map<String, dynamic>> s) =>
        [for (final d in s.docs) ResearchProfile.fromMap(d.data())]..sort((a, b) => b.bestCitations.compareTo(a.bestCitations));
    if (fresh) {
      try {
        yield sorted(await q.get(const GetOptions(source: Source.server)));
      } catch (_) {}
    }
    yield* q.snapshots().map(sorted);
  }

  /// Saves the profile. A refusal by the server is reported; if there is no
  /// internet the save waits on the phone and is sent later.
  Future<void> save(ResearchProfile p) async {
    try {
      await _col.doc(p.ownerUid).set(p.toMap()).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      // Offline: queued and sent when the connection returns.
    } on FirebaseException catch (e) {
      throw e.code == 'permission-denied'
          ? 'Could not save: not allowed. Ask the admin to check your department in App users & roles.'
          : 'Could not save: ${e.message ?? e.code}';
    }
  }

  Future<String> openAlexKey() async {
    try {
      return ((await _keyDoc.get()).data()?['key'] as String?)?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> setOpenAlexKey(String key) => _keyDoc.set({'key': key.trim()});

  /// Elsevier (Scopus) API key and optional institution token.
  Future<(String key, String token)> scopusKey() async {
    try {
      final d = (await _scopusDoc.get()).data() ?? const {};
      return (((d['key'] as String?) ?? '').trim(), ((d['token'] as String?) ?? '').trim());
    } catch (_) {
      return ('', '');
    }
  }

  Future<void> setScopusKey(String key, String token) => _scopusDoc.set({'key': key.trim(), 'token': token.trim()});

  /// Citations, h-index and document count from Scopus, by Scopus Author ID.
  Future<ScopusStats> fetchScopus(String scopusIdInput) async {
    final id = normalizeScopusId(scopusIdInput);
    if (!RegExp(r'^\d{6,15}$').hasMatch(id)) throw 'Enter your Scopus Author ID (the number in your Scopus profile link).';
    final (key, token) = await scopusKey();
    if (key.isEmpty) throw 'Scopus is not set up yet. Ask the admin to add the Elsevier API key (Research profiles → ⋮ → Scopus key).';
    final uri = Uri.https('api.elsevier.com', '/content/author/author_id/$id', {'view': 'METRICS'});
    final http.Response res;
    try {
      res = await http.get(uri, headers: {
        'X-ELS-APIKey': key,
        if (token.isNotEmpty) 'X-ELS-Insttoken': token,
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw 'Could not reach Scopus. Check the internet and try again.';
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw token.isEmpty
          ? 'Scopus refused access. Try again on the college Wi-Fi, or ask the admin to add the institution token from Elsevier.'
          : 'Scopus refused access. The API key or institution token may be wrong or not yet activated.';
    }
    if (res.statusCode == 404) throw 'No Scopus author with this ID.';
    if (res.statusCode == 429) throw 'Scopus weekly limit reached. Try again next week.';
    if (res.statusCode != 200) throw 'Scopus did not answer (error ${res.statusCode}). Try again later.';
    final body = jsonDecode(utf8.decode(res.bodyBytes));
    if (body is! Map) throw 'Unexpected answer from Scopus.';
    return parseScopusAuthor(Map<String, dynamic>.from(body));
  }

  /// Citations, h-index and i10-index from OpenAlex, found by ORCID iD.
  Future<OpenAlexStats> fetchOpenAlex(String orcidInput) async {
    final orcid = normalizeOrcid(orcidInput);
    if (orcid == null) throw 'Enter a valid ORCID iD (16 digits, e.g. 0000-0002-1825-0097).';
    final key = await openAlexKey();
    final uri = Uri.https('api.openalex.org', '/authors/orcid:$orcid', {
      'select': 'id,display_name,cited_by_count,works_count,summary_stats,ids',
      if (key.isNotEmpty) 'api_key': key,
    });
    final http.Response res;
    try {
      res = await http.get(uri).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw 'Could not reach OpenAlex. Check the internet and try again.';
    }
    if (res.statusCode == 404) throw 'No OpenAlex record for this ORCID iD yet. Make sure your ORCID lists your publications.';
    if (res.statusCode == 401 || res.statusCode == 403 || res.statusCode == 429) {
      throw key.isEmpty
          ? 'OpenAlex needs an API key. Ask the admin to add it (R&D → Research profiles → ⋮ → OpenAlex key).'
          : 'OpenAlex refused the request (limit reached or wrong key). Try again tomorrow or check the key.';
    }
    if (res.statusCode != 200) throw 'OpenAlex did not answer (error ${res.statusCode}). Try again later.';
    final body = jsonDecode(utf8.decode(res.bodyBytes));
    if (body is! Map) throw 'Unexpected answer from OpenAlex.';
    return parseOpenAlexAuthor(Map<String, dynamic>.from(body));
  }
}

/// Excel rows for the research profiles report.
List<List<Object?>> profileRows(List<ResearchProfile> list) => [
      [
        'S.No', 'Name', 'Department', 'Scopus Author ID', 'Scopus citations', 'Scopus h-index', 'Scopus documents',
        'Google Scholar citations', 'Scholar h-index', 'Scholar i10-index', 'ResearchGate citations',
        'OpenAlex citations', 'OpenAlex h-index', 'OpenAlex i10-index', 'ORCID iD', 'Web of Science ID',
        'Google Scholar link', 'ResearchGate link', 'Last updated',
      ],
      for (var i = 0; i < list.length; i++)
        () {
          final p = list[i];
          String d(DateTime? t) => t == null ? '' : '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}.${t.year}';
          return [
            i + 1, p.ownerName, p.department, p.scopusId, p.scopusCitations, p.scopusH, p.scopusDocs,
            p.scholarCitations, p.scholarH, p.scholarI10, p.rgCitations,
            p.oaCitations, p.oaH, p.oaI10, p.orcid, p.wosId, p.scholarUrl, p.rgUrl, d(p.updated),
          ];
        }(),
    ];
