import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'dart:async';

import '../db.dart';
import '../notices.dart';
import '../reminders.dart';
import '../session.dart';
import 'account_screen.dart';
import 'actions_screen.dart';
import 'notifications_screen.dart';
import 'meeting_detail_screen.dart';
import 'minutes_register.dart';
import 'minutes_screen.dart';
import 'page_banner.dart';

/// Keeps reminders, the 🔔 list and automatic minutes in step with every
/// meeting this user can see (both portfolios). Started once at login.
class MeetingSync {
  static StreamSubscription<List<Meeting>>? _sub;
  static final Set<String> _autoTried = {};

  static void start() {
    _sub?.cancel();
    _sub = AppDb.instance.meetingsStream().listen((list) {
      Reminders.instance.sync(list);
      NoticeCenter.instance.update(list);
      _autoMinutes(list);
    }, onError: (Object _) {});
  }

  static void stop() {
    _sub?.cancel();
    _sub = null;
  }

  /// After a meeting ends, the host's app writes a first draft of the minutes
  /// (agenda items + attendance). The host then fills in decisions.
  static Future<void> _autoMinutes(List<Meeting> list) async {
    final me = Session.instance.current;
    if (me == null) return;
    final now = DateTime.now();
    for (final m in list) {
      if (m.hostUid != me.uid || m.minutesDoc != null || m.minutes.isNotEmpty || !m.hasEnded) continue;
      if (now.difference(m.end).inDays > 7 || !_autoTried.add(m.id!)) continue;
      try {
        final a = await MinutesAttendance.load(m);
        final mm = draftMinutes(m);
        final draft = MeetingMinutes(chair: me.name, items: mm.items, preparedBy: me.name, preparedAt: DateTime.now());
        await AppDb.instance.saveMinutes(m.id!, draft, minutesText(m, draft, a), auto: true);
      } catch (_) {
        // Try again next time the app opens.
      }
    }
  }
}

class MeetingsTab extends StatefulWidget {
  final String portfolio; // 'meet' | 'rnd'
  const MeetingsTab({super.key, this.portfolio = 'meet'});

  @override
  State<MeetingsTab> createState() => MeetingsTabState();
}

class MeetingsTabState extends State<MeetingsTab> {
  late final Stream<List<Meeting>> _stream = AppDb.instance.meetingsStream();
  String _filter = 'all'; // all | hosting | invited | online

  Future<void> _newMeeting() async {
    final m = await showMeetingForm(context, portfolio: widget.portfolio);
    if (m == null) return;
    final id = await AppDb.instance.saveMeeting(m);
    if (!mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: id)));
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('EEE, d MMM yyyy • h:mm a');
    final me = Session.instance.current;
    final canHost = me?.canHost ?? false;
    final myCode = me?.facultyCode ?? '';
    final rnd = widget.portfolio == 'rnd';
    final colors = rnd ? PageColors.rndMeetings : PageColors.meetings;
    return Scaffold(
      appBar: colouredAppBar(
        title: rnd ? 'R&D meetings' : (me == null || me.role == 'faculty' ? 'Meetings' : 'Meetings • ${me.roleLabel}'),
        colors: colors,
        actions: [
          IconButton(
            tooltip: 'Action items',
            icon: const Icon(Icons.task_alt),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ActionsScreen())),
          ),
          IconButton(
            tooltip: 'Minutes register',
            icon: const Icon(Icons.description_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MinutesRegisterScreen())),
          ),
          const NotificationBell(),
          const AccountButton(),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: canHost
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
          final all = [for (final m in snap.data!) if (m.portfolio == widget.portfolio) m];
          final meetings = [
            for (final m in all)
              if (_filter == 'all' ||
                  (_filter == 'hosting' && m.hostUid == me?.uid) ||
                  (_filter == 'invited' && m.invitees.contains(myCode)) ||
                  (_filter == 'online' && m.isOnline))
                m
          ];
          final chips = <(String, String)>[
            ('all', 'All'),
            if (canHost) ('hosting', 'I host'),
            if (myCode.isNotEmpty) ('invited', 'Invited'),
            ('online', 'Online'),
          ];
          final now = DateTime.now();
          final upcoming = all.where((m) => m.start.isAfter(now)).length;
          final liveNow = all.where((m) => !m.start.isAfter(now) && !m.hasEnded).length;
          final thisMonth = all.where((m) => m.start.year == now.year && m.start.month == now.month).length;
          final withMinutes = all.where((m) => m.hasEnded && m.minutes.isNotEmpty).length;
          return Column(children: [
            PageBanner(
              icon: rnd ? Icons.science : Icons.groups,
              colors: colors,
              text: rnd
                  ? 'Research coordinator meetings: agenda, attendance, minutes and photos. Only invited people can see each meeting.'
                  : (canHost
                      ? 'Create private meetings for your group, scan ID cards or share an online link, and get minutes drafted automatically.'
                      : 'Meetings you are invited to. Tap one for the agenda, online link, minutes and your attendance.'),
              figures: [
                ('$upcoming', 'upcoming'),
                if (liveNow > 0) ('$liveNow', 'live now'),
                ('$thisMonth', 'this month'),
                ('$withMinutes', 'with minutes'),
              ],
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(children: [
                for (final c in chips)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(c.$2),
                      selected: _filter == c.$1,
                      onSelected: (_) => setState(() => _filter = c.$1),
                    ),
                  ),
              ]),
            ),
            Expanded(
              child: meetings.isEmpty
                  ? _Empty(
                      icon: Icons.event_available,
                      text: all.isEmpty
                          ? (canHost
                              ? 'No meetings yet.\nTap “New meeting” to invite people.'
                              : 'No meetings yet.\nMeetings you are invited to appear here.')
                          : 'No meetings in this list.')
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: meetings.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final m = meetings[i];
                        final mine = m.hostUid == me?.uid;
                        final live = m.isOnline && !m.hasEnded && DateTime.now().isAfter(m.start.subtract(const Duration(minutes: 15)));
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: live ? Colors.green.shade100 : null,
                            child: m.isOnline && m.presentCount == 0
                                ? Icon(Icons.videocam, color: live ? Colors.green.shade800 : null)
                                : Text('${m.presentCount}'),
                          ),
                          title: Text(m.title),
                          subtitle: Text([
                            fmt.format(m.start),
                            [
                              if (m.isOnline) m.mode == 'hybrid' ? 'Hybrid' : 'Online',
                              if (m.venue.isNotEmpty) m.venue,
                            ].join(' • '),
                            mine ? 'You host • ${m.invitees.length} invited' : 'Host: ${m.hostName.isEmpty ? '—' : m.hostName}',
                          ].where((x) => x.isNotEmpty).join('\n')),
                          isThreeLine: true,
                          trailing: live
                              ? const Pulse(child: Chip(label: Text('Live'), visualDensity: VisualDensity.compact, backgroundColor: Color(0xFFC8E6C9)))
                              : const Icon(Icons.chevron_right),
                          onTap: () => Navigator.push(context,
                              MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: m.id!))),
                        );
                      },
                    ),
            ),
          ]);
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

/// Create or edit a meeting (full screen).
Future<Meeting?> showMeetingForm(BuildContext context, {Meeting? existing, String portfolio = 'meet'}) {
  return Navigator.push<Meeting>(
    context,
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _MeetingForm(existing: existing, portfolio: portfolio)),
  );
}

class _MeetingForm extends StatefulWidget {
  final Meeting? existing;
  final String portfolio;
  const _MeetingForm({this.existing, this.portfolio = 'meet'});

  @override
  State<_MeetingForm> createState() => _MeetingFormState();
}

class _MeetingFormState extends State<_MeetingForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _venue;
  late final TextEditingController _late;
  late final TextEditingController _agenda;
  late final TextEditingController _link;
  late DateTime _start;
  late int _duration;
  late String _mode;
  late String _type;
  late Set<String> _invitees;
  late String _portfolio;
  late bool _allowTakeover;

  List<Faculty> _faculty = const [];
  List<AppUser> _users = const [];
  bool _loading = true;

  AppUser get _me => Session.instance.current!;
  List<MeetingType> get _types => typesFor(_me.role);

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? '');
    _venue = TextEditingController(text: e?.venue ?? '');
    _late = TextEditingController(text: '${e?.lateAfterMinutes ?? 10}');
    _agenda = TextEditingController(text: e?.agenda ?? '');
    _link = TextEditingController(text: e?.onlineLink ?? '');
    final now = DateTime.now();
    _start = e?.start ?? DateTime(now.year, now.month, now.day, now.hour, now.minute);
    _duration = e?.durationMin ?? 60;
    _mode = e?.mode ?? 'in_person';
    _type = e?.type ?? (_types.isEmpty ? 'custom' : _types.first.id);
    if (!_types.any((t) => t.id == _type) && _types.isNotEmpty) _type = _types.first.id;
    _invitees = {...?e?.invitees};
    _portfolio = e?.portfolio ?? widget.portfolio;
    _allowTakeover = e?.allowTakeover ?? true;
    _load();
  }

  Future<void> _load() async {
    try {
      final f = await AppDb.instance.allFaculty();
      final u = await Session.instance.allUsers().first;
      if (!mounted) return;
      setState(() {
        _faculty = f;
        _users = u;
        _loading = false;
        if (widget.existing == null) _applyType(_type);
      });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _myDept {
    final mine = _faculty.where((f) => f.code == _me.facultyCode);
    return mine.isEmpty ? '' : mine.first.department.trim();
  }

  List<String> get _hodCodes => [for (final u in _users) if (u.isHod && u.facultyCode.isNotEmpty) u.facultyCode];

  /// Fills the invite list for a meeting type.
  void _applyType(String type) {
    _type = type;
    final codes = switch (type) {
      'hod_faculty' => [for (final f in _faculty) if (f.department.trim() == _myDept && _myDept.isNotEmpty) f.code],
      'principal_hod' || 'mgmt_hod' => _hodCodes,
      'mgmt_all' => [for (final f in _faculty) f.code],
      _ => <String>[],
    };
    _invitees = {...codes}..remove(_me.facultyCode);
    if (_title.text.trim().isEmpty || kMeetingTypes.any((t) => _title.text == _defaultTitle(t.id))) {
      _title.text = _defaultTitle(type);
    }
  }

  String _defaultTitle(String type) => switch (type) {
        'hod_faculty' => _myDept.isEmpty ? 'Department meeting' : '$_myDept department meeting',
        'principal_hod' => 'Principal–HODs meeting',
        'mgmt_all' => 'Management meeting with all faculty',
        'mgmt_hod' => 'Management–HODs meeting',
        'one_to_one' => 'One-to-one meeting',
        _ => 'Meeting',
      };

  @override
  void dispose() {
    _title.dispose();
    _venue.dispose();
    _late.dispose();
    _agenda.dispose();
    _link.dispose();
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

  Future<void> _pickPeople() async {
    final picked = await Navigator.push<Set<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => InviteePicker(faculty: _faculty, users: _users, selected: _invitees, hostCode: _me.facultyCode),
      ),
    );
    if (picked != null) setState(() => _invitees = picked);
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    if (_invitees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invite at least one person.')));
      return;
    }
    if (_type == 'one_to_one' && _invitees.length != 1) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('A one-to-one meeting is with exactly one person. Choose one.')));
      return;
    }
    // Online with no link: make a free Jitsi Meet link.
    if (_mode != 'in_person' && _link.text.trim().isEmpty) _link.text = newJitsiLink();
    final e = widget.existing;
    Navigator.pop(
      context,
      Meeting(
        id: e?.id,
        title: _title.text.trim(),
        venue: _mode == 'online' ? '' : _venue.text.trim(),
        start: _start,
        lateAfterMinutes: int.parse(_late.text.trim()),
        agenda: _agenda.text.trim(),
        // Minutes and document link are edited on the meeting screen; keep them.
        minutes: e?.minutes ?? '',
        link: e?.link ?? '',
        hostUid: e?.hostUid.isNotEmpty == true ? e!.hostUid : _me.uid,
        hostName: e?.hostName.isNotEmpty == true ? e!.hostName : _me.name,
        type: _type,
        invitees: _invitees.toList()..sort(),
        mode: _mode,
        onlineLink: _mode == 'in_person' ? '' : _link.text.trim(),
        durationMin: _duration,
        portfolio: _portfolio,
        hostCode: e?.hostCode.isNotEmpty == true ? e!.hostCode : (e == null ? _me.facultyCode : ''),
        allowTakeover: _type == 'one_to_one' && _allowTakeover,
        hostHistory: e?.hostHistory ?? const [],
      ),
    );
  }

  String _nameOf(String code) {
    final f = _faculty.where((x) => x.code == code);
    return f.isEmpty ? code : f.first.name;
  }

  @override
  Widget build(BuildContext context) {
    final t = meetingType(_type);
    return Scaffold(
      appBar: colouredAppBar(refresh: false, 
        title: widget.existing == null ? 'New meeting' : 'Edit meeting',
        colors: _portfolio == 'rnd' ? PageColors.rndMeetings : PageColors.meetings,
        actions: [TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white), onPressed: _loading ? null : _save, child: const Text('Save'))],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 48), children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'meet', icon: Icon(Icons.groups), label: Text('Meetings')),
                    ButtonSegment(value: 'rnd', icon: Icon(Icons.science), label: Text('Research & Dev.')),
                  ],
                  selected: {_portfolio},
                  onSelectionChanged: (s) => setState(() => _portfolio = s.first),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _type,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Meeting type'),
                  items: [for (final x in _types) DropdownMenuItem(value: x.id, child: Text(x.label))],
                  onChanged: (v) => setState(() => _applyType(v ?? 'custom')),
                ),
                if (_type == 'hod_faculty' && _myDept.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('Your department is not set in the faculty list, so no one was added. '
                        'Ask the admin, or choose people below.', style: TextStyle(color: Colors.orange)),
                  ),
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.group_add),
                    title: Text(_type == 'one_to_one'
                        ? (_invitees.length == 1 ? 'Meet with ${_nameOf(_invitees.first)}' : 'Meet with (choose one person)')
                        : '${_invitees.length} invited'),
                    subtitle: Text(_type == 'one_to_one'
                        ? 'Private: only the two of you see this meeting and its minutes. Tap to choose.'
                        : _invitees.isEmpty
                            ? 'Tap to choose people'
                            : '${t.label}. Only they (and management) can see this meeting. Tap to change.'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _pickPeople,
                  ),
                ),
                if (_type == 'one_to_one')
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _allowTakeover,
                    onChanged: (v) => setState(() => _allowTakeover = v),
                    title: const Text('Allow the other person to take over as host'),
                    subtitle: const Text('You can also hand over yourself at any time.'),
                  ),
                TextFormField(
                  controller: _title,
                  decoration: const InputDecoration(labelText: 'Title'),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                ),
                const SizedBox(height: 16),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'in_person', icon: Icon(Icons.meeting_room), label: Text('In person')),
                    ButtonSegment(value: 'online', icon: Icon(Icons.videocam), label: Text('Online')),
                    ButtonSegment(value: 'hybrid', icon: Icon(Icons.devices), label: Text('Both')),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => setState(() => _mode = s.first),
                ),
                if (_mode != 'online')
                  TextFormField(
                    controller: _venue,
                    decoration: const InputDecoration(labelText: 'Venue (optional)'),
                  ),
                if (_mode != 'in_person')
                  TextFormField(
                    controller: _link,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: 'Online meeting link',
                      hintText: 'Leave empty for a free Jitsi link, or paste Meet / Zoom',
                      helperText: _link.text.trim().isEmpty
                          ? 'Empty = a free Jitsi Meet link is made when you save'
                          : isJitsiLink(_link.text) ? 'Free Jitsi Meet link (no account needed to join)' : null,
                      suffixIcon: TextButton(
                        onPressed: () => setState(() => _link.text = newJitsiLink()),
                        child: const Text('Free Jitsi link'),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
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
                DropdownButtonFormField<int>(
                  initialValue: [15, 30, 45, 60, 90, 120, 180, 240].contains(_duration) ? _duration : 60,
                  decoration: const InputDecoration(labelText: 'Duration (minutes are drafted when it ends)'),
                  items: [
                    for (final d in [15, 30, 45, 60, 90, 120, 180, 240])
                      DropdownMenuItem(value: d, child: Text(d < 60 ? '$d min' : '${d ~/ 60} h${d % 60 == 0 ? '' : ' ${d % 60} min'}')),
                  ],
                  onChanged: (v) => setState(() => _duration = v ?? 60),
                ),
                TextFormField(
                  controller: _late,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Mark “Late” after (minutes from start)'),
                  validator: (v) => int.tryParse(v ?? '') == null ? 'Enter a number' : null,
                ),
                TextFormField(
                  controller: _agenda,
                  minLines: 3,
                  maxLines: 8,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Agenda (one item per line)',
                    hintText: '1. Review of last minutes\n2. ...',
                  ),
                ),
              ]),
            ),
    );
  }
}

/// Choose who is invited: tick people, filter by department, add all HODs.
class InviteePicker extends StatefulWidget {
  final List<Faculty> faculty;
  final List<AppUser> users;
  final Set<String> selected;
  final String hostCode;
  const InviteePicker({super.key, required this.faculty, required this.users, required this.selected, required this.hostCode});

  @override
  State<InviteePicker> createState() => _InviteePickerState();
}

class _InviteePickerState extends State<InviteePicker> {
  late final Set<String> _sel = {...widget.selected};
  String _search = '';
  String _dept = 'All';

  /// Faculty list plus app users (e.g. HODs, principal) who are not in it.
  late final List<(String code, String name, String dept, String role)> _people = () {
    final roleOf = {for (final u in widget.users) if (u.facultyCode.isNotEmpty) u.facultyCode: u.role};
    final out = [
      for (final f in widget.faculty) (f.code, f.name, f.department.trim(), roleOf[f.code] ?? 'faculty'),
    ];
    final known = {for (final p in out) p.$1};
    for (final u in widget.users) {
      if (u.facultyCode.isNotEmpty && !known.contains(u.facultyCode)) out.add((u.facultyCode, u.name, '', u.role));
    }
    out.removeWhere((p) => p.$1 == widget.hostCode);
    out.sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
    return out;
  }();

  @override
  Widget build(BuildContext context) {
    final depts = ({for (final p in _people) if (p.$3.isNotEmpty) p.$3}.toList()..sort());
    final q = _search.trim().toLowerCase();
    final shown = [
      for (final p in _people)
        if ((_dept == 'All' || p.$3 == _dept) &&
            (q.isEmpty || p.$1.toLowerCase().contains(q) || p.$2.toLowerCase().contains(q)))
          p
    ];
    final allShownOn = shown.isNotEmpty && shown.every((p) => _sel.contains(p.$1));
    return Scaffold(
      appBar: colouredAppBar(refresh: false, 
        title: '${_sel.length} invited',
        colors: PageColors.meetings,
        actions: [TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white), onPressed: () => Navigator.pop(context, _sel), child: const Text('Done'))],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search name or code'),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(children: [
            for (final d in ['All', ...depts])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text(d), selected: _dept == d, onSelected: (_) => setState(() => _dept = d)),
              ),
          ]),
        ),
        Wrap(spacing: 8, children: [
          TextButton.icon(
            onPressed: () => setState(() => allShownOn
                ? _sel.removeAll(shown.map((p) => p.$1))
                : _sel.addAll(shown.map((p) => p.$1))),
            icon: Icon(allShownOn ? Icons.deselect : Icons.select_all),
            label: Text(allShownOn ? 'Untick these (${shown.length})' : 'Tick these (${shown.length})'),
          ),
          TextButton.icon(
            onPressed: () => setState(() => _sel.addAll([for (final p in _people) if (p.$4 == 'hod') p.$1])),
            icon: const Icon(Icons.workspace_premium),
            label: const Text('Add all HODs'),
          ),
        ]),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: shown.length,
            itemBuilder: (_, i) {
              final p = shown[i];
              return CheckboxListTile(
                value: _sel.contains(p.$1),
                onChanged: (v) => setState(() => v == true ? _sel.add(p.$1) : _sel.remove(p.$1)),
                title: Text(p.$2.isEmpty ? p.$1 : p.$2),
                subtitle: Text([p.$1, if (p.$3.isNotEmpty) p.$3, if (p.$4 != 'faculty') roleName(p.$4)].join('  •  ')),
              );
            },
          ),
        ),
      ]),
    );
  }
}
