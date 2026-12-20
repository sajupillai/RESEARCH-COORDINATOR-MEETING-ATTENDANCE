import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../session.dart';
import 'meeting_detail_screen.dart';
import 'minutes_screen.dart';
import 'page_banner.dart';

const _maroon = Color(0xFF7B1E3A);
const _registerColors = [Color(0xFF5D4037), Color(0xFF8D6E63)];

/// All minutes this user can see, searchable by meeting type, reference
/// number and date. Tap one to open the letterhead PDF.
class MinutesRegisterScreen extends StatefulWidget {
  const MinutesRegisterScreen({super.key});

  @override
  State<MinutesRegisterScreen> createState() => _MinutesRegisterScreenState();
}

class _MinutesRegisterScreenState extends State<MinutesRegisterScreen> {
  late final Stream<List<Meeting>> _stream = AppDb.instance.meetingsStream();
  String _type = 'all';
  String _search = '';
  DateTimeRange? _range;

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _range,
    );
    if (r != null) setState(() => _range = r);
  }

  Future<void> _open(Meeting m) async {
    final messenger = ScaffoldMessenger.of(context);
    final mm = m.minutesDoc;
    if (mm == null) {
      // Older minutes typed as plain text: show them on the meeting screen.
      await Navigator.push(context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: m.id!)));
      return;
    }
    try {
      final a = await MinutesAttendance.load(m);
      await shareMinutesPdf(m, mm, a);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not open the minutes: $e')));
    }
  }

  Future<void> _editCodes() async {
    final codes = await AppDb.instance.minutesCodes();
    if (!mounted) return;
    final prefix = TextEditingController(text: codes.prefix);
    final ctl = {for (final t in kMeetingTypes) t.id: TextEditingController(text: codes.tagFor(t.id))};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reference number codes'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Each meeting type has its own series: PREFIX/TAG/001, 002, … '
                  'Changing a tag starts a new series for that tag.', style: TextStyle(fontSize: 13)),
              TextField(controller: prefix, decoration: const InputDecoration(labelText: 'Prefix (e.g. KIT)')),
              for (final t in kMeetingTypes)
                TextField(controller: ctl[t.id], decoration: InputDecoration(labelText: t.label)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    String clean(String v) => v.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');
    try {
      await AppDb.instance.saveMinutesCodes(MinutesCodes(
        prefix: clean(prefix.text).isEmpty ? 'KIT' : clean(prefix.text),
        tags: {for (final e in ctl.entries) e.key: clean(e.value.text).isEmpty ? kDefaultMinutesTags[e.key]! : clean(e.value.text)},
      ));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Codes saved. New minutes will use them.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = Session.instance.current?.isAdmin ?? false;
    final fmt = DateFormat('dd.MM.yyyy');
    return Scaffold(
      appBar: colouredAppBar(
        title: 'Minutes register',
        colors: _registerColors,
        actions: [
          if (admin) IconButton(onPressed: _editCodes, icon: const Icon(Icons.tag), tooltip: 'Reference number codes'),
        ],
      ),
      body: StreamBuilder<List<Meeting>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Could not load: ${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final all = [for (final m in snap.data!) if (m.hasMinutes) m]
            ..sort((a, b) => b.start.compareTo(a.start));
          final q = _search.trim().toLowerCase();
          final list = [
            for (final m in all)
              if ((_type == 'all' || m.type == _type) &&
                  (q.isEmpty ||
                      m.minutesRef.toLowerCase().contains(q) ||
                      m.title.toLowerCase().contains(q) ||
                      m.hostName.toLowerCase().contains(q)) &&
                  (_range == null ||
                      (!m.start.isBefore(_range!.start) && m.start.isBefore(_range!.end.add(const Duration(days: 1))))))
                m
          ];
          final numbered = all.where((m) => m.minutesRef.isNotEmpty).length;
          final thisYear = all.where((m) => m.start.year == DateTime.now().year).length;
          return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            PageBanner(
              icon: Icons.description,
              colors: _registerColors,
              text: 'Minutes of every meeting you can see, on the KIT letterhead with a reference number. '
                  'Search by reference number or title, filter by meeting type and date.',
              figures: [
                ('${all.length}', 'minutes'),
                ('$numbered', 'with reference no.'),
                ('$thisYear', 'this year'),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Reference no. (e.g. KIT/HOD-F/004) or title',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(children: [
                for (final t in [('all', 'All types'), for (final x in kMeetingTypes) (x.id, x.label)])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: Text(t.$2), selected: _type == t.$1, onSelected: (_) => setState(() => _type = t.$1)),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                OutlinedButton.icon(
                  onPressed: _pickRange,
                  icon: const Icon(Icons.date_range, size: 18),
                  label: Text(_range == null ? 'Any date' : '${fmt.format(_range!.start)} – ${fmt.format(_range!.end)}'),
                ),
                if (_range != null)
                  IconButton(onPressed: () => setState(() => _range = null), icon: const Icon(Icons.close), tooltip: 'Clear dates'),
                const Spacer(),
                Text('${list.length} shown', style: const TextStyle(color: Colors.grey)),
              ]),
            ),
            const Divider(),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('No minutes match. Minutes appear here once the host saves them.', textAlign: TextAlign.center),
              ),
            for (final m in list)
              ListTile(
                leading: colouredIcon(Icons.description, _maroon),
                title: Text(m.minutesRef.isEmpty ? m.title : m.minutesRef,
                    style: TextStyle(fontWeight: FontWeight.w600, color: m.minutesRef.isEmpty ? null : _maroon)),
                subtitle: Text([
                  if (m.minutesRef.isNotEmpty) m.title,
                  '${fmt.format(m.start)}  •  ${meetingType(m.type).label}',
                  if (m.hostName.isNotEmpty) 'Host: ${m.hostName}',
                ].join('\n')),
                isThreeLine: true,
                trailing: IconButton(
                  icon: const Icon(Icons.open_in_new),
                  tooltip: 'Open meeting',
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: m.id!))),
                ),
                onTap: () => _open(m),
              ),
          ]);
        },
      ),
    );
  }
}
