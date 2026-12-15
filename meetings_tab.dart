import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'dart:async';

import '../db.dart';
import '../notices.dart';
import '../reminders.dart';
import '../session.dart';
import 'account_screen.dart';
import 'notifications_screen.dart';
import 'meeting_detail_screen.dart';

class MeetingsTab extends StatefulWidget {
  const MeetingsTab({super.key});

  @override
  State<MeetingsTab> createState() => MeetingsTabState();
}

class MeetingsTabState extends State<MeetingsTab> {
  late final Stream<List<Meeting>> _stream = AppDb.instance.meetingsStream();
  StreamSubscription<List<Meeting>>? _reminderSub;

  @override
  void initState() {
    super.initState();
    // Keep this phone's reminders and the 🔔 list in step with the meeting list.
    _reminderSub = AppDb.instance.meetingsStream().listen((list) {
      Reminders.instance.sync(list);
      NoticeCenter.instance.update(list);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _reminderSub?.cancel();
    super.dispose();
  }

  Future<void> _newMeeting() async {
    final m = await showMeetingForm(context);
    if (m == null) return;
    final id = await AppDb.instance.saveMeeting(m);
    if (!mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: id)));
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('EEE, d MMM yyyy • h:mm a');
    final canEdit = Session.instance.current?.isCoordinator ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('RC Meetings'),
        actions: const [NotificationBell(), AccountButton(), SizedBox(width: 8)],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: _newMeeting,
              icon: const Icon(Icons.add),
              label: const Text('New meeting'),
            )
          : null,
      body: StreamBuilder<List<Meeting>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return _Empty(icon: Icons.cloud_off, text: 'Could not load meetings.\n${snap.error}');
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final meetings = snap.data!;
          if (meetings.isEmpty) {
            return _Empty(
                icon: Icons.event_available,
                text: canEdit
                    ? 'No meetings yet.\nAdd faculty in the Faculty tab, then tap “New meeting”.'
                    : 'No meetings yet.\nMeetings appear here as soon as a coordinator creates them.');
          }
          return ListView.separated(
            padding: const EdgeInsets.only(bottom: 96),
            itemCount: meetings.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final m = meetings[i];
              return ListTile(
                leading: CircleAvatar(child: Text('${m.presentCount}')),
                title: Text(m.title),
                subtitle: Text([fmt.format(m.start), if (m.venue.isNotEmpty) m.venue].join('\n')),
                isThreeLine: m.venue.isNotEmpty,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: m.id!))),
              );
            },
          );
        },
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Empty({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 64, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
          ]),
        ),
      );
}

/// Create or edit a meeting.
Future<Meeting?> showMeetingForm(BuildContext context, {Meeting? existing}) {
  return showDialog<Meeting>(
    context: context,
    builder: (_) => _MeetingForm(existing: existing),
  );
}

class _MeetingForm extends StatefulWidget {
  final Meeting? existing;
  const _MeetingForm({this.existing});

  @override
  State<_MeetingForm> createState() => _MeetingFormState();
}

class _MeetingFormState extends State<_MeetingForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _venue;
  late final TextEditingController _late;
  late final TextEditingController _agenda;
  late DateTime _start;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? 'Research Coordinators Meeting');
    _venue = TextEditingController(text: e?.venue ?? '');
    _late = TextEditingController(text: '${e?.lateAfterMinutes ?? 10}');
    _agenda = TextEditingController(text: e?.agenda ?? '');
    final now = DateTime.now();
    _start = e?.start ?? DateTime(now.year, now.month, now.day, now.hour, now.minute);
  }

  @override
  void dispose() {
    _title.dispose();
    _venue.dispose();
    _late.dispose();
    _agenda.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null) {
      setState(() => _start = DateTime(d.year, d.month, d.day, _start.hour, _start.minute));
    }
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_start));
    if (t != null) {
      setState(() => _start = DateTime(_start.year, _start.month, _start.day, t.hour, t.minute));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'New meeting' : 'Edit meeting'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: _title,
              decoration: const InputDecoration(labelText: 'Title'),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            TextFormField(
              controller: _venue,
              decoration: const InputDecoration(labelText: 'Venue (optional)'),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today, size: 18),
                  label: Text(DateFormat('d MMM yyyy').format(_start)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _pickTime,
                  icon: const Icon(Icons.access_time, size: 18),
                  label: Text(DateFormat('h:mm a').format(_start)),
                ),
              ),
            ]),
            TextFormField(
              controller: _late,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Mark “Late” after (minutes from start)',
              ),
              validator: (v) => int.tryParse(v ?? '') == null ? 'Enter a number' : null,
            ),
            TextFormField(
              controller: _agenda,
              minLines: 2,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Agenda (optional)',
                hintText: '1. Review of research proposals\n2. ...',
              ),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.pop(
              context,
              Meeting(
                id: widget.existing?.id,
                title: _title.text.trim(),
                venue: _venue.text.trim(),
                start: _start,
                lateAfterMinutes: int.parse(_late.text.trim()),
                agenda: _agenda.text.trim(),
                // Minutes and link are edited on the meeting screen; keep them.
                minutes: widget.existing?.minutes ?? '',
                link: widget.existing?.link ?? '',
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
