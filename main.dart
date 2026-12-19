import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app_lock.dart';
import 'notices.dart';
import 'reminders.dart';
import 'screens/account_screen.dart';
import 'screens/dashboard_tab.dart';
import 'db.dart';
import 'screens/faculty_tab.dart';
import 'screens/funding_tab.dart';
import 'screens/history_screen.dart';
import 'screens/login_screen.dart';
import 'screens/meetings_tab.dart';
import 'screens/notifications_screen.dart';
import 'screens/reports_tab.dart';
import 'screens/rnd_screens.dart';
import 'session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String? problem;
  final options = await loadFirebaseOptions();
  if (options == null) {
    problem = 'google-services.json was not found inside this app.';
  } else {
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: options);
    } catch (e) {
      problem = 'Firebase could not start: $e';
    }
  }
  runApp(AttendanceApp(problem: problem));
}

class AttendanceApp extends StatelessWidget {
  /// Why Firebase could not start, or null when it is ready.
  final String? problem;
  const AttendanceApp({super.key, this.problem});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CoordiNet',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1E5AA8),
        useMaterial3: true,
      ),
      home: problem == null ? const AuthGate() : FirebaseSetupNeededScreen(problem: problem!),
    );
  }
}

/// Logged out -> login screen. Logged in -> the app, with tabs for the user's role.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: Session.instance.authChanges(),
      builder: (context, auth) {
        if (auth.connectionState == ConnectionState.waiting) return const _Loading();
        final user = auth.data;
        if (user == null) {
          Session.instance.current = null;
          return const LoginScreen();
        }
        return StreamBuilder<AppUser?>(
          key: ValueKey(user.uid),
          stream: Session.instance.profileStream(user.uid),
          builder: (context, prof) {
            if (prof.hasError) {
              return _ErrorScreen('Could not load your profile.\n${prof.error}');
            }
            if (!prof.hasData && prof.connectionState == ConnectionState.waiting) return const _Loading();
            final p = prof.data;
            if (p == null) return const ProfileSetupScreen();
            Session.instance.current = p;
            return LockGate(
              key: ValueKey('lock-${p.uid}'),
              uid: p.uid,
              child: HomeScreen(key: ValueKey('${p.uid}-${p.role}-${p.facultyCode}'), user: p),
            );
          },
        );
      },
    );
  }
}

class HomeScreen extends StatefulWidget {
  final AppUser user;
  const HomeScreen({super.key, required this.user});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;
  String? _portfolio; // null = home tiles, 'meet' = Meetings, 'rnd' = Research & Development
  final _reportsKey = GlobalKey<ReportsTabState>();
  final _historyKey = GlobalKey<HistoryScreenState>();
  final _dashboardKey = GlobalKey<DashboardTabState>();

  StreamSubscription<List<FundingCall>>? _callsSub;

  void _setViewer() {
    final u = widget.user;
    AppDb.instance.viewer = Viewer(
        uid: u.uid, name: u.name, code: u.facultyCode, viewAll: u.canViewAll, role: u.isAdmin ? 'admin' : u.role);
  }

  @override
  void initState() {
    super.initState();
    _setViewer();
    Session.instance.claimMyCode();
    // Admin: copy meetings made before private meetings, once.
    if (widget.user.isAdmin) {
      AppDb.instance
          .migrateOldMeetings(adminUid: widget.user.uid, adminName: widget.user.name)
          .catchError((Object _) => 0);
    }
    Reminders.instance.setEnabled(widget.user.reminders);
    MeetingSync.start();
    // Funding deadlines: phone reminders and the 🔔 list.
    _callsSub = AppDb.instance.fundingCallsStream().listen((calls) {
      Reminders.instance.syncCalls(calls);
      NoticeCenter.instance.updateCalls(calls);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _callsSub?.cancel();
    MeetingSync.stop();
    super.dispose();
  }

  @override
  void didUpdateWidget(HomeScreen old) {
    super.didUpdateWidget(old);
    _setViewer();
    if (old.user.reminders != widget.user.reminders) {
      Reminders.instance.setEnabled(widget.user.reminders);
    }
    if (old.user.facultyCode != widget.user.facultyCode) NoticeCenter.instance.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.user;
    const account = [NotificationBell(), AccountButton(), SizedBox(width: 8)];

    // Faculty see only their own attendance, so no Dashboard/Reports for them.
    final seesOthers = u.canViewAll || u.isPrincipal || u.isHod;
    final home = (
      const SizedBox.shrink(),
      const NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
    );

    if (_portfolio == null) {
      return _PortfolioHome(
        user: u,
        onOpen: (p) => setState(() {
          _portfolio = p;
          _index = 1;
        }),
      );
    }

    // Meetings: Meetings, Faculty (admin), Dashboard, Reports, My attendance.
    // R&D: R&D meetings, Funding calls, Projects & grants, Publications & patents.
    final tabs = _portfolio == 'rnd'
        ? <(Widget, NavigationDestination)>[
            home,
            (
              const MeetingsTab(key: ValueKey('rnd-meetings'), portfolio: 'rnd'),
              const NavigationDestination(icon: Icon(Icons.event_note), label: 'R&D meetings'),
            ),
            (
              const FundingTab(),
              const NavigationDestination(icon: Icon(Icons.campaign_outlined), label: 'Funding'),
            ),
            (
              const ProjectsTab(),
              const NavigationDestination(icon: Icon(Icons.account_balance_outlined), label: 'Projects'),
            ),
            (
              const PublicationsTab(),
              const NavigationDestination(icon: Icon(Icons.menu_book_outlined), label: 'Publications'),
            ),
          ]
        : <(Widget, NavigationDestination)>[
            home,
            (
              const MeetingsTab(key: ValueKey('meet-meetings'), portfolio: 'meet'),
              const NavigationDestination(icon: Icon(Icons.event_note), label: 'Meetings'),
            ),
            if (u.isAdmin)
              (
                const FacultyTab(),
                const NavigationDestination(icon: Icon(Icons.badge), label: 'Faculty'),
              ),
            if (seesOthers)
              (
                DashboardTab(key: _dashboardKey),
                const NavigationDestination(icon: Icon(Icons.insights), label: 'Dashboard'),
              ),
            if (seesOthers)
              (
                ReportsTab(key: _reportsKey),
                const NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Reports'),
              ),
            if (!u.isAdmin)
              (
                HistoryScreen(key: _historyKey, facultyCode: u.facultyCode, asTab: true, actions: account),
                const NavigationDestination(icon: Icon(Icons.history), label: 'My attendance'),
              ),
          ];
    final index = _index.clamp(1, tabs.length - 1);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _portfolio = null);
      },
      child: Scaffold(
        body: IndexedStack(index: index, children: [for (final t in tabs) t.$1]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: (i) {
            if (i == 0) {
              setState(() => _portfolio = null);
              return;
            }
            setState(() => _index = i);
            // Meetings and Faculty update live; these are refreshed on open.
            if (tabs[i].$1 is ReportsTab) _reportsKey.currentState?.reload();
            if (tabs[i].$1 is HistoryScreen) _historyKey.currentState?.reload();
            if (tabs[i].$1 is DashboardTab) _dashboardKey.currentState?.reload();
          },
          destinations: [for (final t in tabs) t.$2],
        ),
      ),
    );
  }
}

/// First screen after login: two portfolios.
class _PortfolioHome extends StatelessWidget {
  final AppUser user;
  final ValueChanged<String> onOpen;
  const _PortfolioHome({required this.user, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget tile(String id, IconData icon, String title, String lines, Color color) => Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onOpen(id),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(children: [
                CircleAvatar(radius: 30, backgroundColor: color.withValues(alpha: 0.15), child: Icon(icon, size: 30, color: color)),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(lines, style: TextStyle(color: cs.onSurfaceVariant)),
                  ]),
                ),
                const Icon(Icons.chevron_right),
              ]),
            ),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('CoordiNet'),
        actions: const [NotificationBell(), AccountButton(), SizedBox(width: 8)],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
          child: Text('Welcome, ${user.name.split(' ').first}  •  ${user.roleLabel}',
              style: Theme.of(context).textTheme.titleMedium),
        ),
        tile('rnd', Icons.science_outlined, 'Research & Development',
            'R&D meetings, funding calls, projects & grants, publications & patents', Colors.indigo),
        const SizedBox(height: 8),
        tile('meet', Icons.groups_outlined, 'Meetings',
            'Department, principal and management meetings, attendance, minutes${user.canViewAll || user.isPrincipal || user.isHod ? ', dashboard and reports' : ''}',
            Colors.teal),
      ]),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class _ErrorScreen extends StatelessWidget {
  final String text;
  const _ErrorScreen(this.text);

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(text, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => Session.instance.signOut(), child: const Text('Log out')),
            ]),
          ),
        ),
      );
}
