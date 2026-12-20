import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../qr_parser.dart';
import '../session.dart';
import 'meeting_detail_screen.dart';
import 'photo_widgets.dart';
import 'page_banner.dart';

/// Attendance history of one faculty member: every meeting with
/// Present / Late / Absent, plus totals and attendance %.
class HistoryScreen extends StatefulWidget {
  final String facultyCode;

  /// When shown as a tab (faculty's "My attendance"), there is no back button.
  final bool asTab;
  final List<Widget> actions;

  const HistoryScreen({super.key, required this.facultyCode, this.asTab = false, this.actions = const []});

  @override
  State<HistoryScreen> createState() => HistoryScreenState();
}

class HistoryScreenState extends State<HistoryScreen> {
  List<HistoryRow>? _rows;
  Faculty? _faculty;
  String _filter = 'All';
  Object? _error;

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void didUpdateWidget(HistoryScreen old) {
    super.didUpdateWidget(old);
    if (old.facultyCode != widget.facultyCode) reload();
  }

  Future<void> reload() async {
    try {
      final code = normalizeCode(widget.facultyCode);
      final rows = await AppDb.instance.historyFor(code);
      final f = await AppDb.instance.getFaculty(code);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _faculty = f;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Coordinators can set anyone's photo; faculty can set their own.
  bool get _canSetPhoto {
    final u = Session.instance.current;
    if (u == null || widget.facultyCode.trim().isEmpty) return false;
    return u.isCoordinator || normalizeCode(u.facultyCode) == normalizeCode(widget.facultyCode);
  }

  Future<void> _changePhoto(BuildContext context) async {
    final has = await AppDb.instance.getPhoto(widget.facultyCode) != null;
    if (context.mounted) await pickFacultyPhoto(context, widget.facultyCode, hasPhoto: has);
  }

  Future<void> _export(List<HistoryRow> rows) async {
    final f = _faculty;
    final dt = DateFormat('dd-MM-yyyy hh:mm a');
    await shareCsv('Attendance_History_${widget.facultyCode}.csv', [
      ['Faculty Code', widget.facultyCode],
      ['Name', f?.name ?? ''],
      ['Department', f?.department ?? ''],
      [],
      ['S.No', 'Meeting', 'Date & time', 'Venue', 'Status', 'Scan time', 'Method'],
      for (var i = 0; i < rows.length; i++)
        [
          i + 1,
          rows[i].meeting.title,
          dt.format(rows[i].meeting.start),
          rows[i].meeting.venue,
          rows[i].status,
          rows[i].entry == null ? '' : DateFormat('hh:mm:ss a').format(rows[i].entry!.time),
          rows[i].entry?.method ?? '',
        ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final title = widget.asTab ? 'My attendance' : (_faculty?.name ?? widget.facultyCode);
    return Scaffold(
      appBar: colouredAppBar(
        title: title,
        colors: PageColors.history,
        automaticallyImplyLeading: !widget.asTab,
        actions: [
          if (rows != null && rows.isNotEmpty)
            IconButton(onPressed: () => _export(rows), icon: const Icon(Icons.share), tooltip: 'Export CSV'),
          ...widget.actions,
        ],
      ),
      body: _error != null
          ? _Message('Could not load history.\n$_error', onRetry: reload)
          : rows == null
              ? const Center(child: CircularProgressIndicator())
              : widget.facultyCode.trim().isEmpty
                  ? const _Message('Add your faculty code (profile icon → Edit my details) to see your attendance.')
                  : RefreshIndicator(onRefresh: reload, child: _body(context, rows)),
    );
  }

  Widget _body(BuildContext context, List<HistoryRow> rows) {
    final present = rows.where((r) => r.status == 'Present').length;
    final late = rows.where((r) => r.status == 'Late').length;
    final absent = rows.where((r) => r.status == 'Absent').length;
    final pct = rows.isEmpty ? 0.0 : (present + late) * 100 / rows.length;
    final color = pct >= 75 ? Colors.green : (pct >= 50 ? Colors.orange : Colors.red);
    final shown = _filter == 'All' ? rows : rows.where((r) => r.status == _filter).toList();
    final fmt = DateFormat('EEE, d MMM yyyy • h:mm a');
    final t = DateFormat('h:mm a');

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        PageBanner(
          icon: Icons.history,
          colors: PageColors.history,
          text: widget.asTab
              ? 'Every meeting you were invited to, and whether you were present, late or absent.'
              : 'Every meeting this person was invited to, with their status.',
          figures: [
            ('${pct.toStringAsFixed(0)}%', 'attendance'),
            ('$present', 'present'),
            ('$late', 'late'),
            ('$absent', 'absent'),
          ],
        ),
        ListTile(
          leading: GestureDetector(
            onTap: _canSetPhoto ? () => _changePhoto(context) : null,
            child: Stack(clipBehavior: Clip.none, children: [
              FacultyAvatar(code: widget.facultyCode, name: _faculty?.name ?? '', radius: 28),
              if (_canSetPhoto)
                const Positioned(
                  right: -4,
                  bottom: -4,
                  child: CircleAvatar(radius: 11, child: Icon(Icons.camera_alt, size: 13)),
                ),
            ]),
          ),
          title: Text(_faculty?.name ?? 'Faculty code ${widget.facultyCode}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text([widget.facultyCode, if ((_faculty?.department ?? '').isNotEmpty) _faculty!.department]
              .join('  •  ')),
          trailing: Text('${pct.toStringAsFixed(0)}%',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: color)),
        ),
        if (_faculty == null)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text('This code is not in the faculty list yet. Ask a coordinator to add it.',
                style: TextStyle(color: Colors.orange)),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: LinearProgressIndicator(
              value: pct / 100, color: color, backgroundColor: color.withValues(alpha: 0.15)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(children: [
            _Count('Present', present, Colors.green),
            _Count('Late', late, Colors.orange),
            _Count('Absent', absent, Colors.red),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            for (final f in const ['All', 'Present', 'Late', 'Absent'])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(f),
                  selected: _filter == f,
                  onSelected: (_) => setState(() => _filter = f),
                ),
              ),
          ]),
        ),
        if (rows.isEmpty)
          const Padding(padding: EdgeInsets.all(32), child: Text('No meetings yet.', textAlign: TextAlign.center)),
        for (final r in shown)
          ListTile(
            leading: Icon(
              switch (r.status) { 'Present' => Icons.check_circle, 'Late' => Icons.schedule, _ => Icons.cancel },
              color: switch (r.status) { 'Present' => Colors.green, 'Late' => Colors.orange, _ => Colors.red },
            ),
            title: Text(r.meeting.title),
            subtitle: Text([fmt.format(r.meeting.start), if (r.meeting.venue.isNotEmpty) r.meeting.venue].join('\n')),
            isThreeLine: r.meeting.venue.isNotEmpty,
            trailing: Text(
              r.entry == null ? 'Absent' : '${r.status}\n${t.format(r.entry!.time)}',
              textAlign: TextAlign.right,
            ),
            onTap: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: r.meeting.id!))),
          ),
      ],
    );
  }
}

class _Count extends StatelessWidget {
  final String label;
  final int value;
  final Color color;
  const _Count(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) => Expanded(
        child: Card(
          color: color.withValues(alpha: 0.12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(children: [
              Text('$value', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
              Text(label),
            ]),
          ),
        ),
      );
}

class _Message extends StatelessWidget {
  final String text;
  final VoidCallback? onRetry;
  const _Message(this.text, {this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(text, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ]),
        ),
      );
}
