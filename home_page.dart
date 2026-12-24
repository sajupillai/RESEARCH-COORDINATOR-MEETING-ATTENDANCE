import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../actions.dart';
import '../db.dart';
import '../export_all.dart';
import '../research_profile.dart';
import '../session.dart';
import 'account_screen.dart';
import 'actions_screen.dart';
import 'history_screen.dart';
import '../campus_photo.dart';
import 'institution_screen.dart';
import 'login_activity_screen.dart';
import 'me_screen.dart';
import 'meeting_detail_screen.dart';
import 'meetings_tab.dart';
import 'minutes_register.dart';
import 'naac_reports.dart';
import 'notifications_screen.dart';
import 'page_banner.dart';
import 'research_profile_screen.dart';
import 'rnd_screens.dart';
import 'id_widgets.dart';

const _teal = Color(0xFF00695C);
const _helpEmail = 'sajube82@gmail.com';
const _helpPhones = ['9597594167', '9952325010'];

/// One line on the home page.
class _Dest {
  final String group, title, hint;
  final Color color;
  final VoidCallback onTap;
  const _Dest(this.group, this.title, this.color, this.onTap, [this.hint = '']);
}

/// The home page: Today card, quick buttons, short grouped lists (only what
/// this person's role uses), search, and a bottom bar.
class HomePage extends StatefulWidget {
  final AppUser user;

  /// Opens a portfolio ('meet' or 'rnd') at one of its tabs.
  final void Function(String portfolio, [String? tab]) onOpen;
  const HomePage({super.key, required this.user, required this.onOpen});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final Stream<List<Meeting>> _meetings = AppDb.instance.meetingsStream();
  late final Future<ResearchProfile?> _profile = ResearchDb.instance.load(widget.user.uid).catchError((Object _) => null);
  final _search = TextEditingController();
  String _q = '';

  AppUser get u => widget.user;
  bool get _seesOthers => u.canViewAll || u.isPrincipal || u.isHod;

  void _push(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  Future<void> _downloadAll() async {
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(children: [
          SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 16),
          Expanded(child: Text('Collecting all data…')),
        ]),
      ),
    );
    try {
      final n = await downloadAllData();
      nav.pop();
      messenger.showSnackBar(SnackBar(content: Text('Downloaded $n records as a ZIP of Excel (CSV) files.')));
    } catch (e) {
      nav.pop();
      messenger.showSnackBar(SnackBar(content: Text('Could not download: $e')));
    }
  }

  void _helpDesk() => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const ListTile(title: Text('CoordiNet help desk', style: TextStyle(fontWeight: FontWeight.w700))),
            ListTile(
              leading: const Icon(Icons.email, color: Color(0xFFD93025)),
              title: const Text(_helpEmail),
              onTap: () => launchUrl(Uri.parse('mailto:$_helpEmail?subject=CoordiNet'), mode: LaunchMode.externalApplication),
            ),
            for (final ph in _helpPhones)
              ListTile(
                leading: const Icon(Icons.call, color: Color(0xFF1E88E5)),
                title: Text('+91 $ph'),
                trailing: IconButton(
                  tooltip: 'WhatsApp',
                  icon: const Icon(Icons.chat, color: Color(0xFF25D366)),
                  onPressed: () => launchUrl(Uri.parse('https://wa.me/91$ph'), mode: LaunchMode.externalApplication),
                ),
                onTap: () => launchUrl(Uri.parse('tel:+91$ph'), mode: LaunchMode.externalApplication),
              ),
          ]),
        ),
      );

  List<_Dest> _dests() {
    final o = widget.onOpen;
    return [
      _Dest('Meetings', u.canHost ? 'Meetings' : 'My meetings', const Color(0xFF00897B), () => o('meet', 'Meetings')),
      if (u.canHost || _seesOthers)
        _Dest('Meetings', 'Minutes register', const Color(0xFF7B1E3A), () => _push(const MinutesRegisterScreen())),
      _Dest('Meetings', u.canHost ? 'Action items' : 'My action items', const Color(0xFFC62828), () => _push(const ActionsScreen())),
      if (u.facultyCode.isNotEmpty && !u.isAdmin)
        _Dest('Meetings', 'My attendance', const Color(0xFF6D4C41),
            () => _push(HistoryScreen(facultyCode: u.facultyCode))),
      if (u.canHost) _Dest('Meetings', 'R&D meetings', const Color(0xFF283593), () => o('rnd', 'R&D meetings')),
      _Dest('Research', 'Funding calls', const Color(0xFFEF6C00), () => o('rnd', 'Funding')),
      _Dest('Research', _seesOthers ? 'Projects & grants' : 'My projects & grants', const Color(0xFF2E7D32), () => o('rnd', 'Projects')),
      _Dest('Research', _seesOthers ? 'Publications & patents' : 'My publications & patents', const Color(0xFF0277BD),
          () => o('rnd', 'Publications')),
      _Dest('Research', _seesOthers ? 'Research profiles' : 'My research profile', const Color(0xFF01579B),
          () => _push(const ResearchProfilesScreen())),
      if (_seesOthers) ...[
        _Dest('Reports', 'Dashboard', const Color(0xFF8E24AA), () => o('meet', 'Dashboard')),
        _Dest('Reports', 'Attendance reports', const Color(0xFFD81B60), () => o('meet', 'Reports')),
        _Dest('Reports', 'NAAC / NBA reports', const Color(0xFF00695C), () => _push(const NaacReportsScreen())),
      ],
      if (u.isAdmin) ...[
        _Dest('Admin', 'Faculty list', const Color(0xFF5E35B1), () => o('meet', 'Faculty')),
        _Dest('Admin', 'Users & roles', const Color(0xFF37474F), () => _push(const UsersScreen())),
        _Dest('Admin', 'Login activity', const Color(0xFF00695C), () => _push(const LoginActivityScreen()),
            'Who logged in and out, with time'),
        _Dest('Admin', 'Institution & letterhead', const Color(0xFF6D4C41), () => _push(const InstitutionScreen())),
        _Dest('Admin', 'Download all data', const Color(0xFF455A64), _downloadAll),
      ],
      _Dest('More', 'Help desk', const Color(0xFF1E88E5), _helpDesk, 'Email or call'),
      _Dest('More', 'Share the app', const Color(0xFF00897B), shareThisApp),
    ];
  }

  Widget _quick(IconData icon, String label, Color color, VoidCallback onTap) => Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(16)),
                child: Icon(icon, color: Colors.white),
              ),
              const SizedBox(height: 6),
              Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
            ]),
          ),
        ),
      );

  Future<void> _scanNow(List<Meeting> meetings) async {
    final now = DateTime.now();
    final today = meetings
        .where((m) => m.hostUid == u.uid && m.start.year == now.year && m.start.month == now.month && m.start.day == now.day)
        .toList()
      ..sort((a, b) => (a.start.difference(now).abs()).compareTo(b.start.difference(now).abs()));
    if (today.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No meeting of yours today. Open a meeting to scan ID cards.')));
      return;
    }
    _push(MeetingDetailScreen(meetingId: today.first.id!));
  }

  Future<void> _newMeeting() async {
    final m = await showMeetingForm(context);
    if (m == null) return;
    final id = await AppDb.instance.saveMeeting(m);
    if (mounted) _push(MeetingDetailScreen(meetingId: id));
  }

  Widget _quickRow(List<Meeting> meetings) => Row(children: [
        if (u.canHost) ...[
          _quick(Icons.add, 'New meeting', const Color(0xFF00897B), _newMeeting),
          _quick(Icons.qr_code_scanner, 'Scan ID', const Color(0xFF3949AB), () => _scanNow(meetings)),
        ] else ...[
          _quick(Icons.qr_code, 'My barcode', const Color(0xFF3949AB), () async {
            final f = await AppDb.instance.getFaculty(u.facultyCode).catchError((Object _) => null);
            if (mounted) showBarcodeSheet(context, name: u.name, value: f?.barcodeValue ?? u.facultyCode);
          }),
          _quick(Icons.person_search, 'Research profile', const Color(0xFF01579B), () => _push(const ResearchProfilesScreen())),
        ],
        _quick(Icons.post_add, 'Add paper', const Color(0xFF0277BD), () => addPublication(context)),
        _quick(Icons.task_alt, 'My actions', const Color(0xFFC62828), () => _push(const ActionsScreen())),
      ]);

  Widget _todayItem(IconData icon, Color color, String title, String sub, VoidCallback onTap, {Widget? trailing}) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                if (sub.isNotEmpty)
                  Text(sub, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ]),
            ),
            trailing ?? const Icon(Icons.chevron_right),
          ]),
        ),
      );

  String _when(Meeting m, DateTime now) {
    final t = DateFormat('h:mm a').format(m.start);
    final mins = m.start.difference(now).inMinutes;
    if (now.isAfter(m.start)) return 'Now · until ${DateFormat('h:mm a').format(m.end)}';
    if (mins < 60) return 'in $mins min · $t';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(m.start.year, m.start.month, m.start.day);
    final d = day.difference(today).inDays;
    if (d == 0) return 'Today · $t';
    if (d == 1) return 'Tomorrow · $t';
    return '${DateFormat('EEE d MMM').format(m.start)} · $t';
  }

  Widget _today(List<Meeting> meetings) {
    final now = DateTime.now();
    final next = meetings.where((m) => m.end.isAfter(now)).toList()..sort((a, b) => a.start.compareTo(b.start));
    final rows = actionRows(meetings, const {});
    final weekEnd = now.add(const Duration(days: 7));
    final mine = rows
        .where((r) => u.facultyCode.isNotEmpty && r.item.actionCode == u.facultyCode && !r.isDone)
        .where((r) => r.item.due == null || r.item.due!.isBefore(weekEnd))
        .toList();
    final overdueHosted =
        rows.where((r) => r.meeting.hostUid == u.uid && r.stateAt(now) == ActionState.overdue).length;
    final items = <Widget>[];
    if (next.isNotEmpty) {
      final m = next.first;
      items.add(_todayItem(Icons.event, _teal, m.title, [_when(m, now), if (m.venue.isNotEmpty) m.venue].join(' · '),
          () => _push(MeetingDetailScreen(meetingId: m.id!)),
          trailing: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _teal, visualDensity: VisualDensity.compact),
            onPressed: () => _push(MeetingDetailScreen(meetingId: m.id!)),
            child: const Text('Open'),
          )));
    }
    if (mine.isNotEmpty) {
      final first = mine.first;
      items.add(_todayItem(
          Icons.task_alt,
          const Color(0xFFC62828),
          '${mine.length} action${mine.length == 1 ? '' : 's'} due this week',
          '${first.item.title}${first.item.due == null ? '' : ' · due ${DateFormat('EEE d MMM').format(first.item.due!)}'}',
          () => _push(const ActionsScreen())));
    }
    if (overdueHosted > 0) {
      items.add(_todayItem(Icons.warning_amber, const Color(0xFFEF6C00),
          '$overdueHosted overdue action${overdueHosted == 1 ? '' : 's'} in your meetings', 'Confirm or follow up',
          () => _push(const ActionsScreen())));
    }
    items.add(FutureBuilder<ResearchProfile?>(
      future: _profile,
      builder: (context, p) {
        if (p.connectionState != ConnectionState.done) return const SizedBox.shrink();
        final prof = p.data;
        if (prof != null && !prof.isEmpty && !prof.isStale(DateTime.now())) return const SizedBox.shrink();
        return _todayItem(
            Icons.school,
            const Color(0xFF1565C0),
            prof == null || prof.isEmpty ? 'Add your research profile' : 'Update your research profile',
            'Tap Refresh from ORCID',
            () => _push(const ResearchProfilesScreen()));
      },
    ));
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Today', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          if (next.isEmpty && mine.isEmpty && overdueHosted == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('No meetings coming up and no actions due. All clear!',
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
          ...items,
        ]),
      ),
    );
  }

  Widget _group(String title, List<_Dest> ds) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(title.toUpperCase(),
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < ds.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 16),
                ListTile(
                  leading: Container(width: 10, height: 10, decoration: BoxDecoration(color: ds[i].color, shape: BoxShape.circle)),
                  minLeadingWidth: 10,
                  title: Text(ds[i].title),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (ds[i].hint.isNotEmpty)
                      Text(ds[i].hint, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const Icon(Icons.chevron_right),
                  ]),
                  onTap: ds[i].onTap,
                ),
              ],
            ]),
          ),
        ]),
      );

  void _bottomTap(int i, List<String> labels) {
    switch (labels[i]) {
      case 'Meetings':
        widget.onOpen('meet', 'Meetings');
      case 'Research':
        widget.onOpen('rnd', 'Funding');
      case 'Reports':
        widget.onOpen('meet', 'Dashboard');
      case 'Me':
        _push(const MeScreen());
    }
  }

  @override
  Widget build(BuildContext context) {
    final hour = DateTime.now().hour;
    final greet = hour < 12 ? 'Good morning' : (hour < 17 ? 'Good afternoon' : 'Good evening');
    final labels = ['Home', 'Meetings', 'Research', if (_seesOthers) 'Reports', 'Me'];
    final icons = {
      'Home': Icons.home_outlined,
      'Meetings': Icons.event_outlined,
      'Research': Icons.science_outlined,
      'Reports': Icons.bar_chart,
      'Me': Icons.person_outline,
    };
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        title: const LogoTitle('CoordiNet', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: const [RefreshButton(), NotificationBell(), SizedBox(width: 4)],
      ),
      // Swipe left on Home to go to Meetings (then keep swiping through the tabs).
      body: GestureDetector(
        onHorizontalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -350) widget.onOpen('meet', 'Meetings');
        },
        child: StreamBuilder<List<Meeting>>(
        stream: _meetings,
        builder: (context, snap) {
          final meetings = snap.data ?? const <Meeting>[];
          final q = _q.trim().toLowerCase();
          final all = _dests();
          final shown = q.isEmpty ? all : all.where((d) => d.title.toLowerCase().contains(q) || d.group.toLowerCase().contains(q)).toList();
          final groups = <String>[];
          for (final d in shown) {
            if (!groups.contains(d.group)) groups.add(d.group);
          }
          return ListView(padding: EdgeInsets.zero, children: [
            // Header: photo, greeting, search
            CampusBackground(
              alignment: const Alignment(0, -0.55),
              wash: const [Color(0xCC00463E), Color(0x5500463E), Color(0x0000463E), Color(0x99F5F7FA)],
              stops: const [0, 0.45, 0.75, 1],
              child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              child: Column(children: [
                Row(children: [
                  GestureDetector(
                    onTap: () => _push(const MeScreen()),
                    child: Stack(children: [
                      Container(
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                        child: u.facultyCode.isEmpty
                            ? CircleAvatar(radius: 24, child: Text(u.name.isEmpty ? '?' : u.name[0].toUpperCase()))
                            : FacultyAvatarLite(code: u.facultyCode, name: u.name, radius: 24),
                      ),
                      const Positioned(
                        right: 0,
                        bottom: 0,
                        child: CircleAvatar(radius: 10, backgroundColor: Colors.white, child: Icon(Icons.photo_camera, size: 12, color: _teal)),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(greet, style: const TextStyle(color: Color(0xFFCDEDE8), fontSize: 13)),
                      Text(u.name, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(u.roleLabel, style: const TextStyle(color: Color(0xFFCDEDE8), fontSize: 12.5)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 14),
                TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _q = v),
                  decoration: InputDecoration(
                    hintText: 'Search: minutes, NAAC, funding…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _q.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() {
                              _search.clear();
                              _q = '';
                            })),
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
                // Room to see the college photo.
                AnimatedBuilder(
                  animation: CampusPhoto.instance.off,
                  builder: (_, __) => SizedBox(height: CampusPhoto.instance.off.value ? 0 : 120),
                ),
              ]),
            ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (q.isEmpty) ...[
                      _today(meetings),
                      const SizedBox(height: 12),
                      _quickRow(meetings),
                    ],
                    if (shown.isEmpty)
                      const Padding(padding: EdgeInsets.all(24), child: Text('Nothing matches your search.', textAlign: TextAlign.center)),
                    for (final g in groups) _group(g, shown.where((d) => d.group == g).toList()),
                  ]),
                ),
              ),
            ),
          ]);
        },
      ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: 0,
        indicatorColor: _teal.withValues(alpha: 0.18),
        onDestinationSelected: (i) => _bottomTap(i, labels),
        destinations: [for (final l in labels) NavigationDestination(icon: Icon(icons[l]), label: l)],
      ),
    );
  }
}

/// Small round photo (or first letter) that follows photo changes.
class FacultyAvatarLite extends StatefulWidget {
  final String code, name;
  final double radius;
  const FacultyAvatarLite({super.key, required this.code, required this.name, this.radius = 20});

  @override
  State<FacultyAvatarLite> createState() => _FacultyAvatarLiteState();
}

class _FacultyAvatarLiteState extends State<FacultyAvatarLite> {
  Uint8List? _p;

  @override
  void initState() {
    super.initState();
    AppDb.instance.photoVersion.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    AppDb.instance.photoVersion.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final p = await AppDb.instance.getPhoto(widget.code);
    if (mounted) setState(() => _p = p);
  }

  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: widget.radius,
        backgroundColor: const Color(0xFFB2DFDB),
        foregroundImage: _p == null ? null : MemoryImage(_p!),
        child: Text(widget.name.isEmpty ? '?' : widget.name[0].toUpperCase(),
            style: TextStyle(color: const Color(0xFF004D40), fontWeight: FontWeight.w700, fontSize: widget.radius * 0.8)),
      );
}
