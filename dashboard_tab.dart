import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import 'account_screen.dart';
import 'meeting_detail_screen.dart';

/// Attendance at a glance: totals, monthly trend, department comparison,
/// best and least attended meetings, and who is below 75%.
/// Only meetings that have already started are counted.
class DashboardTab extends StatefulWidget {
  const DashboardTab({super.key});

  @override
  State<DashboardTab> createState() => DashboardTabState();
}

class DashboardTabState extends State<DashboardTab> {
  DashboardData? _data;
  Object? _error;
  String _dept = 'All';

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final d = await AppDb.instance.dashboard();
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = null;
        if (_dept != 'All' && !d.departments.contains(_dept)) _dept = 'All';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: [
          IconButton(onPressed: reload, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
          const AccountButton(),
          const SizedBox(width: 8),
        ],
      ),
      body: _error != null
          ? Center(child: TextButton(onPressed: reload, child: Text('Could not load. Tap to retry.\n$_error')))
          : _data == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(onRefresh: reload, child: _body(context, _data!)),
    );
  }

  Widget _body(BuildContext context, DashboardData d) {
    final now = DateTime.now();
    final faculty = _dept == 'All' ? d.faculty : d.faculty.where((f) => f.department.trim() == _dept).toList();
    final codes = {for (final f in faculty) f.code};
    final held = d.meetings.where((m) => !m.start.isAfter(now)).toList(); // newest first
    final heldIds = {for (final m in held) m.id};
    final att = d.attendance.where((e) => codes.contains(e.code) && heldIds.contains(e.meetingId)).toList();

    final byMeeting = <String, int>{};
    for (final e in att) {
      byMeeting[e.meetingId] = (byMeeting[e.meetingId] ?? 0) + 1;
    }
    double pctOf(Meeting m) => faculty.isEmpty ? 0 : (byMeeting[m.id] ?? 0) * 100 / faculty.length;

    final possible = held.length * faculty.length;
    final overall = possible == 0 ? 0.0 : att.length * 100 / possible;
    final lateCount = att.where((e) => e.status == 'Late').length;

    // Monthly trend: last 6 months.
    final months = [for (var i = 5; i >= 0; i--) DateTime(now.year, now.month - i)];
    final monthBars = <_Bar>[
      for (final mo in months)
        () {
          final ms = held.where((m) => m.start.year == mo.year && m.start.month == mo.month).toList();
          final ids = {for (final m in ms) m.id};
          final n = att.where((e) => ids.contains(e.meetingId)).length;
          final p = (ms.isEmpty || faculty.isEmpty) ? null : n * 100 / (ms.length * faculty.length);
          return _Bar(DateFormat('MMM').format(mo), p, ms.isEmpty ? '–' : '${ms.length} mtg');
        }(),
    ];

    // Department comparison (only when showing all departments).
    final deptBars = <_Bar>[];
    if (_dept == 'All') {
      for (final dep in d.departments) {
        final fs = d.faculty.where((f) => f.department.trim() == dep).map((f) => f.code).toSet();
        final n = d.attendance.where((e) => fs.contains(e.code) && heldIds.contains(e.meetingId)).length;
        final p = (held.isEmpty || fs.isEmpty) ? null : n * 100 / (held.length * fs.length);
        deptBars.add(_Bar(dep, p, '${fs.length} faculty'));
      }
      deptBars.sort((a, b) => (b.value ?? -1).compareTo(a.value ?? -1));
    }

    // Best / least attended meetings.
    final ranked = [...held]..sort((a, b) => pctOf(b).compareTo(pctOf(a)));
    final best = ranked.take(3).toList();
    final worst = ranked.reversed.take(3).toList();

    // Faculty below 75%.
    final perFaculty = <String, int>{};
    for (final e in att) {
      perFaculty[e.code] = (perFaculty[e.code] ?? 0) + 1;
    }
    final low = held.isEmpty
        ? <(Faculty, double)>[]
        : ([
            for (final f in faculty) (f, (perFaculty[f.code] ?? 0) * 100 / held.length),
          ].where((r) => r.$2 < 75).toList()
          ..sort((a, b) => a.$2.compareTo(b.$2)));

    final fmt = DateFormat('d MMM yyyy');

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
      children: [
        if (d.departments.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey(_dept),
            initialValue: _dept,
            decoration: const InputDecoration(
              labelText: 'Department',
              prefixIcon: Icon(Icons.apartment),
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              const DropdownMenuItem(value: 'All', child: Text('All departments')),
              for (final dep in d.departments) DropdownMenuItem(value: dep, child: Text(dep)),
            ],
            onChanged: (v) => setState(() => _dept = v ?? 'All'),
          ),
        const SizedBox(height: 8),
        Row(children: [
          _StatCard('Average\nattendance', '${overall.toStringAsFixed(0)}%', _colorFor(overall)),
          _StatCard('Meetings\nheld', '${held.length}', Colors.indigo),
          _StatCard('Faculty', '${faculty.length}', Colors.teal),
          _StatCard('Late\narrivals', '$lateCount', Colors.orange),
        ]),
        if (held.isEmpty)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Text('Charts appear after the first meeting has been held.', textAlign: TextAlign.center),
          )
        else ...[
          _Section('Monthly attendance (last 6 months)', child: _ColumnChart(monthBars)),
          if (deptBars.length > 1) _Section('Department comparison', child: _BarList(deptBars)),
          _Section(
            'Best attended meetings',
            child: Column(children: [for (final m in best) _meetingTile(context, m, pctOf(m), fmt)]),
          ),
          if (ranked.length > 3)
            _Section(
              'Least attended meetings',
              child: Column(children: [for (final m in worst) _meetingTile(context, m, pctOf(m), fmt)]),
            ),
          _Section(
            low.isEmpty ? 'Everyone is at 75% or above' : 'Below 75% attendance (${low.length})',
            child: low.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(8),
                    child: Row(children: [
                      Icon(Icons.check_circle, color: Colors.green),
                      SizedBox(width: 8),
                      Text('No one needs a reminder.'),
                    ]),
                  )
                : _BarList([
                    for (final r in low.take(10))
                      _Bar(r.$1.name, r.$2, r.$1.department.isEmpty ? r.$1.code : r.$1.department),
                  ]),
          ),
        ],
      ],
    );
  }

  Widget _meetingTile(BuildContext context, Meeting m, double pct, DateFormat fmt) => ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(fmt.format(m.start)),
        trailing: Text('${pct.toStringAsFixed(0)}%',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: _colorFor(pct))),
        onTap: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: m.id!))),
      );
}

Color _colorFor(double p) => p >= 75 ? Colors.green : (p >= 50 ? Colors.orange : Colors.red);

class _Bar {
  final String label;
  final double? value; // percent, null = no data
  final String note;
  const _Bar(this.label, this.value, this.note);
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _StatCard(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) => Expanded(
        child: Card(
          color: color.withValues(alpha: 0.10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
            child: Column(children: [
              Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
              const SizedBox(height: 2),
              Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
            ]),
          ),
        ),
      );
}

class _Section extends StatelessWidget {
  final String title;
  final Widget child;
  const _Section(this.title, {required this.child});

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(top: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            child,
          ]),
        ),
      );
}

/// Vertical bars, one per month.
class _ColumnChart extends StatelessWidget {
  final List<_Bar> bars;
  const _ColumnChart(this.bars);

  @override
  Widget build(BuildContext context) {
    final outline = Theme.of(context).colorScheme.outlineVariant;
    return SizedBox(
      height: 190,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final b in bars)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text(b.value == null ? '' : '${b.value!.toStringAsFixed(0)}%',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Container(
                  height: 120 * ((b.value ?? 0).clamp(0, 100) / 100) + 2,
                  decoration: BoxDecoration(
                    color: b.value == null ? outline : _colorFor(b.value!),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                  ),
                ),
                const SizedBox(height: 4),
                Text(b.label, style: const TextStyle(fontSize: 12)),
                Text(b.note, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.outline)),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// Horizontal bars with a label and percentage.
class _BarList extends StatelessWidget {
  final List<_Bar> bars;
  const _BarList(this.bars);

  @override
  Widget build(BuildContext context) {
    final outline = Theme.of(context).colorScheme.outline;
    return Column(children: [
      for (final b in bars)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text.rich(
                  TextSpan(text: b.label, children: [
                    TextSpan(text: '  ${b.note}', style: TextStyle(fontSize: 11, color: outline)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(b.value == null ? '–' : '${b.value!.toStringAsFixed(0)}%',
                  style: TextStyle(fontWeight: FontWeight.bold, color: b.value == null ? outline : _colorFor(b.value!))),
            ]),
            const SizedBox(height: 3),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: ((b.value ?? 0) / 100).clamp(0, 1),
                minHeight: 8,
                color: b.value == null ? outline : _colorFor(b.value!),
                backgroundColor: outline.withValues(alpha: 0.15),
              ),
            ),
          ]),
        ),
    ]);
  }
}
