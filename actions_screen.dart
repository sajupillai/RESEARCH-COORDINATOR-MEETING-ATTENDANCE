import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../actions.dart';
import '../csv_utils.dart';
import '../db.dart';
import '../session.dart';
import 'meeting_detail_screen.dart';
import 'minutes_screen.dart';
import 'page_banner.dart';

/// Every action item from the minutes: who must do what by when, and whether
/// it is done. The person responsible reports progress; the host confirms it
/// in the minutes (which feeds the Action Taken Report).
class ActionsScreen extends StatefulWidget {
  const ActionsScreen({super.key});

  @override
  State<ActionsScreen> createState() => _ActionsScreenState();
}

class _ActionsScreenState extends State<ActionsScreen> {
  late final Stream<List<Meeting>> _meetings = AppDb.instance.meetingsStream();
  late final Stream<Map<String, ActionReport>> _reports = ActionsDb.instance.reportsStream();
  late String _scope = (Session.instance.current?.facultyCode ?? '').isNotEmpty ? 'mine' : 'assigned';
  String _status = 'open'; // open | overdue | waiting | done | all

  static final _d = DateFormat('d MMM yyyy');

  Color _colorOf(ActionState s) => switch (s) {
        ActionState.overdue => const Color(0xFFC62828),
        ActionState.dueSoon => const Color(0xFFEF6C00),
        ActionState.open => const Color(0xFF1565C0),
        ActionState.reported => const Color(0xFF6A1B9A),
        ActionState.done => const Color(0xFF2E7D32),
      };

  String _labelOf(ActionState s) => switch (s) {
        ActionState.overdue => 'Overdue',
        ActionState.dueSoon => 'Due soon',
        ActionState.open => 'Open',
        ActionState.reported => 'Reported done',
        ActionState.done => 'Completed',
      };

  IconData _iconOf(ActionState s) => switch (s) {
        ActionState.overdue => Icons.error_outline,
        ActionState.dueSoon => Icons.schedule,
        ActionState.open => Icons.radio_button_unchecked,
        ActionState.reported => Icons.hourglass_top,
        ActionState.done => Icons.check_circle,
      };

  bool _inScope(ActionRow r, AppUser? me) {
    final code = me?.facultyCode ?? '';
    return switch (_scope) {
      'mine' => code.isNotEmpty && r.item.actionCode == code,
      'assigned' => r.meeting.hostUid == me?.uid,
      _ => true,
    };
  }

  bool _inStatus(ActionState s) => switch (_status) {
        'open' => s == ActionState.open || s == ActionState.dueSoon || s == ActionState.overdue,
        'overdue' => s == ActionState.overdue,
        'waiting' => s == ActionState.reported,
        'done' => s == ActionState.done,
        _ => true,
      };

  Future<String?> _askNote({required String title, required String initial, required String hint}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: 'What was done (and when)', hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
  }

  /// The person responsible says it is done (or not yet).
  Future<void> _report(ActionRow r, bool done) async {
    final messenger = ScaffoldMessenger.of(context);
    var note = '';
    if (done) {
      final v = await _askNote(
        title: 'Report action as done',
        initial: r.validReport?.note ?? '',
        hint: 'e.g. Lab manual revised and sent to HOD on 10.01.2027',
      );
      if (v == null) return;
      note = v;
    }
    try {
      await ActionsDb.instance.report(r, done: done, note: note);
      messenger.showSnackBar(SnackBar(
          content: Text(done ? 'Reported. ${r.meeting.hostName} will confirm it in the minutes.' : 'Marked as not done yet.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }

  /// The host marks it done (or reopens it) in the minutes.
  Future<void> _confirm(ActionRow r, bool done) async {
    final messenger = ScaffoldMessenger.of(context);
    var note = '';
    if (done) {
      final v = await _askNote(
        title: 'Action taken',
        initial: r.doneNote,
        hint: 'e.g. Purchase order placed on 12.01.2027; equipment installed',
      );
      if (v == null) return;
      note = v;
    }
    try {
      final res = await ActionsDb.instance.minutesWithDone(r, done: done, note: note);
      if (res == null) {
        messenger.showSnackBar(const SnackBar(content: Text('The minutes were changed. Open the meeting and try again.')));
        return;
      }
      final (m, mm) = res;
      final a = await MinutesAttendance.load(m);
      await AppDb.instance.saveMinutes(m.id!, mm, minutesText(m, mm, a));
      messenger.showSnackBar(SnackBar(content: Text(done ? 'Marked completed in the minutes.' : 'Reopened.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }

  void _openSheet(ActionRow r) {
    final me = Session.instance.current;
    final mine = (me?.facultyCode ?? '').isNotEmpty && r.item.actionCode == me!.facultyCode;
    final host = r.meeting.hostUid == me?.uid;
    final s = r.stateAt(DateTime.now());
    final rep = r.validReport;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              colouredIcon(_iconOf(s), _colorOf(s)),
              const SizedBox(width: 12),
              Expanded(child: Text(r.item.title, style: Theme.of(ctx).textTheme.titleMedium)),
            ]),
            const SizedBox(height: 12),
            if (r.item.decision.isNotEmpty) _line(ctx, 'Decision', r.item.decision),
            _line(ctx, 'Responsible', r.item.actionName),
            _line(ctx, 'Due', r.item.due == null ? 'No date' : _d.format(r.item.due!)),
            _line(ctx, 'Status', _labelOf(s)),
            _line(ctx, 'Meeting',
                '${r.meeting.title} (${_d.format(r.meeting.start)})${r.meeting.minutesRef.isEmpty ? '' : '\n${r.meeting.minutesRef}'}'),
            if (r.doneNote.isNotEmpty) _line(ctx, 'Action taken', r.doneNote),
            if (rep != null && !r.doneInMinutes)
              _line(ctx, 'Report', '${rep.byName}, ${_d.format(rep.at)}: ${rep.done ? 'done' : 'not done yet'}'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (mine && !r.doneInMinutes && !r.reportedDone)
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _report(r, true);
                  },
                  icon: const Icon(Icons.task_alt),
                  label: const Text('Report as done'),
                ),
              if (mine && !r.doneInMinutes && r.reportedDone)
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _report(r, false);
                  },
                  icon: const Icon(Icons.undo),
                  label: const Text('Not done yet'),
                ),
              if (host && !r.doneInMinutes)
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _confirm(r, true);
                  },
                  icon: const Icon(Icons.verified),
                  label: Text(r.reportedDone ? 'Confirm in minutes' : 'Mark completed'),
                ),
              if (host && r.doneInMinutes)
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _confirm(r, false);
                  },
                  icon: const Icon(Icons.replay),
                  label: const Text('Reopen'),
                ),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                      context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: r.meeting.id!)));
                },
                icon: const Icon(Icons.open_in_new),
                label: const Text('Open meeting'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _line(BuildContext ctx, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 100,
              child: Text(label, style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 13))),
          Expanded(child: Text(value.isEmpty ? '-' : value)),
        ]),
      );

  Future<void> _export(List<ActionRow> rows) async {
    final now = DateTime.now();
    final f = DateFormat('dd.MM.yyyy');
    await shareCsv('Action_items_${DateFormat('yyyyMMdd').format(now)}.csv', [
      ['S.No', 'Action', 'Decision', 'Responsible', 'Due date', 'Status', 'Action taken', 'Meeting', 'Meeting date', 'Reference No.', 'Host'],
      for (var i = 0; i < rows.length; i++)
        [
          i + 1,
          rows[i].item.title,
          rows[i].item.decision,
          rows[i].item.actionName,
          rows[i].item.due == null ? '' : f.format(rows[i].item.due!),
          _labelOf(rows[i].stateAt(now)),
          rows[i].doneNote,
          rows[i].meeting.title,
          f.format(rows[i].meeting.start),
          rows[i].meeting.minutesRef,
          rows[i].meeting.hostName,
        ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final me = Session.instance.current;
    final hasCode = (me?.facultyCode ?? '').isNotEmpty;
    final canHost = me?.canHost ?? false;
    const colors = PageColors.actions;
    return StreamBuilder<List<Meeting>>(
      stream: _meetings,
      builder: (context, ms) => StreamBuilder<Map<String, ActionReport>>(
        stream: _reports,
        builder: (context, rs) {
          final all = ms.hasData ? actionRows(ms.data!, rs.data ?? const {}) : <ActionRow>[];
          final now = DateTime.now();
          final scoped = all.where((r) => _inScope(r, me)).toList();
          final shown = scoped.where((r) => _inStatus(r.stateAt(now))).toList();
          int count(bool Function(ActionState) f) => scoped.where((r) => f(r.stateAt(now))).length;
          final open = count((s) => s == ActionState.open || s == ActionState.dueSoon || s == ActionState.overdue);
          final overdue = count((s) => s == ActionState.overdue);
          final waiting = count((s) => s == ActionState.reported);
          final done = count((s) => s == ActionState.done);
          return Scaffold(
            appBar: colouredAppBar(title: 'Action items', colors: colors, actions: [
              IconButton(
                tooltip: 'Export (Excel)',
                onPressed: shown.isEmpty ? null : () => _export(shown),
                icon: const Icon(Icons.table_view),
              ),
            ]),
            body: !ms.hasData
                ? (ms.hasError
                    ? Center(child: Text('Could not load: ${ms.error}'))
                    : const Center(child: CircularProgressIndicator()))
                : ListView(padding: const EdgeInsets.only(bottom: 32), children: [
                    PageBanner(
                      icon: Icons.task_alt,
                      colors: colors,
                      text: 'Actions decided in meetings. Report yours as done; the host confirms it in the minutes '
                          'and it appears in the Action Taken Report.',
                      figures: [('$open', 'open'), ('$overdue', 'overdue'), ('$waiting', 'to confirm'), ('$done', 'done')],
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                      child: Row(children: [
                        for (final (id, label) in [
                          if (hasCode) ('mine', 'Mine'),
                          if (canHost) ('assigned', 'Meetings I host'),
                          if (canHost) ('all', 'All I can see'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(label),
                              selected: _scope == id,
                              onSelected: (_) => setState(() => _scope = id),
                            ),
                          ),
                      ]),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Row(children: [
                        for (final (id, label) in [
                          ('open', 'Open ($open)'),
                          ('overdue', 'Overdue ($overdue)'),
                          ('waiting', 'To confirm ($waiting)'),
                          ('done', 'Completed ($done)'),
                          ('all', 'All'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: FilterChip(
                              label: Text(label),
                              selected: _status == id,
                              onSelected: (_) => setState(() => _status = id),
                            ),
                          ),
                      ]),
                    ),
                    if (shown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(children: [
                          Icon(Icons.inbox_outlined, size: 48, color: Theme.of(context).colorScheme.outline),
                          const SizedBox(height: 8),
                          Text(
                            scoped.isEmpty
                                ? 'No action items yet. Hosts add them in the minutes (Responsible person and due date).'
                                : 'Nothing here.',
                            textAlign: TextAlign.center,
                          ),
                        ]),
                      ),
                    for (final r in shown)
                      () {
                        final s = r.stateAt(now);
                        final c = _colorOf(s);
                        return Card(
                          margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                          child: ListTile(
                            leading: colouredIcon(_iconOf(s), c),
                            title: Text(r.item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                              [
                                r.item.actionName,
                                if (r.item.due != null) 'Due ${_d.format(r.item.due!)}',
                                r.meeting.title,
                              ].where((x) => x.isNotEmpty).join(' • '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: c.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(_labelOf(s), style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
                            ),
                            onTap: () => _openSheet(r),
                          ),
                        );
                      }(),
                  ]),
          );
        },
      ),
    );
  }
}
