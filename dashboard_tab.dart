import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import 'account_screen.dart';
import 'history_screen.dart';
import 'meeting_detail_screen.dart';
import 'notifications_screen.dart';
import 'photo_widgets.dart';
import 'page_banner.dart';

/// Interactive dashboard. Choose a period and department; tap any card, bar
/// or name to see the details behind it.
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
  int _months = 6; // 3, 6, 12, or 0 = all time
  int? _pickedMonth; // index into the month chart
  String? _pickedDept; // expanded department bar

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
      appBar: colouredAppBar(
        title: 'Dashboard',
        colors: PageColors.dashboard,
        actions: [
          IconButton(onPressed: reload, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
          const NotificationBell(),
          const AccountButton(),
          const SizedBox(width: 8),
        ],
      ),
      body: _error != null
          ? Center(child: TextButton(onPressed: reload, child: Text('Could not load. Tap to retry.\n$_error')))
          : _data == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(onRefresh: reload, child: _body(context, _Stats(_data!, _dept, _months))),
    );
  }

  // ---------------- detail sheets ----------------

  void _openMeeting(Meeting m) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: m.id!)));

  void _openFaculty(Faculty f) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => HistoryScreen(facultyCode: f.code)));

  void _sheet(String title, List<Widget> children) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.95,
        builder: (_, scroll) => ListView(controller: scroll, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(title, style: Theme.of(ctx).textTheme.titleLarge),
          ),
          if (children.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nothing to show.')),
          ...children,
        ]),
      ),
    );
  }

  Widget _facultyTile(Faculty f, double pct, {String? extra, bool closeSheet = true}) => ListTile(
        leading: FacultyAvatar(code: f.code, name: f.name),
        title: Text(f.name),
        subtitle: Text([f.code, if (f.department.isNotEmpty) f.department, if (extra != null) extra].join('  •  ')),
        trailing: _Pct(pct),
        onTap: () {
          if (closeSheet) Navigator.pop(context);
          _openFaculty(f);
        },
      );

  Widget _meetingTile(Meeting m, double pct, {bool closeSheet = false}) => ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: const Icon(Icons.event_note),
        title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(DateFormat('EEE d MMM yyyy, h:mm a').format(m.start)),
        trailing: _Pct(pct),
        onTap: () {
          if (closeSheet) Navigator.pop(context);
          _openMeeting(m);
        },
      );

  // ---------------- page ----------------

  Widget _body(BuildContext context, _Stats s) {
    final theme = Theme.of(context);
    final low = s.facultyPct().where((r) => r.$2 < 75).toList()..sort((a, b) => a.$2.compareTo(b.$2));
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
      children: [
        const PageBanner(
          margin: EdgeInsets.zero,
          icon: Icons.insights,
          colors: PageColors.dashboard,
          text: 'Attendance at a glance. Choose a period and department; tap any card, month or department to see the people behind it.',
        ),
        const SizedBox(height: 8),
        // Period
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 3, label: Text('3 mo')),
            ButtonSegment(value: 6, label: Text('6 mo')),
            ButtonSegment(value: 12, label: Text('1 yr')),
            ButtonSegment(value: 0, label: Text('All')),
          ],
          selected: {_months},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() {
            _months = v.first;
            _pickedMonth = null;
          }),
        ),
        const SizedBox(height: 8),
        // Department
        if (s.data.departments.isNotEmpty)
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
              for (final dep in s.data.departments) DropdownMenuItem(value: dep, child: Text(dep)),
            ],
            onChanged: (v) => setState(() {
              _dept = v ?? 'All';
              _pickedDept = null;
            }),
          ),
        const SizedBox(height: 8),
        Text('Tap any card, bar or name for details.', style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),

        // Stat cards
        Row(children: [
          _StatCard('Average\nattendance', '${s.overall.toStringAsFixed(0)}%', _colorFor(s.overall),
              onTap: () => _sheet('Attendance % (lowest first)', [
                    for (final r in s.facultyPct()..sort((a, b) => a.$2.compareTo(b.$2))) _facultyTile(r.$1, r.$2),
                  ])),
          _StatCard('Meetings\nheld', '${s.held.length}', Colors.indigo,
              onTap: () => _sheet('Meetings in this period', [
                    for (final m in s.held) _meetingTile(m, s.pctOf(m), closeSheet: true),
                  ])),
          _StatCard('Faculty', '${s.faculty.length}', Colors.teal,
              onTap: () => _sheet('Faculty', [
                    for (final r in s.facultyPct()
                      ..sort((a, b) => a.$1.name.toLowerCase().compareTo(b.$1.name.toLowerCase())))
                      _facultyTile(r.$1, r.$2),
                  ])),
          _StatCard('Late\narrivals', '${s.lateCount}', Colors.orange,
              onTap: () => _sheet('Late arrivals (most first)', [
                    for (final r in s.lateByFaculty()) _facultyTile(r.$1, s.pctFor(r.$1), extra: '${r.$2} late'),
                  ])),
        ]),

        if (s.held.isEmpty)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Text('Charts appear after the first meeting in this period.', textAlign: TextAlign.center),
          )
        else ...[
          // Monthly trend
          _Section(
            'Monthly attendance',
            subtitle: 'Tap a month to see its meetings',
            child: Column(children: [
              _ColumnChart(
                s.monthBars,
                selected: _pickedMonth,
                onTap: (i) => setState(() => _pickedMonth = _pickedMonth == i ? null : i),
              ),
              if (_pickedMonth != null && _pickedMonth! < s.months.length) ...[
                const Divider(),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(DateFormat('MMMM yyyy').format(s.months[_pickedMonth!]),
                      style: theme.textTheme.titleSmall),
                ),
                ..._monthMeetings(s, s.months[_pickedMonth!]),
              ],
            ]),
          ),

          // Department comparison
          if (_dept == 'All' && s.deptBars.length > 1)
            _Section(
              'Department comparison',
              subtitle: 'Tap a department to see its faculty',
              child: Column(children: [
                for (final b in s.deptBars) ...[
                  _BarRow(
                    b,
                    selected: _pickedDept == b.label,
                    onTap: () => setState(() => _pickedDept = _pickedDept == b.label ? null : b.label),
                  ),
                  if (_pickedDept == b.label) ...[
                    for (final r in s.facultyPctAll().where((r) => r.$1.department.trim() == b.label).toList()
                      ..sort((a, c) => a.$2.compareTo(c.$2)))
                      _facultyTile(r.$1, r.$2, closeSheet: false),
                    TextButton.icon(
                      onPressed: () => setState(() {
                        _dept = b.label;
                        _pickedDept = null;
                      }),
                      icon: const Icon(Icons.filter_alt),
                      label: Text('Show dashboard for ${b.label} only'),
                    ),
                  ],
                ],
              ]),
            ),

          // Best / least attended
          _Section(
            'Best attended meetings',
            child: Column(children: [for (final m in s.ranked.take(3)) _meetingTile(m, s.pctOf(m))]),
          ),
          if (s.ranked.length > 3)
            _Section(
              'Least attended meetings',
              child: Column(children: [for (final m in s.ranked.reversed.take(3)) _meetingTile(m, s.pctOf(m))]),
            ),

          // Below 75%
          _Section(
            low.isEmpty ? 'Everyone is at 75% or above' : 'Below 75% attendance (${low.length})',
            subtitle: low.isEmpty ? null : 'Tap a name to see their history',
            child: low.isEmpty
                ? const ListTile(
                    dense: true,
                    leading: Icon(Icons.check_circle, color: Colors.green),
                    title: Text('No one needs a reminder.'),
                  )
                : Column(children: [
                    for (final r in low.take(10)) _facultyTile(r.$1, r.$2, closeSheet: false),
                    if (low.length > 10)
                      TextButton(
                        onPressed: () =>
                            _sheet('Below 75% attendance', [for (final r in low) _facultyTile(r.$1, r.$2)]),
                        child: Text('Show all ${low.length}'),
                      ),
                  ]),
          ),
        ],
      ],
    );
  }

  List<Widget> _monthMeetings(_Stats s, DateTime mo) {
    final ms = s.held.where((m) => m.start.year == mo.year && m.start.month == mo.month).toList();
    if (ms.isEmpty) return const [ListTile(dense: true, title: Text('No meetings this month.'))];
    return [for (final m in ms) _meetingTile(m, s.pctOf(m))];
  }
}

/// All the numbers for the chosen period and department.
class _Stats {
  final DashboardData data;
  final String dept;
  final int monthsBack;
  final DateTime now = DateTime.now();
  late final List<Faculty> faculty;
  late final List<Meeting> held; // newest first
  late final List<AttendanceEntry> att;
  final Map<String, int> _byMeeting = {};
  final Map<String, int> _byFaculty = {};
  final Map<String, int> _expected = {}; // meeting -> invited people (in this department)
  final Map<String, int> _invitedTo = {}; // faculty -> meetings invited to

  _Stats(this.data, this.dept, this.monthsBack) {
    faculty = dept == 'All' ? data.faculty : data.faculty.where((f) => f.department.trim() == dept).toList();
    final codes = {for (final f in faculty) f.code};
    final from = monthsBack == 0 ? DateTime(2000) : DateTime(now.year, now.month - monthsBack + 1);
    held = data.meetings.where((m) => !m.start.isAfter(now) && !m.start.isBefore(from)).toList();
    final byId = {for (final m in held) m.id: m};
    att = data.attendance.where((e) => codes.contains(e.code) && (byId[e.meetingId]?.invites(e.code) ?? false)).toList();
    for (final m in held) {
      _expected[m.id!] = faculty.where((f) => m.invites(f.code)).length;
    }
    for (final f in faculty) {
      _invitedTo[f.code] = held.where((m) => m.invites(f.code)).length;
    }
    for (final e in att) {
      _byMeeting[e.meetingId] = (_byMeeting[e.meetingId] ?? 0) + 1;
      _byFaculty[e.code] = (_byFaculty[e.code] ?? 0) + 1;
    }
  }

  int get _expectedTotal => _expected.values.fold(0, (a, b) => a + b);
  double get overall => _expectedTotal == 0 ? 0 : att.length * 100 / _expectedTotal;
  int get lateCount => att.where((e) => e.status == 'Late').length;

  double pctOf(Meeting m) => (_expected[m.id] ?? 0) == 0 ? 0 : (_byMeeting[m.id] ?? 0) * 100 / _expected[m.id]!;
  double pctFor(Faculty f) => (_invitedTo[f.code] ?? 0) == 0 ? 0 : (_byFaculty[f.code] ?? 0) * 100 / _invitedTo[f.code]!;

  List<(Faculty, double)> facultyPct() => [for (final f in faculty) (f, pctFor(f))];

  /// Every faculty member (all departments) in this period.
  List<(Faculty, double)> facultyPctAll() {
    final byId = {for (final m in held) m.id: m};
    final n = <String, int>{};
    for (final e in data.attendance) {
      if (byId[e.meetingId]?.invites(e.code) ?? false) n[e.code] = (n[e.code] ?? 0) + 1;
    }
    final out = <(Faculty, double)>[];
    for (final f in data.faculty) {
      final inv = held.where((m) => m.invites(f.code)).length;
      if (inv > 0) out.add((f, (n[f.code] ?? 0) * 100 / inv));
    }
    return out;
  }

  List<(Faculty, int)> lateByFaculty() {
    final n = <String, int>{};
    for (final e in att) {
      if (e.status == 'Late') n[e.code] = (n[e.code] ?? 0) + 1;
    }
    final byCode = {for (final f in faculty) f.code: f};
    final out = <(Faculty, int)>[
      for (final e in n.entries)
        if (byCode[e.key] != null) (byCode[e.key]!, e.value),
    ];
    out.sort((a, b) => b.$2.compareTo(a.$2));
    return out;
  }

  List<Meeting> get ranked => [...held]..sort((a, b) => pctOf(b).compareTo(pctOf(a)));

  late final List<DateTime> months = _months();

  List<DateTime> _months() {
    var n = monthsBack == 0 ? 12 : monthsBack;
    if (monthsBack == 0 && held.isNotEmpty) {
      final first = held.last.start;
      n = ((now.year - first.year) * 12 + now.month - first.month + 1).clamp(1, 24);
    }
    return [for (var i = n - 1; i >= 0; i--) DateTime(now.year, now.month - i)];
  }

  late final List<_Bar> monthBars = [for (final mo in months) _monthBar(mo)];

  _Bar _monthBar(DateTime mo) {
    final ms = held.where((m) => m.start.year == mo.year && m.start.month == mo.month).toList();
    final ids = {for (final m in ms) m.id};
    final n = att.where((e) => ids.contains(e.meetingId)).length;
    final exp = ms.fold<int>(0, (a, m) => a + (_expected[m.id] ?? 0));
    final p = exp == 0 ? null : n * 100 / exp;
    return _Bar(DateFormat(months.length > 12 ? 'MMM\nyy' : 'MMM').format(mo), p, ms.isEmpty ? '–' : '${ms.length}');
  }

  late final List<_Bar> deptBars = _deptBars();

  List<_Bar> _deptBars() {
    final ids = {for (final m in held) m.id};
    final bars = <_Bar>[];
    for (final dep in data.departments) {
      final fs = data.faculty.where((f) => f.department.trim() == dep).map((f) => f.code).toSet();
      final byId = {for (final m in held) m.id: m};
      final n = data.attendance
          .where((e) => fs.contains(e.code) && ids.contains(e.meetingId) && byId[e.meetingId]!.invites(e.code))
          .length;
      final exp = held.fold<int>(0, (a, m) => a + fs.where(m.invites).length);
      final p = exp == 0 ? null : n * 100 / exp;
      bars.add(_Bar(dep, p, '${fs.length} faculty'));
    }
    bars.sort((a, b) => (b.value ?? -1).compareTo(a.value ?? -1));
    return bars;
  }
}

Color _colorFor(double p) => p >= 75 ? Colors.green : (p >= 50 ? Colors.orange : Colors.red);

class _Bar {
  final String label;
  final double? value; // percent, null = no data
  final String note;
  const _Bar(this.label, this.value, this.note);
}

class _Pct extends StatelessWidget {
  final double value;
  const _Pct(this.value);

  @override
  Widget build(BuildContext context) => Text('${value.toStringAsFixed(0)}%',
      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: _colorFor(value)));
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final VoidCallback onTap;
  const _StatCard(this.label, this.value, this.color, {required this.onTap});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Card(
          color: color.withValues(alpha: 0.10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
              child: Column(children: [
                Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
                const SizedBox(height: 2),
                Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
                Icon(Icons.expand_more, size: 14, color: color),
              ]),
            ),
          ),
        ),
      );
}

class _Section extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;
  const _Section(this.title, {this.subtitle, required this.child});

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(top: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (subtitle != null)
              Text(subtitle!, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline)),
            const SizedBox(height: 8),
            child,
          ]),
        ),
      );
}

/// Vertical bars, one per month. Tap to select.
class _ColumnChart extends StatelessWidget {
  final List<_Bar> bars;
  final int? selected;
  final ValueChanged<int> onTap;
  const _ColumnChart(this.bars, {required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final narrow = bars.length > 8;
    return SizedBox(
      height: 210,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < bars.length; i++)
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => onTap(i),
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: narrow ? 1 : 4, vertical: 2),
                decoration: BoxDecoration(
                  color: selected == i ? scheme.primary.withValues(alpha: 0.10) : null,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Text(bars[i].value == null ? '' : '${bars[i].value!.toStringAsFixed(0)}%',
                      style: TextStyle(fontSize: narrow ? 9 : 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 400),
                    curve: Curves.easeOut,
                    height: 120 * ((bars[i].value ?? 0).clamp(0, 100) / 100) + 2,
                    decoration: BoxDecoration(
                      color: bars[i].value == null ? scheme.outlineVariant : _colorFor(bars[i].value!),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                      border: selected == i ? Border.all(color: scheme.primary, width: 2) : null,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(bars[i].label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: narrow ? 9 : 12,
                          fontWeight: selected == i ? FontWeight.bold : FontWeight.normal)),
                  Text(bars[i].note, style: TextStyle(fontSize: narrow ? 8 : 10, color: scheme.outline)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

/// One horizontal bar with label and percentage. Tap to expand.
class _BarRow extends StatelessWidget {
  final _Bar b;
  final bool selected;
  final VoidCallback onTap;
  const _BarRow(this.b, {required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final outline = Theme.of(context).colorScheme.outline;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(selected ? Icons.expand_less : Icons.expand_more, size: 18, color: outline),
            const SizedBox(width: 4),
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
                style:
                    TextStyle(fontWeight: FontWeight.bold, color: b.value == null ? outline : _colorFor(b.value!))),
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
    );
  }
}
