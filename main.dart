import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_lock.dart';
import 'campus_photo.dart';
import 'login_log.dart';
import 'notices.dart';
import 'reminders.dart';
import 'screens/account_screen.dart';
import 'screens/dashboard_tab.dart';
import 'db.dart';
import 'export_all.dart';
import 'screens/faculty_tab.dart';
import 'screens/funding_tab.dart';
import 'screens/history_screen.dart';
import 'screens/home_page.dart';
import 'screens/login_activity_screen.dart';
import 'screens/login_screen.dart';
import 'screens/me_screen.dart';
import 'screens/meetings_tab.dart';
import 'screens/notifications_screen.dart';
import 'institution.dart';
import 'screens/actions_screen.dart';
import 'screens/institution_screen.dart';
import 'screens/letterhead_screen.dart';
import 'screens/naac_reports.dart';
import 'screens/research_profile_screen.dart';
import 'screens/minutes_register.dart';
import 'screens/page_banner.dart';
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
      CampusPhoto.instance.start();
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
      navigatorKey: AppNav.navigatorKey,
      navigatorObservers: [AppNav.observer],
      builder: (context, child) => GestureShell(menu: _gestureMenu, child: child ?? const SizedBox.shrink()),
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
  String? _pendingTab; // tab to open after a feature tile is tapped on the home page
  final _reportsKey = GlobalKey<ReportsTabState>();
  final _historyKey = GlobalKey<HistoryScreenState>();
  final _dashboardKey = GlobalKey<DashboardTabState>();

  // Swipe left / right between the tabs of a portfolio.
  PageController? _pager;
  String _pagerFor = '';
  double _edgePull = 0; // how far the first tab was pulled right (to go Home)

  PageController _pagerAt(String key, int page) {
    if (_pager == null || _pagerFor != key) {
      final old = _pager;
      if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      _pager = PageController(initialPage: page);
      _pagerFor = key;
    }
    return _pager!;
  }

  void _goHome() => setState(() {
        _portfolio = null;
        _edgePull = 0;
      });

  bool _switching = false; // one section change per swipe

  /// Swiped past the first (dir -1) or last (dir +1) tab: go to the
  /// neighbouring section. Order: Home, Meetings tabs, Research tabs, Me.
  void _nextSection(int dir) {
    if (_switching) return;
    _switching = true;
    _edgePull = 0;
    if (_portfolio == 'meet') {
      if (dir < 0) {
        _goHome();
      } else {
        setState(() {
          _portfolio = 'rnd';
          _index = 1;
        });
      }
    } else if (_portfolio == 'rnd') {
      if (dir < 0) {
        setState(() {
          _portfolio = 'meet';
          _index = 99; // last Meetings tab
        });
      } else {
        AppNav.push(const MeScreen());
      }
    }
  }

  void _onOpenRequest() {
    final r = AppNav.open.value;
    if (r == null || !mounted) return;
    AppNav.open.value = null;
    _pagerFor = ''; // jump to the tab asked for
    setState(() {
      _portfolio = r.$1;
      _index = 1;
      _pendingTab = r.$2;
    });
  }

  StreamSubscription<List<FundingCall>>? _callsSub;

  void _setViewer() {
    final u = widget.user;
    AppDb.instance.viewer = Viewer(
        uid: u.uid, name: u.name, code: u.facultyCode, viewAll: u.canViewAll, role: u.isAdmin ? 'admin' : u.role);
  }

  @override
  void initState() {
    super.initState();
    AppNav.open.addListener(_onOpenRequest);
    _setViewer();
    Session.instance.claimMyCode();
    // Admin: copy meetings made before private meetings, once.
    if (widget.user.isAdmin) {
      AppDb.instance
          .migrateOldMeetings(adminUid: widget.user.uid, adminName: widget.user.name)
          .catchError((Object _) => 0);
      AppDb.instance.syncDepartments().catchError((Object _) {});
    }
    Reminders.instance.setEnabled(widget.user.reminders);
    LoginTracker.instance.start(
        uid: widget.user.uid, name: widget.user.name, code: widget.user.facultyCode, role: widget.user.role);
    InstitutionDb.instance.start();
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
    _pager?.dispose();
    AppNav.open.removeListener(_onOpenRequest);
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
      _pagerFor = ''; // open the next portfolio at the tab asked for
      return HomePage(
        user: u,
        onOpen: (p, [tab]) => setState(() {
          _portfolio = p;
          _index = 1;
          _pendingTab = tab;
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
    if (_pendingTab != null) {
      final i = tabs.indexWhere((t) => t.$2.label == _pendingTab);
      if (i > 0) _index = i;
      _pendingTab = null;
    }
    final index = _index.clamp(1, tabs.length - 1);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _portfolio = null);
      },
      child: Scaffold(
        body: ValueListenableBuilder<int>(
          valueListenable: AppRefresh.tick,
          builder: (_, tick, __) {
            final pages = [for (final t in tabs.skip(1)) _KeepAlive(child: t.$1)];
            return KeyedSubtree(
              key: ValueKey('tabs$tick'),
              // Pulling the first tab to the right goes back to Home.
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n.depth != 0 || n.metrics.axis != Axis.horizontal) return false;
                  if (n is ScrollStartNotification) {
                    _switching = false;
                    _edgePull = 0;
                  } else if (n is OverscrollNotification && n.overscroll < 0 && index == 1) {
                    _edgePull += -n.overscroll;
                    if (_edgePull > 40) _nextSection(-1);
                  } else if (n is OverscrollNotification && n.overscroll > 0 && index == tabs.length - 1) {
                    _edgePull += n.overscroll;
                    if (_edgePull > 40) _nextSection(1);
                  } else if (n is ScrollEndNotification) {
                    _edgePull = 0;
                  }
                  return false;
                },
                child: PageView(
                  controller: _pagerAt('$_portfolio-${tabs.length}-$tick', index - 1),
                  physics: const ClampingScrollPhysics(),
                  onPageChanged: (p) {
                    final i = p + 1;
                    setState(() => _index = i);
                    if (tabs[i].$1 is ReportsTab) _reportsKey.currentState?.reload();
                    if (tabs[i].$1 is HistoryScreen) _historyKey.currentState?.reload();
                    if (tabs[i].$1 is DashboardTab) _dashboardKey.currentState?.reload();
                  },
                  children: pages,
                ),
              ),
            );
          },
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          indicatorColor: (_portfolio == 'rnd' ? PageColors.rndMeetings : PageColors.meetings).first.withValues(alpha: 0.22),
          onDestinationSelected: (i) {
            if (i == 0) {
              setState(() => _portfolio = null);
              return;
            }
            // Slide to the tab; onPageChanged refreshes it.
            if (_pager?.hasClients ?? false) {
              _pager!.animateToPage(i - 1, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
            } else {
              setState(() => _index = i);
            }
          },
          destinations: [for (final t in tabs) t.$2],
        ),
      ),
    );
  }
}

/// Welcome banner whose gradient slowly drifts between indigo, teal and purple.
class _AnimatedBanner extends StatefulWidget {
  final Widget child;
  const _AnimatedBanner({required this.child});

  @override
  State<_AnimatedBanner> createState() => _AnimatedBannerState();
}

class _AnimatedBannerState extends State<_AnimatedBanner> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 8))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = Curves.easeInOut.transform(_c.value);
          return Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: LinearGradient(
                begin: Alignment(-1 + t, -1),
                end: Alignment(1, 1 - t),
                colors: [
                  Color.lerp(const Color(0xFF283593), const Color(0xFF6A1B9A), t)!,
                  Color.lerp(const Color(0xFF00897B), const Color(0xFF1E88E5), t)!,
                ],
              ),
            ),
            child: child,
          );
        },
        child: widget.child,
      );
}

/// The banner's hub icon, turning slowly.
class _SpinningHub extends StatefulWidget {
  const _SpinningHub();

  @override
  State<_SpinningHub> createState() => _SpinningHubState();
}

class _SpinningHubState extends State<_SpinningHub> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: _c, child: const Icon(Icons.hub, size: 56, color: Colors.white70));
}

// Contact shown on the home page.
const kContactEmail = 'sajube82@gmail.com';
const kContactPhone = '9597594167';
const kContactPhone2 = '9952325010';

/// One feature on the home page: opens a tab in a portfolio.
class _Feature {
  final String portfolio, tab, title, text;
  final IconData icon;
  final Color color;
  const _Feature(this.portfolio, this.tab, this.icon, this.color, this.title, this.text);
}

/// First screen after login: a welcome banner, the two portfolios, every
/// feature with a short description, admin tools and the contact.
class _PortfolioHome extends StatelessWidget {
  final AppUser user;
  final void Function(String portfolio, [String? tab]) onOpen;
  const _PortfolioHome({required this.user, required this.onOpen});

  List<_Feature> get _features {
    final seesOthers = user.canViewAll || user.isPrincipal || user.isHod;
    return [
      _Feature('meet', 'Meetings', Icons.event_available, const Color(0xFF00897B), 'Meetings',
          user.canHost ? 'Create private meetings and invite people' : 'Meetings you are invited to'),
      _Feature('meet', 'Meetings', Icons.qr_code_scanner, const Color(0xFF3949AB), 'ID-card attendance',
          user.canHost ? 'Scan ID cards; Present or Late by time' : 'See whether you were marked present'),
      _Feature('meet', 'Meetings', Icons.videocam, const Color(0xFF1E88E5), 'Online meetings',
          'Join Meet / Zoom links; attendance is marked automatically'),
      _Feature('meet', 'Meetings', Icons.description, const Color(0xFF6D4C41), 'Minutes of meeting',
          'Drafted from the agenda when a meeting ends; share as PDF'),
      _Feature('meet', 'register', Icons.folder_copy, const Color(0xFF7B1E3A), 'Minutes register',
          'All minutes on the ${InstitutionDb.instance.current.value.letterheadLabel} with reference numbers; search by type, number, date'),
      _Feature('meet', 'actions', Icons.task_alt, const Color(0xFFC62828), 'Action items',
          user.canHost ? 'Track actions from the minutes: owners, due dates, overdue, confirm done' : 'Your actions from the minutes; report them as done'),
      if (seesOthers)
        _Feature('meet', 'Dashboard', Icons.insights, const Color(0xFF8E24AA), 'Dashboard',
            'Attendance %, monthly trend, departments, below 75%'),
      if (seesOthers)
        _Feature('meet', 'Reports', Icons.bar_chart, const Color(0xFFD81B60), 'Reports',
            'Attendance per faculty with CSV export'),
      if (!user.isAdmin && user.facultyCode.isNotEmpty)
        _Feature('meet', 'My attendance', Icons.history, const Color(0xFF546E7A), 'My attendance',
            'Your meetings, status and attendance %'),
      if (user.isAdmin)
        _Feature('meet', 'Faculty', Icons.badge, const Color(0xFF5E35B1), 'Faculty list',
            'Add or import faculty, photos and departments'),
      _Feature('rnd', 'Funding', Icons.campaign, const Color(0xFFF4511E), 'Funding calls',
          'Grant calls with deadline countdown and reminders'),
      _Feature('rnd', 'Projects', Icons.account_balance, const Color(0xFF43A047), 'Projects & grants',
          'Proposals and sanctioned projects with proof and UC'),
      _Feature('rnd', 'Publications', Icons.menu_book, const Color(0xFF0277BD), 'Publications & patents',
          'Papers, impact factor, patents, front-page proof'),
      _Feature('rnd', 'rprofile', Icons.person_search, const Color(0xFF01579B), 'Research profile',
          'Scopus, Google Scholar, ResearchGate and ORCID citations and h-index'),
      _Feature('rnd', 'naac', Icons.verified_outlined, const Color(0xFF00695C), 'NAAC / NBA reports',
          'Grants, papers per teacher, books, patents by year; Excel tables'),
      _Feature('rnd', 'R&D meetings', Icons.groups, const Color(0xFF283593), 'R&D meetings',
          'Research coordinator meetings and minutes'),
    ];
  }

  Future<void> _download(BuildContext context) async {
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final features = _features;

    Widget portfolio(String id, String title, String text, List<IconData> icons, List<Color> colors) => Card(
          clipBehavior: Clip.antiAlias,
          elevation: 2,
          child: InkWell(
            onTap: () => onOpen(id),
            child: Container(
              decoration: BoxDecoration(gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight)),
              padding: const EdgeInsets.all(18),
              child: Row(children: [
                // A small "picture": the portfolio's main icon with two badges.
                SizedBox(
                  width: 84,
                  height: 84,
                  child: Stack(children: [
                    Positioned(
                      left: 0,
                      top: 6,
                      child: CircleAvatar(
                        radius: 36,
                        backgroundColor: Colors.white.withValues(alpha: 0.22),
                        child: Icon(icons.first, size: 40, color: Colors.white),
                      ),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: CircleAvatar(radius: 15, backgroundColor: Colors.white, child: Icon(icons[1], size: 17, color: colors.first)),
                    ),
                    Positioned(
                      right: 2,
                      bottom: 0,
                      child: CircleAvatar(radius: 15, backgroundColor: Colors.white, child: Icon(icons[2], size: 17, color: colors.last)),
                    ),
                  ]),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: Colors.white)),
                    const SizedBox(height: 4),
                    Text(text, style: TextStyle(color: Colors.white.withValues(alpha: 0.92))),
                  ]),
                ),
                const Icon(Icons.arrow_forward_ios, color: Colors.white, size: 18),
              ]),
            ),
          ),
        );

    Widget featureTile(_Feature f) => Card(
          elevation: 0,
          color: f.color.withValues(alpha: 0.08),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: f.color.withValues(alpha: 0.25))),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              final Widget? page = switch (f.tab) {
                'register' => const MinutesRegisterScreen(),
                'actions' => const ActionsScreen(),
                'naac' => const NaacReportsScreen(),
                'rprofile' => const ResearchProfilesScreen(),
                _ => null,
              };
              if (page != null) {
                Navigator.push(context, MaterialPageRoute(builder: (_) => page));
              } else {
                onOpen(f.portfolio, f.tab);
              }
            },
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: f.color, borderRadius: BorderRadius.circular(12)),
                  child: Icon(f.icon, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(f.text, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                  ]),
                ),
              ]),
            ),
          ),
        );

    Widget contactButton(IconData icon, String label, Color color, String url) => OutlinedButton.icon(
          onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
          icon: Icon(icon, color: color),
          label: Text(label),
        );

    return Scaffold(
      appBar: AppBar(
        title: const LogoTitle('CoordiNet', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: const [RefreshButton(), NotificationBell(), AccountButton(), SizedBox(width: 8)],
      ),
      body: LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth > 1000 ? 3 : (box.maxWidth > 620 ? 2 : 1);
        return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
          // Welcome banner (its colours drift slowly)
          _AnimatedBanner(
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Welcome, ${user.name.split(' ').first}',
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white)),
                  const SizedBox(height: 4),
                  Text('Meetings, attendance, minutes and research in one place',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.9))),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(20)),
                    child: Text(
                        '${user.roleLabel}${user.facultyCode.isEmpty ? '' : '  •  ${user.facultyCode}'}  •  ${DateFormat('EEE, d MMM').format(DateTime.now())}',
                        style: const TextStyle(color: Colors.white, fontSize: 12.5)),
                  ),
                ]),
              ),
              const _SpinningHub(),
            ]),
          ),
          const SizedBox(height: 14),
          FadeSlideIn(delay: const Duration(milliseconds: 80), child: portfolio('rnd', 'Research & Development', 'R&D meetings, funding calls, projects & grants, publications & patents',
              [Icons.science, Icons.menu_book, Icons.campaign], const [Color(0xFF3949AB), Color(0xFF8E24AA)])),
          const SizedBox(height: 6),
          FadeSlideIn(delay: const Duration(milliseconds: 160), child: portfolio(
              'meet',
              'Meetings',
              'Department, principal and management meetings, attendance and minutes',
              [Icons.groups, Icons.qr_code_scanner, Icons.description],
              const [Color(0xFF00897B), Color(0xFF43A047)])),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
            child: Text('What you can do', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          GridView.count(
            crossAxisCount: cols,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            childAspectRatio: cols == 1 ? 4.6 : 3.4,
            children: [
              for (var i = 0; i < features.length; i++)
                FadeSlideIn(delay: Duration(milliseconds: 250 + 60 * i), child: featureTile(features[i])),
            ],
          ),
          if (user.isAdmin) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
              child: Text('Admin tools', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
            Card(
              child: ListTile(
                leading: const CircleAvatar(backgroundColor: Color(0xFF6D4C41), child: Icon(Icons.account_balance, color: Colors.white)),
                title: const Text('Institution'),
                subtitle: const Text('Name, short name and address used on letters, reports and reference numbers'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const InstitutionScreen())),
              ),
            ),
            Card(
              child: ListTile(
                leading: const CircleAvatar(backgroundColor: Color(0xFF00897B), child: Icon(Icons.download, color: Colors.white)),
                title: const Text('Download all data'),
                subtitle: const Text('Users, faculty, meetings, attendance, funding calls, projects and publications as Excel (CSV) files in one ZIP'),
                onTap: () => _download(context),
              ),
            ),
            Card(
              child: ListTile(
                leading: const CircleAvatar(backgroundColor: Color(0xFF5D4037), child: Icon(Icons.article, color: Colors.white)),
                title: const Text('Letterhead'),
                subtitle: const Text('Upload a new letterhead (Word or pictures). New letters use it; issued letters keep theirs.'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LetterheadScreen())),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
            child: Text('Contact', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const CircleAvatar(radius: 24, backgroundColor: Color(0xFF283593), child: Icon(Icons.support_agent, color: Colors.white)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('CoordiNet help desk', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      Text('Questions, access or roles: write or call', style: TextStyle(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 8),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.email, color: Color(0xFFD93025)),
                  title: const SelectableText(kContactEmail),
                  onTap: () => launchUrl(Uri.parse('mailto:$kContactEmail?subject=CoordiNet'), mode: LaunchMode.externalApplication),
                ),
                for (final ph in [kContactPhone, kContactPhone2])
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.call, color: Color(0xFF1E88E5)),
                    title: SelectableText('+91 $ph'),
                    trailing: IconButton(
                      tooltip: 'WhatsApp',
                      icon: const Icon(Icons.chat, color: Color(0xFF25D366)),
                      onPressed: () => launchUrl(Uri.parse('https://wa.me/91$ph'), mode: LaunchMode.externalApplication),
                    ),
                    onTap: () => launchUrl(Uri.parse('tel:+91$ph'), mode: LaunchMode.externalApplication),
                  ),
                const SizedBox(height: 4),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  contactButton(Icons.email, 'Email', const Color(0xFFD93025), 'mailto:$kContactEmail?subject=CoordiNet'),
                  contactButton(Icons.call, 'Call', const Color(0xFF1E88E5), 'tel:+91$kContactPhone'),
                  contactButton(Icons.call, 'Call 2', const Color(0xFF1E88E5), 'tel:+91$kContactPhone2'),
                  contactButton(Icons.chat, 'WhatsApp', const Color(0xFF25D366), 'https://wa.me/91$kContactPhone'),
                ]),
              ]),
            ),
          ),
        ]);
      }),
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

/// Keeps a swiped-away tab alive, so it does not reload or lose its place.
class _KeepAlive extends StatefulWidget {
  final Widget child;
  const _KeepAlive({required this.child});

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// The swipe-up menu: every main page the signed-in user may open.
List<MenuEntry> _gestureMenu() {
  final u = Session.instance.current;
  if (u == null) return const [];
  final seesOthers = u.canViewAll || u.isPrincipal || u.isHod;
  return [
    MenuEntry('Main', 'Home', Icons.home_outlined, () => AppNav.openSection(null)),
    MenuEntry('Main', 'Me', Icons.person_outline, () => AppNav.push(const MeScreen())),
    MenuEntry('Main', 'Notifications', Icons.notifications_none, () => AppNav.push(const NotificationsScreen())),
    MenuEntry('Meetings', 'Meetings', Icons.event_note, () => AppNav.openSection('meet', 'Meetings')),
    MenuEntry('Meetings', 'Action items', Icons.task_alt, () => AppNav.push(const ActionsScreen())),
    if (u.canHost) MenuEntry('Meetings', 'Minutes register', Icons.menu_book, () => AppNav.push(const MinutesRegisterScreen())),
    if (!u.isAdmin) MenuEntry('Meetings', 'My attendance', Icons.history, () => AppNav.openSection('meet', 'My attendance')),
    if (u.isAdmin) MenuEntry('Meetings', 'Faculty', Icons.badge, () => AppNav.openSection('meet', 'Faculty')),
    MenuEntry('Research', 'R&D meetings', Icons.event_note, () => AppNav.openSection('rnd', 'R&D meetings')),
    MenuEntry('Research', 'Funding calls', Icons.campaign_outlined, () => AppNav.openSection('rnd', 'Funding')),
    MenuEntry('Research', 'Projects', Icons.account_balance_outlined, () => AppNav.openSection('rnd', 'Projects')),
    MenuEntry('Research', 'Publications', Icons.menu_book_outlined, () => AppNav.openSection('rnd', 'Publications')),
    MenuEntry('Research', 'Research profiles', Icons.person_search, () => AppNav.push(const ResearchProfilesScreen())),
    if (seesOthers) MenuEntry('Reports', 'Dashboard', Icons.insights, () => AppNav.openSection('meet', 'Dashboard')),
    if (seesOthers) MenuEntry('Reports', 'Reports', Icons.bar_chart, () => AppNav.openSection('meet', 'Reports')),
    if (seesOthers) MenuEntry('Reports', 'NAAC / NBA', Icons.assessment_outlined, () => AppNav.push(const NaacReportsScreen())),
    if (u.isAdmin) MenuEntry('Admin', 'Users & roles', Icons.manage_accounts, () => AppNav.push(const UsersScreen())),
    if (u.isAdmin) MenuEntry('Admin', 'Login activity', Icons.login, () => AppNav.push(const LoginActivityScreen())),
    if (u.isAdmin) MenuEntry('Admin', 'Institution', Icons.apartment, () => AppNav.push(const InstitutionScreen())),
  ];
}
