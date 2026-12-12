import 'package:flutter/material.dart';

import '../csv_utils.dart';
import '../db.dart';

/// Attendance percentage of every faculty member across all meetings.
class ReportsTab extends StatefulWidget {
  const ReportsTab({super.key});

  @override
  State<ReportsTab> createState() => ReportsTabState();
}

class ReportsTabState extends State<ReportsTab> {
  List<FacultySummary> _rows = [];
  bool _lowFirst = false;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final r = await AppDb.instance.facultySummary();
    if (!mounted) return;
    setState(() {
      _rows = r;
      _sort();
    });
  }

  void _sort() {
    if (_lowFirst) {
      _rows.sort((a, b) => a.percent.compareTo(b.percent));
    } else {
      _rows.sort((a, b) => a.faculty.name.toLowerCase().compareTo(b.faculty.name.toLowerCase()));
    }
  }

  Future<void> _export() async {
    await shareCsv('Faculty_Attendance_Summary.csv', [
      ['Faculty Code', 'Name', 'Department', 'Meetings attended', 'Late', 'Total meetings', 'Attendance %'],
      for (final s in _rows)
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
    final total = _rows.isEmpty ? 0 : _rows.first.totalMeetings;
    return Scaffold(
      appBar: AppBar(
        title: Text('Reports • $total meetings'),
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
        ],
      ),
      body: _rows.isEmpty
          ? const Center(child: Text('Add faculty and hold meetings to see reports.'))
          : RefreshIndicator(
              onRefresh: reload,
              child: ListView.builder(
                itemCount: _rows.length,
                itemBuilder: (_, i) {
                  final s = _rows[i];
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
                    trailing: Text('${s.percent.toStringAsFixed(0)}%',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: c)),
                  );
                },
              ),
            ),
    );
  }
}
