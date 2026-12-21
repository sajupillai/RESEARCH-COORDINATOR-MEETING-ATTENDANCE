// NAAC / NBA research tables built from the R&D records, in the column
// order of the NAAC data templates (Criterion III). Exported as CSV (Excel).

import 'rnd.dart';

/// Statuses that count as a grant received.
const kFundedStatus = {'Sanctioned', 'Ongoing', 'Completed'};

/// Academic year of a project: June–May (2025-26 = June 2025 to May 2026).
int projectYear(Project p) {
  final d = p.start;
  if (d == null) return 0;
  return d.month >= 6 ? d.year : d.year - 1;
}

/// Duration in months, e.g. "24 months".
String durationText(Project p) {
  final s = p.start, e = p.end;
  if (s == null || e == null || e.isBefore(s)) return '';
  final months = (e.year - s.year) * 12 + e.month - s.month + (e.day >= s.day ? 0 : -1);
  if (months <= 0) return '';
  return months % 12 == 0 ? '${months ~/ 12} year${months == 12 ? '' : 's'}' : '$months months';
}

/// ISSN or ISBN found in the "Volume, issue, pages" text or the link.
String findIssn(String text) {
  final m = RegExp(r'\b\d{4}-\d{3}[\dXx]\b').firstMatch(text);
  return m?.group(0)?.toUpperCase() ?? '';
}

String findIsbn(String text) {
  final m = RegExp(r'ISBN[:\s]*([0-9Xx\- ]{10,17})', caseSensitive: false).firstMatch(text);
  return m?.group(1)?.trim() ?? '';
}

String _ay(int y) => '$y-${((y + 1) % 100).toString().padLeft(2, '0')}';

/// Which years are included: one year, or the last [span] years up to [to].
class YearRange {
  final int from, to;
  const YearRange(this.from, this.to);
  bool has(int y) => y >= from && y <= to;
  String get label => from == to ? '$from' : '$from to $to';
  String get fileTag => from == to ? '$from' : '$from-$to';
}

class NaacData {
  final List<Project> grants; // funded projects in range
  final List<Publication> journals;
  final List<Publication> booksConf; // books, chapters, conference papers
  final List<Publication> patents;
  final int teachers;
  final YearRange range;

  NaacData._(this.grants, this.journals, this.booksConf, this.patents, this.teachers, this.range);

  factory NaacData.build(List<Project> projects, List<Publication> pubs, {required YearRange range, required int teachers}) {
    final grants = projects.where((p) => kFundedStatus.contains(p.status) && range.has(projectYear(p))).toList()
      ..sort((a, b) => (b.start ?? DateTime(1900)).compareTo(a.start ?? DateTime(1900)));
    final inYear = pubs.where((p) => range.has(p.year)).toList()
      ..sort((a, b) => b.year != a.year ? b.year.compareTo(a.year) : a.title.compareTo(b.title));
    return NaacData._(
      grants,
      inYear.where((p) => p.type == 'Journal paper').toList(),
      inYear.where((p) => p.type == 'Book' || p.type == 'Book chapter' || p.type == 'Conference paper').toList(),
      inYear.where((p) => p.isPatent).toList(),
      teachers,
      range,
    );
  }

  double get grantLakh => grants.fold(0.0, (s, p) => s + p.amountLakh);

  String get papersPerTeacher => teachers <= 0 ? '' : (journals.length / teachers).toStringAsFixed(2);

  /// Year-wise summary rows (newest first).
  List<List<Object?>> summaryRows(List<Project> projects, List<Publication> pubs) {
    final rows = <List<Object?>>[
      ['Year', 'Projects funded', 'Grant (Rs. lakh)', 'Journal papers', 'Papers per teacher', 'Books / chapters / conference papers', 'Patents'],
    ];
    for (var y = range.to; y >= range.from; y--) {
      final d = NaacData.build(projects, pubs, range: YearRange(y, y), teachers: teachers);
      rows.add([
        '$y (AY ${_ay(y)})',
        d.grants.length,
        d.grantLakh.toStringAsFixed(2),
        d.journals.length,
        d.papersPerTeacher,
        d.booksConf.length,
        d.patents.length,
      ]);
    }
    return rows;
  }

  /// 3.1 Grants received for research projects.
  List<List<Object?>> grantRows() => [
        [
          'S.No', 'Name of the project', 'Name of the Principal Investigator / Co-Investigator', 'Role', 'Department',
          'Year of award (academic year)', 'Amount sanctioned (Rs. lakh)', 'Duration of the project', 'Name of the funding agency',
          'Scheme', 'Type (Government / Non-Government)', 'Status',
        ],
        for (var i = 0; i < grants.length; i++)
          [
            i + 1,
            grants[i].title,
            grants[i].ownerName,
            grants[i].role,
            grants[i].department,
            projectYear(grants[i]) == 0 ? '' : _ay(projectYear(grants[i])),
            grants[i].amountLakh.toStringAsFixed(2),
            durationText(grants[i]),
            grants[i].agency,
            grants[i].scheme,
            '',
            grants[i].status,
          ],
      ];

  /// 3.3 Research papers in journals.
  List<List<Object?>> journalRows() => [
        [
          'S.No', 'Title of paper', 'Name of the author/s', 'Department of the teacher', 'Name of journal',
          'Calendar year of publication', 'ISSN number', 'Link to the article / DOI', 'Indexing (UGC CARE / Scopus / WoS)',
          'Impact factor',
        ],
        for (var i = 0; i < journals.length; i++)
          [
            i + 1,
            journals[i].title,
            journals[i].authors.isEmpty ? journals[i].ownerName : journals[i].authors,
            journals[i].department,
            journals[i].venue,
            journals[i].year,
            findIssn('${journals[i].number} ${journals[i].link}'),
            journals[i].link,
            journals[i].indexing,
            journals[i].impactFactor ?? '',
          ],
      ];

  /// 3.3 Books, chapters and papers in conference proceedings.
  List<List<Object?>> bookRows() => [
        [
          'S.No', 'Name of the teacher', 'Title of the book / chapter', 'Title of the paper', 'Title of the proceedings / conference',
          'Type', 'Calendar year of publication', 'ISBN / ISSN number', 'Publisher / venue', 'Indexing',
        ],
        for (var i = 0; i < booksConf.length; i++)
          () {
            final p = booksConf[i];
            final conf = p.type == 'Conference paper';
            final id = [findIsbn(p.number), findIssn(p.number)].firstWhere((x) => x.isNotEmpty, orElse: () => '');
            return [
              i + 1,
              p.ownerName,
              conf ? '' : p.title,
              conf ? p.title : '',
              conf ? p.venue : '',
              p.type,
              p.year,
              id,
              conf ? '' : p.venue,
              p.indexing,
            ];
          }(),
      ];

  /// Patents (IPR).
  List<List<Object?>> patentRows() => [
        ['S.No', 'Title of the patent', 'Inventors', 'Department', 'Patent / application number', 'Status', 'Year', 'Patent office'],
        for (var i = 0; i < patents.length; i++)
          [
            i + 1,
            patents[i].title,
            patents[i].authors.isEmpty ? patents[i].ownerName : patents[i].authors,
            patents[i].department,
            patents[i].number,
            patents[i].type.replaceFirst('Patent ', ''),
            patents[i].year,
            patents[i].venue,
          ],
      ];
}
