import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../session.dart';
import 'faculty_tab.dart';
import 'meetings_tab.dart';
import 'scan_screen.dart';

class MeetingDetailScreen extends StatefulWidget {
  final String meetingId;
  const MeetingDetailScreen({super.key, required this.meetingId});

  @override
  State<MeetingDetailScreen> createState() => _MeetingDetailScreenState();
}

/// Live view of one meeting: anyone logged in sees who is present, late or
/// absent, updating as coordinators scan. Coordinators can also scan and edit.
class _MeetingDetailScreenState extends State<MeetingDetailScreen> {
  late final Stream<Meeting?> _meetingStream = AppDb.instance.meetingStream(widget.meetingId);
  late final Stream<List<AttendanceEntry>> _attStream = AppDb.instance.attendanceStream(widget.meetingId);
  late final Stream<List<Faculty>> _facStream = AppDb.instance.facultyStream();

  Meeting? _meeting;
  List<AttendanceEntry> _present = [];
  List<Faculty> _absent = [];
  bool _showAbsent = false;

  bool get _canEdit => Session.instance.current?.isCoordinator ?? false;

  Future<void> _scan() async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => ScanScreen(meeting: _meeting!)));
  }

  Future<void> _manual() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enter faculty code'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(hintText: 'e.g. FAC1023'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Mark')),
        ],
      ),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    var r = await AppDb.instance.markAttendance(_meeting!, code, method: 'Manual');
    if (r.outcome == MarkOutcome.unknown && mounted) {
      final f = await showFacultyForm(context, presetCode: r.code);
      if (f == null) return;
      await AppDb.instance.saveFaculty(f);
      r = await AppDb.instance.markAttendance(_meeting!, f.code, method: 'Manual');
    }
    if (!mounted) return;
    final msg = switch (r.outcome) {
      MarkOutcome.present => '${r.faculty!.name} marked Present',
      MarkOutcome.late => '${r.faculty!.name} marked Late',
      MarkOutcome.duplicate => '${r.faculty!.name} is already marked',
      MarkOutcome.unknown => 'Code ${r.code} is not registered',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _markAbsentAsPresent(Faculty f) async {
    final r = await AppDb.instance.markAttendance(_meeting!, f.code, method: 'Manual');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${f.name} marked ${r.outcome == MarkOutcome.late ? 'Late' : 'Present'}')));
  }

  Future<void> _remove(AttendanceEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove attendance?'),
        content: Text('Remove ${e.name} (${e.code}) from this meeting?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    await AppDb.instance.removeAttendance(widget.meetingId, e.code);
  }

  Future<void> _export() async {
    final m = _meeting!;
    final dt = DateFormat('dd-MM-yyyy hh:mm a');
    final rows = <List<Object?>>[
      ['Meeting', m.title],
      ['Date & time', dt.format(m.start)],
      ['Venue', m.venue],
      ['Present', _present.where((e) => e.status == 'Present').length],
      ['Late', _present.where((e) => e.status == 'Late').length],
      ['Absent', _absent.length],
      [],
      ['S.No', 'Faculty Code', 'Name', 'Department', 'Status', 'Time', 'Method'],
      for (var i = 0; i < _present.length; i++)
        [
          i + 1,
          _present[i].code,
          _present[i].name,
          _present[i].department,
          _present[i].status,
          DateFormat('hh:mm:ss a').format(_present[i].time),
          _present[i].method,
        ],
      for (var i = 0; i < _absent.length; i++)
        [_present.length + i + 1, _absent[i].code, _absent[i].name, _absent[i].department, 'Absent', '', ''],
    ];
    final name = 'Attendance_${m.title}_${DateFormat('yyyy-MM-dd').format(m.start)}.csv';
    await shareCsv(name, rows, message: '${m.title} – attendance');
  }

  Future<void> _edit() async {
    final m = await showMeetingForm(context, existing: _meeting);
    if (m == null) return;
    await AppDb.instance.saveMeeting(m);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete meeting?'),
        content: const Text('This deletes the meeting and all its attendance. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    if (mounted) Navigator.pop(context);
    await AppDb.instance.deleteMeeting(widget.meetingId);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Meeting?>(
      stream: _meetingStream,
      builder: (context, ms) => StreamBuilder<List<AttendanceEntry>>(
        stream: _attStream,
        builder: (context, as) => StreamBuilder<List<Faculty>>(
          stream: _facStream,
          builder: (context, fs) {
            final err = ms.error ?? as.error ?? fs.error;
            if (err != null) {
              return Scaffold(appBar: AppBar(), body: Center(child: Text('Could not load: $err')));
            }
            if (ms.connectionState == ConnectionState.active && ms.data == null) {
              return Scaffold(appBar: AppBar(), body: const Center(child: Text('This meeting was deleted.')));
            }
            if (ms.data == null || !as.hasData || !fs.hasData) {
              return const Scaffold(body: Center(child: CircularProgressIndicator()));
            }
            final faculty = {for (final f in fs.data!) f.code: f};
            _meeting = ms.data;
            _present = [for (final e in as.data!) e.withFaculty(faculty[e.code])];
            final marked = {for (final e in _present) e.code};
            _absent = [for (final f in fs.data!) if (!marked.contains(f.code)) f];
            return _buildScreen(context, _meeting!);
          },
        ),
      ),
    );
  }

  Widget _buildScreen(BuildContext context, Meeting m) {
    final presentN = _present.where((e) => e.status == 'Present').length;
    final lateN = _present.where((e) => e.status == 'Late').length;
    final timeFmt = DateFormat('h:mm a');

    return Scaffold(
      appBar: AppBar(
        title: Text(m.title),
        actions: [
          IconButton(onPressed: _export, icon: const Icon(Icons.share), tooltip: 'Export CSV'),
          if (_canEdit)
            PopupMenuButton<String>(
              onSelected: (v) => v == 'edit' ? _edit() : _delete(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit meeting')),
                PopupMenuItem(value: 'delete', child: Text('Delete meeting')),
              ],
            ),
        ],
      ),
      floatingActionButton: _canEdit
          ? FloatingActionButton.extended(
              onPressed: _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan ID cards'),
            )
          : null,
      body: ListView(
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                '${DateFormat('EEE, d MMM yyyy • h:mm a').format(m.start)}'
                '${m.venue.isNotEmpty ? '  •  ${m.venue}' : ''}\n'
                'Late after ${timeFmt.format(m.lateCutoff)}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                _Stat('Present', presentN, Colors.green),
                _Stat('Late', lateN, Colors.orange),
                _Stat('Absent', _absent.length, Colors.red),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Expanded(
                  child: SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, label: Text('Attended (${_present.length})')),
                      ButtonSegment(value: true, label: Text('Absent (${_absent.length})')),
                    ],
                    selected: {_showAbsent},
                    onSelectionChanged: (s) => setState(() => _showAbsent = s.first),
                  ),
                ),
                if (_canEdit)
                  IconButton(
                    onPressed: _manual,
                    icon: const Icon(Icons.keyboard),
                    tooltip: 'Enter code manually',
                  ),
              ]),
            ),
            const SizedBox(height: 8),
            if (!_showAbsent)
              ..._present.map((e) => ListTile(
                    leading: Icon(
                      e.status == 'Late' ? Icons.schedule : Icons.check_circle,
                      color: e.status == 'Late' ? Colors.orange : Colors.green,
                    ),
                    title: Text(e.name),
                    subtitle: Text('${e.code}  •  ${e.department}'),
                    trailing: Text('${timeFmt.format(e.time)}\n${e.method}',
                        textAlign: TextAlign.right),
                    onLongPress: _canEdit ? () => _remove(e) : null,
                  ))
            else
              ..._absent.map((f) => ListTile(
                    leading: const Icon(Icons.cancel, color: Colors.red),
                    title: Text(f.name),
                    subtitle: Text('${f.code}  •  ${f.department}'),
                    trailing: _canEdit
                        ? TextButton(
                            onPressed: () => _markAbsentAsPresent(f),
                            child: const Text('Mark'),
                          )
                        : null,
                  )),
            if (_canEdit && !_showAbsent && _present.isNotEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Tip: long-press an entry to remove it.',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
              ),
          ],
        ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final int value;
  final Color color;
  const _Stat(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) => Expanded(
        child: Card(
          color: color.withValues(alpha: 0.12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(children: [
              Text('$value',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: color)),
              Text(label),
            ]),
          ),
        ),
      );
}
