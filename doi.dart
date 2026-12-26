// Fills a publication from its DOI, using CrossRef's free public service
// (api.crossref.org). Works on the phone and in the browser.

import 'dart:convert';

import 'package:http/http.dart' as http;

/// One author of a paper, as the publisher gave it to CrossRef. The college and
/// ORCID are empty when the publisher did not supply them.
class DoiAuthor {
  final String name, affiliation, orcid;
  const DoiAuthor({required this.name, this.affiliation = '', this.orcid = ''});

  Map<String, Object?> toMap() => {'name': name, 'affiliation': affiliation, 'orcid': orcid};

  factory DoiAuthor.fromMap(Map<String, dynamic> m) => DoiAuthor(
        name: (m['name'] as String?) ?? '',
        affiliation: (m['affiliation'] as String?) ?? '',
        orcid: (m['orcid'] as String?) ?? '',
      );
}

class DoiInfo {
  final String doi;
  final String title;
  final String authors; // "A Kumar, B Devi"
  final List<DoiAuthor> authorList; // the same people, with college and ORCID
  final String venue; // journal / conference / publisher
  final int? year;
  final String number; // "Vol 12(3), pp 101-110, ISSN 1234-5678"
  final String type; // one of kPubTypes
  final String publisher;

  const DoiInfo({
    required this.doi,
    this.title = '',
    this.authors = '',
    this.authorList = const [],
    this.venue = '',
    this.year,
    this.number = '',
    this.type = 'Journal paper',
    this.publisher = '',
  });

  String get link => 'https://doi.org/$doi';
}

/// "https://doi.org/10.1016/J.X.2024.1", "doi:10.1016/j.x.2024.1" → "10.1016/j.x.2024.1".
String? normalizeDoi(String input) {
  final m = RegExp(r'10\.\d{4,9}/\S+', caseSensitive: false).firstMatch(input.trim());
  if (m == null) return null;
  var d = m.group(0)!;
  d = d.replaceAll(RegExp(r'[.,;)\]]+$'), '');
  return d;
}

/// The words of a name in small letters, without titles: "Dr. S. Saju" → [s, saju].
List<String> _nameParts(String name) => name
    .toLowerCase()
    .split(RegExp(r'[^\p{L}\p{M}]+', unicode: true))
    .where((w) => w.isNotEmpty && !const {'dr', 'prof', 'professor', 'mr', 'mrs', 'ms', 'er'}.contains(w))
    .toList();

/// Whether two names may be the same person: "S. Saju", "Saju S" and
/// "Dr. S. Saju" match; "A Kumar" and "B Kumar" do not. Two people can share a
/// name, so the screen shows this only as a possible match.
bool maybeSamePerson(String a, String b) {
  final left = _nameParts(a), right = _nameParts(b);
  var shared = 0;
  for (final w in [...left]) {
    if (w.length > 1 && right.remove(w)) {
      left.remove(w);
      shared++;
    }
  }
  if (shared == 0) return false;
  for (final w in [...left]) {
    final i = right.indexWhere((x) => x == w || ((x.length == 1 || w.length == 1) && x[0] == w[0]));
    if (i < 0) continue;
    right.removeAt(i);
    left.remove(w);
  }
  if (left.isNotEmpty && right.isNotEmpty) return false; // each has a part the other lacks
  return shared > 1 || [...left, ...right].every((w) => w.length == 1);
}

/// Whether two DOIs or links point to the same paper (capitals do not matter).
bool sameDoi(String a, String b) {
  final x = normalizeDoi(a), y = normalizeDoi(b);
  return x != null && y != null && x.toLowerCase() == y.toLowerCase();
}

/// Turns CrossRef's "message" object into the fields of the form.
DoiInfo parseCrossref(String doi, Map<String, dynamic> msg) {
  String first(Object? v) => v is List && v.isNotEmpty ? '${v.first}'.trim() : (v is String ? v.trim() : '');
  String clean(String s) => s.replaceAll(RegExp(r'<[^>]+>'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

  final authors = <DoiAuthor>[];
  for (final a in (msg['author'] as List? ?? const [])) {
    if (a is! Map) continue;
    final given = '${a['given'] ?? ''}'.trim();
    final family = '${a['family'] ?? ''}'.trim();
    var name = [given, family].where((x) => x.isNotEmpty).join(' ');
    if (name.isEmpty) name = '${a['name'] ?? ''}'.trim();
    if (name.isEmpty) continue;
    final places = a['affiliation'];
    authors.add(DoiAuthor(
      name: name,
      affiliation: [
        if (places is List)
          for (final p in places)
            if (p is Map && p['name'] != null) clean('${p['name']}'),
      ].where((x) => x.isNotEmpty).join('; '),
      orcid: RegExp(r'\d{4}-\d{4}-\d{4}-\d{3}[\dX]').firstMatch('${a['ORCID'] ?? ''}')?.group(0) ?? '',
    ));
  }

  int? year;
  for (final k in ['published-print', 'published-online', 'issued', 'created']) {
    final parts = (msg[k] as Map?)?['date-parts'];
    if (parts is List && parts.isNotEmpty && parts.first is List && (parts.first as List).isNotEmpty) {
      final y = (parts.first as List).first;
      if (y is num) {
        year = y.toInt();
        break;
      }
    }
  }

  final crType = '${msg['type'] ?? ''}';
  final type = switch (crType) {
    'proceedings-article' => 'Conference paper',
    'book-chapter' || 'book-section' || 'book-part' => 'Book chapter',
    'book' || 'monograph' || 'edited-book' || 'reference-book' => 'Book',
    _ => 'Journal paper',
  };

  final publisher = clean('${msg['publisher'] ?? ''}');
  var venue = clean(first(msg['container-title']));
  if (venue.isEmpty && type == 'Book') venue = publisher;

  final vol = '${msg['volume'] ?? ''}'.trim();
  final issue = '${msg['issue'] ?? ''}'.trim();
  final pages = '${msg['page'] ?? msg['article-number'] ?? ''}'.trim();
  final issn = first(msg['ISSN']);
  final isbn = first(msg['ISBN']);
  final number = [
    if (vol.isNotEmpty) 'Vol $vol${issue.isNotEmpty ? '($issue)' : ''}',
    if (vol.isEmpty && issue.isNotEmpty) 'Issue $issue',
    if (pages.isNotEmpty) 'pp $pages',
    if (issn.isNotEmpty) 'ISSN $issn',
    if (issn.isEmpty && isbn.isNotEmpty) 'ISBN $isbn',
  ].join(', ');

  return DoiInfo(
    doi: doi,
    title: clean(first(msg['title'])),
    authors: authors.map((a) => a.name).join(', '),
    authorList: authors,
    venue: venue,
    year: year,
    number: number,
    type: type,
    publisher: publisher,
  );
}

/// Looks the DOI up. Throws a short message the screen can show.
Future<DoiInfo> lookupDoi(String input) async {
  final doi = normalizeDoi(input);
  if (doi == null) throw 'That does not look like a DOI (it starts with 10.)';
  final uri = Uri.https('api.crossref.org', '/works/$doi');
  final http.Response res;
  try {
    res = await http.get(uri, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 15));
  } catch (_) {
    throw 'Could not reach CrossRef. Check the internet and try again.';
  }
  if (res.statusCode == 404) throw 'No record found for this DOI.';
  if (res.statusCode != 200) throw 'CrossRef did not answer (error ${res.statusCode}). Try again later.';
  final body = jsonDecode(utf8.decode(res.bodyBytes));
  final msg = body is Map ? body['message'] : null;
  if (msg is! Map) throw 'No record found for this DOI.';
  return parseCrossref(doi, Map<String, dynamic>.from(msg));
}
