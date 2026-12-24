import 'package:flutter/material.dart';

import '../csv_utils.dart';
import '../db.dart';
import 'account_screen.dart';
import 'notifications_screen.dart';
import 'dept_filter.dart';
import 'history_screen.dart';
import 'page_banner.dart';

/// Attendance percentage of every faculty member across all meetings.
class ReportsTab extends StatefulWidget {
  const ReportsTab({super.key});

  @override
  State<ReportsTab> createState() => ReportsTabState();
}

class ReportsTabState extends State<ReportsTab> {
  List<FacultySummary> _rows = [];
  bool _lowFirst = false;
  String _dept = 'All';
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final r = await AppDb.instance.facultySummary();
      if (!mounted) return;
      setState(() {
        _rows = r;
        _sort();
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e;
        });
      }
    }
  }

  void _sort() {
    if (_lowFirst) {
      _rows.sort((a, b) => a.percent.compareTo(b.percent));
    } else {
      _rows.sort((a, b) => a.faculty.name.toLowerCase().compareTo(b.faculty.name.toLowerCase()));
    }
  }

  List<FacultySummary> get _shown => [for (final r in _rows) if (inDept(r.faculty.department, _dept)) r];

  Future<void> _export() async {
    await shareCsv(_dept == 'All' ? 'Faculty_Attendance_Summary.csv' : 'Faculty_Attendance_$_dept.csv', [
      ['Faculty Code', 'Name', 'Department', 'Meetings attended', 'Late', 'Meetings invited', 'Attendance %'],
      for (final s in _shown)
        [
          s.faculty.code,
          s.faculty.name,
          s.faculty.department,
          s.attended,
          s.late,
          s.totalMeetings,
          s.percent.toStringAsFixed(1),
        ],
    ]);
  }

  Color _color(double p) => p >= 75 ? Colors.green : (p >= 50 ? Colors.orange : Colors.red);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: colouredAppBar(
        title: 'Reports • ${_rows.length} people',
        colors: PageColors.reports,
        actions: [
          IconButton(
            tooltip: _lowFirst ? 'Sort by name' : 'Lowest attendance first',
            icon: Icon(_lowFirst ? Icons.sort_by_alpha : Icons.trending_down),
            onPressed: () => setState(() {
              _lowFirst = !_lowFirst;
              _sort();
            }),
          ),
          IconButton(onPressed: _export, icon: const Icon(Icons.share), tooltip: 'Export CSV'),
          const NotificationBell(),
          const AccountButton(),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: TextButton(onPressed: reload, child: Text('Could not load reports. Tap to retry.\n$_error')))
          : _rows.isEmpty
          ? const Center(child: Text('Add faculty and hold meetings to see reports.'))
          : Column(children: [
              PageBanner(
                icon: Icons.bar_chart,
                colors: PageColors.reports,
                text: 'Attendance % for each person, counted only over meetings they were invited to. Green 75% and above, orange 50–74%, red below 50%.',
                figures: [
                  ('${_shown.length}', 'people'),
                  (_shown.isEmpty ? '–' : '${(_shown.fold<double>(0, (a, r) => a + r.percent) / _shown.length).toStringAsFixed(0)}%', 'average'),
                  ('${_shown.where((r) => r.percent < 75).length}', 'below 75%'),
                ],
              ),
              DeptFilter(
                departments: departmentsOf(_rows.map((r) => r.faculty)),
                selected: _dept,
                onChanged: (d) => setState(() => _dept = d),
              ),
              if (_dept != 'All') _deptSummary(),
              Expanded(child: RefreshIndicator(
              onRefresh: reload,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: _shown.length,
                itemBuilder: (_, i) {
                  final s = _shown[i];
                  final c = _color(s.percent);
                  return ListTile(
                    title: Text(s.faculty.name),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${s.faculty.code}  •  ${s.attended}/${s.totalMeetings} attended'
                          '${s.late > 0 ? '  •  ${s.late} late' : ''}'),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: s.totalMeetings == 0 ? 0 : s.attended / s.totalMeetings,
                        color: c,
                        backgroundColor: c.withValues(alpha: 0.15),
                      ),
                    ]),
                    onTap: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => HistoryScreen(facultyCode: s.faculty.code))),
                    trailing: Text('${s.percent.toStringAsFixed(0)}%',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: c)),
                  );
                },
              ),
            )),
            ]),
    );
  }

  Widget _deptSummary() {
    final rows = _shown;
    final avg = rows.isEmpty ? 0.0 : rows.map((r) => r.percent).reduce((a, b) => a + b) / rows.length;
    return ListTile(
      dense: true,
      title: Text('$_dept: ${rows.length} faculty'),
      trailing: Text('Average ${avg.toStringAsFixed(0)}%',
          style: TextStyle(fontWeight: FontWeight.bold, color: _color(avg))),
    );
  }
}
