import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../naac.dart';
import '../rnd.dart';
import '../session.dart';
import 'page_banner.dart';

/// NAAC / NBA research reports (Criterion III) from the R&D records:
/// grants, journal papers, books / chapters / conference papers and patents,
/// for one year or the last five years. Each exports to Excel (CSV).
class NaacReportsScreen extends StatefulWidget {
  const NaacReportsScreen({super.key});

  @override
  State<NaacReportsScreen> createState() => _NaacReportsScreenState();
}

class _NaacReportsScreenState extends State<NaacReportsScreen> {
  late final Stream<List<Project>> _projects = RndDb.instance.projectsStream();
  late final Stream<List<Publication>> _pubs = RndDb.instance.pubsStream();
  late final int _thisYear = () {
    final n = DateTime.now();
    return n.month >= 6 ? n.year : n.year - 1; // current academic year starts in June
  }();
  late YearRange _range = YearRange(_thisYear - 4, _thisYear);
  int _teachers = 0;
  String _scopeText = '';

  @override
  void initState() {
    super.initState();
    _countTeachers();
  }

  /// Teachers in the scope of this user's data (for papers per teacher).
  Future<void> _countTeachers() async {
    final me = Session.instance.current;
    try {
      if (me == null) return;
      if (!me.canHost) {
        setState(() {
          _teachers = 1;
          _scopeText = 'Your own records';
        });
        return;
      }
      final all = await AppDb.instance.allFaculty();
      if (me.isHod) {
        final dept = await AppDb.instance.myDepartment();
        if (!mounted) return;
        setState(() {
          _teachers = all.where((f) => f.department == dept).length;
          _scopeText = dept.isEmpty ? 'Your department' : 'Department of $dept';
        });
      } else {
        if (!mounted) return;
        setState(() {
          _teachers = all.length;
          _scopeText = 'Whole institution';
        });
      }
    } catch (_) {}
  }

  Future<void> _editTeachers() async {
    final c = TextEditingController(text: _teachers > 0 ? '$_teachers' : '');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Number of full-time teachers'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(helperText: 'Used for "papers per teacher". Taken from the faculty list.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text.trim())), child: const Text('OK')),
        ],
      ),
    );
    if (v != null && v > 0) setState(() => _teachers = v);
  }

  Future<void> _share(String name, List<List<Object?>> rows) =>
      shareCsv('NAAC_${name}_${_range.fileTag}.csv', rows, message: 'NAAC $name (${_range.label}) - CoordiNet');

  Widget _report({
    required IconData icon,
    required Color color,
    required String metric,
    required String title,
    required String detail,
    required int count,
    required VoidCallback onExport,
  }) =>
      Card(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
          child: Row(children: [
            colouredIcon(icon, color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(metric, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w700)),
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(detail, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ]),
            ),
            Column(children: [
              Text('$count', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
              TextButton.icon(
                onPressed: count == 0 ? null : onExport,
                icon: Icon(kIsWeb ? Icons.download : Icons.table_view, size: 18),
                label: Text(kIsWeb ? 'Download' : 'Excel'),
              ),
            ]),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const colors = PageColors.naac;
    return Scaffold(
      appBar: colouredAppBar(title: 'NAAC / NBA reports', colors: colors),
      body: StreamBuilder<List<Project>>(
        stream: _projects,
        builder: (context, ps) => StreamBuilder<List<Publication>>(
          stream: _pubs,
          builder: (context, us) {
            if (ps.hasError || us.hasError) {
              return Center(child: Text('Could not load: ${ps.error ?? us.error}'));
            }
            if (!ps.hasData || !us.hasData) return const Center(child: CircularProgressIndicator());
            final projects = ps.data!, pubs = us.data!;
            final d = NaacData.build(projects, pubs, range: _range, teachers: _teachers);
            final summary = d.summaryRows(projects, pubs);
            final years = [for (var y = _thisYear; y >= _thisYear - 9; y--) y];
            return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
              PageBanner(
                icon: Icons.verified_outlined,
                colors: colors,
                text: 'Criterion III tables from the Projects and Publications records'
                    '${_scopeText.isEmpty ? '' : ' • $_scopeText'}. Choose the years, then export each table to Excel.',
                figures: [
                  ('${d.grants.length}', 'projects'),
                  ('₹${d.grantLakh.toStringAsFixed(1)} L', 'grants'),
                  ('${d.journals.length}', 'papers'),
                  ('${d.patents.length}', 'patents'),
                ],
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                child: Row(children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('Last 5 years'),
                      selected: _range.from == _thisYear - 4 && _range.to == _thisYear,
                      onSelected: (_) => setState(() => _range = YearRange(_thisYear - 4, _thisYear)),
                    ),
                  ),
                  for (final y in years)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text('$y'),
                        selected: _range.from == y && _range.to == y,
                        onSelected: (_) => setState(() => _range = YearRange(y, y)),
                      ),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text(
                  'Projects by academic year of start (June to May). Publications and patents by calendar year.',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
              // Year-wise summary
              Card(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ListTile(
                    leading: colouredIcon(Icons.insights, colors.first),
                    title: const Text('Year-wise summary', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: InkWell(
                      onTap: _editTeachers,
                      child: Text('Teachers: ${_teachers == 0 ? 'tap to enter' : _teachers}  ✎'),
                    ),
                    trailing: IconButton(
                      tooltip: kIsWeb ? 'Download summary (Excel)' : 'Share summary (Excel)',
                      icon: Icon(kIsWeb ? Icons.download : Icons.table_view),
                      onPressed: () => _share('Summary', summary),
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    child: DataTable(
                      headingRowHeight: 40,
                      dataRowMinHeight: 36,
                      dataRowMaxHeight: 40,
                      columnSpacing: 18,
                      columns: [
                        for (final h in ['Year', 'Projects', 'Grant (₹ L)', 'Papers', 'Per teacher', 'Books/conf.', 'Patents'])
                          DataColumn(label: Text(h, style: const TextStyle(fontWeight: FontWeight.w700))),
                      ],
                      rows: [
                        for (final r in summary.skip(1))
                          DataRow(cells: [
                            for (var i = 0; i < r.length; i++)
                              DataCell(Text(i == 0 ? '${r[0]}'.split(' ').first : '${r[i] ?? ''}')),
                          ]),
                      ],
                    ),
                  ),
                ]),
              ),
              _report(
                icon: Icons.account_balance,
                color: const Color(0xFF2E7D32),
                metric: 'NAAC 3.1 • NBA research funding',
                title: 'Grants received for research projects',
                detail: 'Sanctioned, ongoing and completed projects: PI, agency, amount, duration. '
                    'Total ₹${d.grantLakh.toStringAsFixed(2)} lakh.',
                count: d.grants.length,
                onExport: () => _share('3.1_Grants', d.grantRows()),
              ),
              _report(
                icon: Icons.article,
                color: const Color(0xFF01579B),
                metric: 'NAAC 3.3 • Research papers in journals',
                title: 'Journal papers',
                detail: 'Title, authors, journal, year, ISSN, DOI, indexing, impact factor.'
                    '${d.papersPerTeacher.isEmpty ? '' : ' ${d.papersPerTeacher} per teacher.'}',
                count: d.journals.length,
                onExport: () => _share('3.3_Journal_papers', d.journalRows()),
              ),
              _report(
                icon: Icons.menu_book,
                color: const Color(0xFF6A1B9A),
                metric: 'NAAC 3.3 • Books, chapters, proceedings',
                title: 'Books, book chapters and conference papers',
                detail: 'Teacher, title, proceedings or publisher, year, ISBN / ISSN.',
                count: d.booksConf.length,
                onExport: () => _share('3.3_Books_chapters_conference', d.bookRows()),
              ),
              _report(
                icon: Icons.lightbulb,
                color: const Color(0xFFEF6C00),
                metric: 'NAAC 3.2 / 3.4 • IPR',
                title: 'Patents filed, published and granted',
                detail: 'Title, inventors, number, status, year, patent office.',
                count: d.patents.length,
                onExport: () => _share('Patents', d.patentRows()),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  'Tip: fill the "Type (Government / Non-Government)" column in Excel. '
                  'Check the metric numbers against the NAAC manual your institution follows.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}
