import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import 'meeting_detail_screen.dart';

class MeetingsTab extends StatefulWidget {
  const MeetingsTab({super.key});

  @override
  State<MeetingsTab> createState() => MeetingsTabState();
}

class MeetingsTabState extends State<MeetingsTab> {
  List<Meeting> _meetings = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final list = await AppDb.instance.allMeetings();
    if (!mounted) return;
    setState(() {
      _meetings = list;
      _loading = false;
    });
  }

  Future<void> _newMeeting() async {
    final m = await showMeetingForm(context);
    if (m == null) return;
    final id = await AppDb.instance.saveMeeting(m);
    if (!mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: id)));
    reload();
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('EEE, d MMM yyyy • h:mm a');
    return Scaffold(
      appBar: AppBar(title: const Text('RC Meetings')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newMeeting,
        icon: const Icon(Icons.add),
        label: const Text('New meeting'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _meetings.isEmpty
              ? const _Empty(
                  icon: Icons.event_available,
                  text: 'No meetings yet.\nAdd faculty in the Faculty tab, then tap “New meeting”.')
              : RefreshIndicator(
                  onRefresh: reload,
                  child: ListView.separated(
                    padding: const EdgeInsets.only(bottom: 96),
                    itemCount: _meetings.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final m = _meetings[i];
                      return ListTile(
                        leading: CircleAvatar(child: Text('${m.presentCount}')),
                        title: Text(m.title),
                        subtitle: Text([fmt.format(m.start), if (m.venue.isNotEmpty) m.venue]
                            .join('\n')),
                        isThreeLine: m.venue.isNotEmpty,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => MeetingDetailScreen(meetingId: m.id!)));
                          reload();
                        },
                      );
                    },
                  ),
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
  late DateTime _start;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? 'Research Coordinators Meeting');
    _venue = TextEditingController(text: e?.venue ?? '');
    _late = TextEditingController(text: '${e?.lateAfterMinutes ?? 10}');
    final now = DateTime.now();
    _start = e?.start ?? DateTime(now.year, now.month, now.day, now.hour, now.minute);
  }

  @override
  void dispose() {
    _title.dispose();
    _venue.dispose();
    _late.dispose();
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
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
