import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../login_log.dart';
import '../session.dart';
import 'page_banner.dart';

/// Admin: who logged in, when, and when they logged out (or were last seen).
class LoginActivityScreen extends StatefulWidget {
  const LoginActivityScreen({super.key});

  @override
  State<LoginActivityScreen> createState() => _LoginActivityScreenState();
}

class _LoginActivityScreenState extends State<LoginActivityScreen> {
  String _range = 'today'; // today | yesterday | week | day
  DateTime _day = DateTime.now();
  String _search = '';
  late Stream<List<LoginSession>> _stream;
  List<AppUser> _users = const [];
  Map<String, Faculty> _faculty = const {};

  static DateTime _midnight(DateTime d) => DateTime(d.year, d.month, d.day);

  (DateTime, DateTime) get _window {
    final today = _midnight(DateTime.now());
    return switch (_range) {
      'yesterday' => (today.subtract(const Duration(days: 1)), today),
      'week' => (today.subtract(const Duration(days: 6)), today.add(const Duration(days: 1))),
      'day' => (_midnight(_day), _midnight(_day).add(const Duration(days: 1))),
      _ => (today, today.add(const Duration(days: 1))),
    };
  }

  @override
  void initState() {
    super.initState();
    _stream = LoginTracker.instance.since(_window.$1);
    _loadPeople();
  }

  Future<void> _loadPeople() async {
    try {
      final u = await Session.instance.allUsers().first;
      final f = await AppDb.instance.allFaculty();
      if (mounted) {
        setState(() {
          _users = u;
          _faculty = {for (final x in f) x.code: x};
        });
      }
    } catch (_) {}
  }

  void _setRange(String r, [DateTime? day]) {
    setState(() {
      _range = r;
      if (day != null) _day = day;
      _stream = LoginTracker.instance.since(_window.$1);
    });
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2026),
      lastDate: DateTime.now(),
    );
    if (d != null) _setRange('day', d);
  }

  String _dept(String code) => _faculty[code]?.department ?? '';

  String _outText(LoginSession s, DateTime now) {
    final t = DateFormat('h:mm a');
    if (s.logoutTime != null) return t.format(s.logoutTime!);
    if (s.isOnline(now)) return 'Online';
    return 'Last seen ${t.format(s.lastSeen)}';
  }

  void _export(List<LoginSession> list) {
    final d = DateFormat('d MMM yyyy'), t = DateFormat('h:mm a');
    shareCsv('Login_activity_${DateFormat('yyyyMMdd').format(DateTime.now())}.csv', [
      ['Name', 'Faculty code', 'Department', 'Role', 'Device', 'Date', 'Logged in', 'Logged out', 'Last seen', 'Duration'],
      for (final s in list.reversed)
        [
          s.name,
          s.code,
          _dept(s.code),
          roleName(s.role),
          s.platform,
          d.format(s.loginTime),
          t.format(s.loginTime),
          s.logoutTime == null ? '' : t.format(s.logoutTime!),
          t.format(s.lastSeen),
          loginDurationText(s.length),
        ],
    ]);
  }

  Future<void> _showPerson(String uid, String name) async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FutureBuilder<List<LoginSession>>(
        future: LoginTracker.instance.history(uid),
        builder: (context, snap) {
          final list = snap.data ?? const <LoginSession>[];
          final now = DateTime.now();
          final week = list.where((s) => now.difference(s.loginTime).inDays < 7).toList();
          final weekTime = week.fold(Duration.zero, (a, s) => a + s.length);
          final d = DateFormat('EEE d MMM'), t = DateFormat('h:mm a');
          return SizedBox(
            height: MediaQuery.of(context).size.height * 0.7,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ListTile(
                title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                subtitle: Text(snap.connectionState != ConnectionState.done
                    ? 'Loading…'
                    : 'This week: ${week.length} logins · ${loginDurationText(weekTime)}  ·  last 30 days: ${list.length}'),
              ),
              if (snap.hasError) const Padding(padding: EdgeInsets.all(16), child: Text('Could not load the history.')),
              Expanded(
                child: ListView(children: [
                  for (final s in list)
                    ListTile(
                      dense: true,
                      leading: Icon(s.platform == 'Web' ? Icons.computer : Icons.phone_android,
                          color: s.isOnline(now) ? Colors.green : Colors.grey),
                      title: Text('${d.format(s.loginTime)} · ${s.platform}'),
                      subtitle: Text('${t.format(s.loginTime)} → ${_outText(s, now)}'),
                      trailing: Text(loginDurationText(s.length)),
                    ),
                ]),
              ),
            ]),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: colouredAppBar(title: 'Login activity', colors: PageColors.meetings),
      body: StreamBuilder<List<LoginSession>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Could not load login activity. Check that the new Firestore rules are published.',
                    textAlign: TextAlign.center),
              ),
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final now = DateTime.now();
          final (from, to) = _window;
          final all = [
            for (final s in snap.data!)
              if (!s.loginTime.isBefore(from) && s.loginTime.isBefore(to)) s
          ];
          // Latest session per person.
          final latest = <String, LoginSession>{};
          for (final s in all) {
            latest.putIfAbsent(s.uid, () => s);
          }
          final online = latest.values.where((s) => s.isOnline(now)).length;
          final notIn = [for (final u in _users) if (!latest.containsKey(u.uid)) u];
          final q = _search.trim().toLowerCase();
          bool hit(String name, String code) =>
              q.isEmpty || name.toLowerCase().contains(q) || code.toLowerCase().contains(q) || _dept(code).toLowerCase().contains(q);
          final rows = [for (final s in latest.values) if (hit(s.name, s.code)) s]
            ..sort((a, b) {
              final o = (b.isOnline(now) ? 1 : 0) - (a.isOnline(now) ? 1 : 0);
              return o != 0 ? o : b.inMs.compareTo(a.inMs);
            });
          final t = DateFormat('h:mm a'), dt = DateFormat('d MMM, h:mm a');
          final multiDay = _range == 'week';
          return ListView(padding: const EdgeInsets.only(bottom: 48), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Row(children: [
                _Stat('Online now', online, Colors.green),
                _Stat(_range == 'today' ? 'Logged in today' : 'Logged in', latest.length, Colors.blue),
                _Stat('Not logged in', notIn.length, Colors.grey),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(children: [
                for (final (id, label) in [('today', 'Today'), ('yesterday', 'Yesterday'), ('week', 'Last 7 days')])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(label: Text(label), selected: _range == id, onSelected: (_) => _setRange(id)),
                  ),
                ChoiceChip(
                  label: Text(_range == 'day' ? DateFormat('d MMM').format(_day) : 'Pick date'),
                  avatar: const Icon(Icons.calendar_today, size: 16),
                  selected: _range == 'day',
                  onSelected: (_) => _pickDay(),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search name or department'),
                    onChanged: (v) => setState(() => _search = v),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: all.isEmpty ? null : () => _export(all),
                  icon: Icon(kIsWeb ? Icons.download : Icons.table_view, size: 18),
                  label: const Text('Excel'),
                ),
              ]),
            ),
            if (rows.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No logins in this period.'))),
            for (final s in rows)
              ListTile(
                leading: Icon(Icons.circle, size: 12, color: s.isOnline(now) ? Colors.green : Colors.grey.shade400),
                minLeadingWidth: 12,
                title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text([_dept(s.code), roleName(s.role), s.platform].where((x) => x.isNotEmpty).join(' · ')),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('In ${multiDay ? dt.format(s.loginTime) : t.format(s.loginTime)}', style: const TextStyle(fontSize: 13)),
                  Text(_outText(s, now),
                      style: TextStyle(
                          fontSize: 13,
                          color: s.isOnline(now) ? Colors.green.shade700 : null,
                          fontWeight: s.isOnline(now) ? FontWeight.w600 : null)),
                ]),
                onTap: () => _showPerson(s.uid, s.name),
              ),
            if (notIn.isNotEmpty && q.isEmpty)
              ExpansionTile(
                title: Text('Not logged in (${notIn.length})'),
                children: [
                  for (final u in notIn)
                    ListTile(
                      dense: true,
                      title: Text(u.name),
                      subtitle: Text([_dept(u.facultyCode), roleName(u.role)].where((x) => x.isNotEmpty).join(' · ')),
                      onTap: () => _showPerson(u.uid, u.name),
                    ),
                ],
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Logged out = the person tapped Log out. If the app was just closed, the last time it was open is shown '
                'as "Last seen". Each opening of the app counts as a login. Tap a person for their history.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
          ]);
        },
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
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
            child: Column(children: [
              Text('$value', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: color)),
              Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
            ]),
          ),
        ),
      );
}
