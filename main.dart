import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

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
            return HomeScreen(key: ValueKey('${p.uid}-${p.role}-${p.facultyCode}'), user: p);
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
  final _reportsKey = GlobalKey<ReportsTabState>();
  final _historyKey = GlobalKey<HistoryScreenState>();
  final _dashboardKey = GlobalKey<DashboardTabState>();

  StreamSubscription<List<FundingCall>>? _callsSub;

  void _setViewer() {
    final u = widget.user;
    AppDb.instance.viewer = Viewer(uid: u.uid, name: u.name, code: u.facultyCode, viewAll: u.canViewAll);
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
    // Funding deadlines: phone reminders and the 🔔 list.
    _callsSub = AppDb.instance.fundingCallsStream().listen((calls) {
      Reminders.instance.syncCalls(calls);
      NoticeCenter.instance.updateCalls(calls);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _callsSub?.cancel();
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

    // Admin: Meetings, Faculty, Funding, Dashboard, Reports.
    // Management, Principal, HOD, Faculty: Meetings, Funding, Dashboard, Reports, My attendance.
    // (Meetings shows only what each person hosts or is invited to; management sees all.)
    final tabs = <(Widget, NavigationDestination)>[
      (
        const MeetingsTab(),
        const NavigationDestination(icon: Icon(Icons.event_note), label: 'Meetings'),
      ),
      if (u.isCoordinator)
        (
          const FacultyTab(),
          const NavigationDestination(icon: Icon(Icons.badge), label: 'Faculty'),
        ),
      (
        const FundingTab(),
        const NavigationDestination(icon: Icon(Icons.campaign_outlined), label: 'Funding'),
      ),
      (
        DashboardTab(key: _dashboardKey),
        const NavigationDestination(icon: Icon(Icons.insights), label: 'Dashboard'),
      ),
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
    final index = _index.clamp(0, tabs.length - 1);

    return Scaffold(
      body: IndexedStack(index: index, children: [for (final t in tabs) t.$1]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) {
          setState(() => _index = i);
          // Meetings and Faculty update live; these two are refreshed on open.
          if (tabs[i].$1 is ReportsTab) _reportsKey.currentState?.reload();
          if (tabs[i].$1 is HistoryScreen) _historyKey.currentState?.reload();
          if (tabs[i].$1 is DashboardTab) _dashboardKey.currentState?.reload();
        },
        destinations: [for (final t in tabs) t.$2],
      ),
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
