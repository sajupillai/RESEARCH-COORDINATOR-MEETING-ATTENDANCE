import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../session.dart';
import 'dept_filter.dart';
import 'faculty_tab.dart';
import 'geo_photo.dart';
import 'host_change.dart';
import 'meetings_tab.dart';
import 'minutes_screen.dart';
import 'photo_widgets.dart';
import 'scan_screen.dart';
import 'page_banner.dart';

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
  // A faculty member who was made host cannot read the whole faculty list:
  // then the lists show faculty codes instead of names.
  late final Stream<List<Faculty>> _facStream = AppDb.instance.facultyStream().transform(
      StreamTransformer<List<Faculty>, List<Faculty>>.fromHandlers(handleError: (e, st, sink) => sink.add(const [])));
  Map<String, Faculty> _facultyMap = const {};

  Meeting? _meeting;
  List<AttendanceEntry> _present = [];
  List<Faculty> _absent = [];
  bool _showAbsent = false;
  String _dept = 'All';
  List<String> _departments = [];

  /// Only the host can scan, edit, write minutes and delete.
  bool get _canEdit {
    final me = Session.instance.current;
    final m = _meeting;
    if (me == null || m == null) return false;
    return m.hostUid.isNotEmpty ? m.hostUid == me.uid : me.isAdmin;
  }

  /// Who may see the full present / absent lists: the host, admin,
  /// management and the principal. Others see only their own status.
  bool get _seesLists {
    final me = Session.instance.current;
    if (me == null) return false;
    return _canEdit || me.canViewAll || me.isPrincipal;
  }

  bool get _invitedMe {
    final me = Session.instance.current;
    return me != null && me.facultyCode.isNotEmpty && (_meeting?.invitees.contains(me.facultyCode) ?? false);
  }

  /// Opens the online meeting link; invited people are marked present/late.
  Future<void> _join() async {
    final m = _meeting!;
    final me = Session.instance.current!;
    final now = DateTime.now();
    final window = now.isAfter(m.start.subtract(const Duration(minutes: 15))) && now.isBefore(m.end);
    String? msg;
    if (_invitedMe && window) {
      try {
        final r = await AppDb.instance.joinOnline(m, code: me.facultyCode, name: me.name);
        msg = r == null ? null : 'You are marked ${r == MarkOutcome.late ? 'Late' : 'Present'}';
      } catch (e) {
        msg = 'Could not mark attendance: $e';
      }
    } else if (_invitedMe && now.isBefore(m.start)) {
      msg = 'Attendance is marked when you join from 15 minutes before the start.';
    }
    final link = m.onlineLink.trim();
    final uri = Uri.tryParse(link.startsWith('http') ? link : 'https://$link');
    final ok = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((Object _) => false);
    if (!mounted) return;
    if (!ok) msg = '${msg == null ? '' : '$msg. '}Could not open the link. It is copied — paste it in your browser.';
    if (!ok) await Clipboard.setData(ClipboardData(text: link));
    if (msg != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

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
    if (r.outcome == MarkOutcome.unknown && mounted && (Session.instance.current?.isAdmin ?? false)) {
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
      builder: (context, ms) {
        if (ms.hasData && ms.data != null) _meeting = ms.data;
        if (!ms.hasError && ms.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (ms.hasError || ms.data == null || _seesLists) return _fullView(context, ms);
        return _MyStatusView(meeting: ms.data!, onJoin: _join, invited: _invitedMe);
      },
    );
  }

  Widget _fullView(BuildContext context, AsyncSnapshot<Meeting?> ms) {
    return Builder(
      builder: (context) => StreamBuilder<List<AttendanceEntry>>(
        stream: _attStream,
        builder: (context, as) => StreamBuilder<List<Faculty>>(
          stream: _facStream,
          builder: (context, fs) {
            final err = ms.error ?? as.error ?? fs.error;
            if (err != null) {
              final denied = err.toString().contains('permission-denied');
              return Scaffold(
                appBar: AppBar(),
                body: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(denied ? 'This meeting was deleted, or you are not invited to it.' : 'Could not load: $err',
                        textAlign: TextAlign.center),
                  ),
                ),
              );
            }
            if (ms.connectionState == ConnectionState.active && ms.data == null) {
              return Scaffold(appBar: AppBar(), body: const Center(child: Text('This meeting was deleted.')));
            }
            if (ms.data == null || !as.hasData || !fs.hasData) {
              return const Scaffold(body: Center(child: CircularProgressIndicator()));
            }
            final faculty = {for (final f in fs.data!) f.code: f};
            _facultyMap = faculty;
            _meeting = ms.data;
            _departments = departmentsOf(fs.data!);
            if (!_departments.contains(_dept)) _dept = 'All';
            final allPresent = [for (final e in as.data!) e.withFaculty(faculty[e.code])];
            final marked = {for (final e in allPresent) e.code};
            _present = [for (final e in allPresent) if (inDept(e.department, _dept)) e];
            final expected = _meeting!.invitees.isEmpty
                ? fs.data!
                : [for (final c in _meeting!.invitees) faculty[c] ?? Faculty(code: c, name: c)];
            _absent = [
              for (final f in expected)
                if (!marked.contains(f.code) && inDept(f.department, _dept)) f
            ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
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
      appBar: colouredAppBar(
        title: m.title,
        colors: m.portfolio == 'rnd' ? PageColors.rndMeetings : PageColors.meetings,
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
      floatingActionButton: _canEdit && m.isInPerson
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
                'Ends ${timeFmt.format(m.end)}  •  Late after ${timeFmt.format(m.lateCutoff)}\n'
                '${m.hostUid == Session.instance.current?.uid ? 'You host' : 'Host: ${m.hostName.isEmpty ? '—' : m.hostName}'}'
                '  •  ${m.invitees.isEmpty ? 'Everyone' : '${m.invitees.length} invited'}'
                '  •  ${meetingType(m.type).label}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            HostCard(meeting: m, faculty: _facultyMap),
            if (m.isOnline) _OnlineCard(meeting: m, onJoin: _join, invited: _invitedMe),
            _AgendaCard(meeting: m, canEdit: _canEdit),
            MinutesFilesCard(meeting: m, canEdit: _canEdit),
            MeetingPhotosCard(meeting: m, canEdit: _canEdit),
            DeptFilter(
              departments: _departments,
              selected: _dept,
              onChanged: (d) => setState(() => _dept = d),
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
                    leading: Badge(
                      backgroundColor: e.status == 'Late' ? Colors.orange : Colors.green,
                      label: Icon(e.status == 'Late' ? Icons.schedule : Icons.check,
                          size: 10, color: Colors.white),
                      child: FacultyAvatar(code: e.code, name: e.name),
                    ),
                    title: Text(e.name),
                    subtitle: Text('${e.code}  •  ${e.department}'),
                    trailing: Text('${timeFmt.format(e.time)}\n${e.method}',
                        textAlign: TextAlign.right),
                    onLongPress: _canEdit ? () => _remove(e) : null,
                  ))
            else
              ..._absent.map((f) => ListTile(
                    leading: Badge(
                      backgroundColor: Colors.red,
                      label: const Icon(Icons.close, size: 10, color: Colors.white),
                      child: FacultyAvatar(code: f.code, name: f.name),
                    ),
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

/// What a faculty member sees: the meeting, agenda, minutes, photos and
/// only their own attendance.
class _MyStatusView extends StatelessWidget {
  final Meeting meeting;
  final VoidCallback onJoin;
  final bool invited;
  const _MyStatusView({required this.meeting, required this.onJoin, required this.invited});

  @override
  Widget build(BuildContext context) {
    final m = meeting;
    final me = Session.instance.current!;
    final timeFmt = DateFormat('h:mm a');
    return Scaffold(
      appBar: colouredAppBar(title: m.title, colors: m.portfolio == 'rnd' ? PageColors.rndMeetings : PageColors.meetings),
      body: ListView(padding: const EdgeInsets.only(bottom: 48), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            '${DateFormat('EEE, d MMM yyyy • h:mm a').format(m.start)}'
            '${m.venue.isNotEmpty ? '  •  ${m.venue}' : ''}\n'
            'Ends ${timeFmt.format(m.end)}  •  Late after ${timeFmt.format(m.lateCutoff)}\n'
            'Host: ${m.hostName.isEmpty ? '—' : m.hostName}',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        if (m.isOneToOne || m.hostHistory.isNotEmpty) HostCard(meeting: m),
        if (m.isOnline) _OnlineCard(meeting: m, onJoin: onJoin, invited: invited),
        if (me.facultyCode.isNotEmpty)
          StreamBuilder<AttendanceEntry?>(
            stream: AppDb.instance.myAttendanceStream(m.id!, me.facultyCode),
            builder: (context, snap) {
              final e = snap.data;
              final now = DateTime.now();
              final (icon, color, text) = e != null
                  ? (e.status == 'Late' ? Icons.schedule : Icons.check_circle,
                      e.status == 'Late' ? Colors.orange : Colors.green,
                      'You were marked ${e.status} at ${timeFmt.format(e.time)}${e.method == 'Online' ? ' (online)' : ''}')
                  : now.isBefore(m.start)
                      ? (Icons.event, Colors.blueGrey, 'Not started yet')
                      : m.hasEnded
                          ? (Icons.cancel, Colors.red, 'You were not marked present')
                          : (Icons.hourglass_top, Colors.blueGrey, 'Not marked yet');
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: ListTile(
                  leading: Icon(icon, color: color, size: 32),
                  title: const Text('Your attendance'),
                  subtitle: Text(text),
                ),
              );
            },
          ),
        _AgendaCard(meeting: m, canEdit: false),
        MinutesFilesCard(meeting: m, canEdit: false),
        MeetingPhotosCard(meeting: m, canEdit: false),
      ]),
    );
  }
}

class _OnlineCard extends StatelessWidget {
  final Meeting meeting;
  final VoidCallback onJoin;
  final bool invited;
  const _OnlineCard({required this.meeting, required this.onJoin, required this.invited});

  @override
  Widget build(BuildContext context) {
    final m = meeting;
    final now = DateTime.now();
    final live = now.isAfter(m.start.subtract(const Duration(minutes: 15))) && now.isBefore(m.end);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: live ? Colors.green.withValues(alpha: 0.10) : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Icon(Icons.videocam, color: live ? Colors.green.shade700 : null),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${m.mode == 'hybrid' ? 'In person and online' : 'Online meeting'}${isJitsiLink(m.onlineLink) ? ' · Jitsi (free)' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                m.hasEnded
                    ? 'This meeting has ended.'
                    : live
                        ? (invited ? 'Live now. Tap Join: you are marked present automatically.' : 'Live now.')
                        : 'Join opens 15 minutes before the start.',
                style: const TextStyle(fontSize: 13),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          if (m.onlineLink.isNotEmpty)
            FilledButton.icon(
              onPressed: onJoin,
              style: live ? FilledButton.styleFrom(backgroundColor: Colors.green.shade700) : null,
              icon: const Icon(Icons.login),
              label: const Text('Join'),
            ),
        ]),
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

/// Agenda (set when creating the meeting), minutes (after the meeting) and an
/// optional link to a PDF or Drive file. Everyone can read; coordinators edit.
class _AgendaCard extends StatelessWidget {
  final Meeting meeting;
  final bool canEdit;
  const _AgendaCard({required this.meeting, required this.canEdit});

  Future<void> _edit(BuildContext context) async {
    final agenda = TextEditingController(text: meeting.agenda);
    final minutes = TextEditingController(text: meeting.minutes);
    final link = TextEditingController(text: meeting.link);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Agenda & minutes'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: agenda,
              minLines: 2,
              maxLines: 8,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Agenda'),
            ),
            TextField(
              controller: minutes,
              minLines: 3,
              maxLines: 12,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Minutes / decisions taken'),
            ),
            TextField(
              controller: link,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Link to PDF or document (optional)',
                hintText: 'https://drive.google.com/...',
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok == true) {
      await AppDb.instance.saveMeeting(meeting.copyWith(
        agenda: agenda.text.trim(),
        minutes: minutes.text.trim(),
        link: link.text.trim(),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = meeting;
    final empty = m.agenda.isEmpty && m.minutes.isEmpty && m.link.isEmpty;
    if (empty && !canEdit) return const SizedBox.shrink();
    final label = Theme.of(context).textTheme.labelLarge;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: ExpansionTile(
        leading: const Icon(Icons.description_outlined),
        title: const Text('Agenda & minutes'),
        subtitle: Text(empty
            ? 'Not added yet'
            : [if (m.agenda.isNotEmpty) 'Agenda', if (m.minutes.isNotEmpty) 'Minutes', if (m.link.isNotEmpty) 'Link']
                .join(' • ')),
        initiallyExpanded: !empty && m.minutes.isEmpty && m.start.isAfter(DateTime.now()),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (m.agenda.isNotEmpty) ...[
            Text('Agenda', style: label),
            const SizedBox(height: 4),
            SelectableText(m.agenda),
            const SizedBox(height: 12),
          ],
          if (m.minutes.isNotEmpty) ...[
            Text('Minutes', style: label),
            const SizedBox(height: 4),
            SelectableText(m.minutes),
            const SizedBox(height: 12),
          ],
          if (m.link.isNotEmpty) ...[
            Text('Document link', style: label),
            Row(children: [
              Expanded(child: SelectableText(m.link, style: const TextStyle(color: Colors.blue))),
              IconButton(
                icon: const Icon(Icons.open_in_new),
                tooltip: 'Open link',
                onPressed: () async {
                  final uri = Uri.tryParse(m.link.startsWith('http') ? m.link : 'https://${m.link}');
                  final ok = uri != null &&
                      await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((Object _) => false);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Could not open the link.')));
                  }
                },
              ),
              IconButton(
                icon: const Icon(Icons.copy),
                tooltip: 'Copy link',
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: m.link));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Link copied. Paste it in Chrome to open.')));
                  }
                },
              ),
            ]),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: [
              if (m.minutesDoc != null && !canEdit)
                OutlinedButton.icon(
                  onPressed: () async {
                    final a = await MinutesAttendance.load(m);
                    await shareMinutesPdf(m, m.minutesDoc!, a);
                  },
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('Minutes PDF'),
                ),
              if (canEdit)
                FilledButton.icon(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MinutesScreen(meeting: m))),
                  icon: const Icon(Icons.auto_awesome),
                  label: Text(m.minutesDoc == null ? 'Prepare minutes' : 'Edit minutes'),
                ),
              if (canEdit)
                OutlinedButton.icon(
                  onPressed: () => _edit(context),
                  icon: const Icon(Icons.edit),
                  label: Text(empty ? 'Add agenda' : 'Edit agenda'),
                ),
            ]),
          ),
        ],
      ),
    );
  }
}
