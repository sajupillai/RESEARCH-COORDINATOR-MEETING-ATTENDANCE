import 'package:flutter/material.dart';

/// Colours for each page, so every screen is easy to recognise.
class PageColors {
  static const meetings = [Color(0xFF00897B), Color(0xFF43A047)];
  static const rndMeetings = [Color(0xFF283593), Color(0xFF5C6BC0)];
  static const funding = [Color(0xFFE65100), Color(0xFFFFA726)];
  static const projects = [Color(0xFF2E7D32), Color(0xFF66BB6A)];
  static const publications = [Color(0xFF01579B), Color(0xFF29B6F6)];
  static const faculty = [Color(0xFF4527A0), Color(0xFF7E57C2)];
  static const dashboard = [Color(0xFF6A1B9A), Color(0xFFAB47BC)];
  static const reports = [Color(0xFFAD1457), Color(0xFFEC407A)];
  static const history = [Color(0xFF37474F), Color(0xFF78909C)];
  static const notices = [Color(0xFFEF6C00), Color(0xFFFFB300)];
  static const users = [Color(0xFF263238), Color(0xFF546E7A)];
  static const actions = [Color(0xFFC62828), Color(0xFFEF5350)];
  static const naac = [Color(0xFF00695C), Color(0xFF26A69A)];
  static const institution = [Color(0xFF5D4037), Color(0xFF8D6E63)];
}

/// App bar in the page's colour, with white text and icons.
/// Reloads whatever page is open: list pages are opened again fresh (their
/// data is read again from the server); the home tabs are rebuilt.
class AppRefresh {
  AppRefresh._();
  static final ValueNotifier<int> tick = ValueNotifier(0);
  static void bump() => tick.value++;
}

class _InstantRoute<T> extends MaterialPageRoute<T> {
  _InstantRoute({required super.builder, super.settings});
  @override
  Duration get transitionDuration => Duration.zero;
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 250);
}

void refreshPage(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route is MaterialPageRoute && !route.isFirst) {
    Navigator.of(context).pushReplacement(_InstantRoute<Object?>(builder: route.builder, settings: route.settings));
  } else {
    AppRefresh.bump();
  }
  ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(const SnackBar(content: Text('Refreshed'), duration: Duration(milliseconds: 900)));
}

/// Refresh button for app bars.
class RefreshButton extends StatelessWidget {
  const RefreshButton({super.key});
  @override
  Widget build(BuildContext context) =>
      IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: () => refreshPage(context));
}

/// [refresh]: show the Refresh button (leave it off on forms, so typed text
/// is not lost).
AppBar colouredAppBar({
  required String title,
  required List<Color> colors,
  List<Widget>? actions,
  Widget? leading,
  bool automaticallyImplyLeading = true,
  PreferredSizeWidget? bottom,
  bool refresh = true,
}) =>
    AppBar(
      automaticallyImplyLeading: automaticallyImplyLeading,
      bottom: bottom,
      titleSpacing: automaticallyImplyLeading || leading != null ? 0 : 16,
      title: LogoTitle(title),
      foregroundColor: Colors.white,
      backgroundColor: colors.first,
      leading: leading,
      actions: [if (refresh) const RefreshButton() else const _NoPullRefresh(), ...?actions],
      flexibleSpace: Container(
        decoration: BoxDecoration(gradient: LinearGradient(colors: [colors.first, colors.last.withValues(alpha: 0.85)])),
      ),
    );

/// The coloured header at the top of a page: icon, what the page is for,
/// and its key figures.
class PageBanner extends StatelessWidget {
  final IconData icon;
  final String text;
  final List<Color> colors;
  final List<(String value, String label)> figures;
  final EdgeInsets margin;
  const PageBanner({
    super.key,
    required this.icon,
    required this.text,
    required this.colors,
    this.figures = const [],
    this.margin = const EdgeInsets.fromLTRB(12, 10, 12, 4),
  });

  @override
  Widget build(BuildContext context) {
    final c = colors.first;
    return FadeSlideIn(
      dy: 0.08,
      child: Container(
      margin: margin,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          colors: [c.withValues(alpha: 0.14), colors.last.withValues(alpha: 0.06)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: c.withValues(alpha: 0.25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: colors),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant))),
        ]),
        if (figures.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final f in figures)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.withValues(alpha: 0.2)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  CountUpText(f.$1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: c)),
                  const SizedBox(width: 6),
                  Text(f.$2, style: const TextStyle(fontSize: 12)),
                ]),
              ),
          ]),
        ],
      ]),
      ),
    );
  }
}

/// A round coloured icon for list items.
Widget colouredIcon(IconData icon, Color color, {double size = 20}) => CircleAvatar(
      backgroundColor: color.withValues(alpha: 0.15),
      child: Icon(icon, color: color, size: size),
    );


// ---------------------------------------------------------------- Animations

/// Fades and slides a widget in, after [delay] (used for staggered lists).
class FadeSlideIn extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final double dy; // start offset as a fraction of height
  const FadeSlideIn({super.key, required this.child, this.delay = Duration.zero, this.dy = 0.15});

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);

  @override
  void initState() {
    super.initState();
    Future.delayed(widget.delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _a,
        child: SlideTransition(
          position: Tween(begin: Offset(0, widget.dy), end: Offset.zero).animate(_a),
          child: widget.child,
        ),
      );
}

/// A gently pulsing widget (e.g. the "Live" badge of a meeting).
class Pulse extends StatefulWidget {
  final Widget child;
  const Pulse({super.key, required this.child});

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScaleTransition(
        scale: Tween(begin: 0.92, end: 1.08).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
        child: widget.child,
      );
}

/// Shows a figure such as "12", "85%", "₹25.5 L" counting up from zero.
class CountUpText extends StatelessWidget {
  final String value;
  final TextStyle? style;
  const CountUpText(this.value, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    final m = RegExp(r'^(\D*?)(\d[\d,]*(?:\.\d+)?)(.*)$').firstMatch(value);
    if (m == null) return Text(value, style: style);
    final numText = m.group(2)!;
    final target = double.tryParse(numText.replaceAll(',', ''));
    if (target == null) return Text(value, style: style);
    final decimals = numText.contains('.') ? numText.split('.').last.length : 0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: target),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (_, v, __) => Text('${m.group(1)}${v.toStringAsFixed(decimals)}${m.group(3)}', style: style),
    );
  }
}

const kLogoAsset = 'assets/logo/kit_logo.png';

/// The KIT logo in a white circle, shown in the top bar of every page.
class AppLogo extends StatelessWidget {
  final double size;
  const AppLogo({super.key, this.size = 34});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.04),
        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
        child: ClipOval(child: Image.asset(kLogoAsset, fit: BoxFit.contain, semanticLabel: 'KIT logo')),
      );
}

/// A top-bar title with the KIT logo in front.
class LogoTitle extends StatelessWidget {
  final String text;
  final TextStyle style;
  const LogoTitle(this.text, {super.key, this.style = const TextStyle(fontWeight: FontWeight.w600)});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        const AppLogo(),
        const SizedBox(width: 10),
        Flexible(child: Text(text, style: style, overflow: TextOverflow.ellipsis)),
      ]);
}

// ---------------------------------------------------------------------------
// Gestures on every page:
//   swipe from the left edge  -> back one page
//   swipe up from the bottom  -> menu of every page
//   pull down at the top      -> refresh the page

/// Navigator access for gestures that sit above every page.
class AppNav {
  static final navigatorKey = GlobalKey<NavigatorState>();
  static final observer = _TopRouteObserver();

  /// Asks the home screen to open a portfolio tab: ('meet' | 'rnd' | null for Home, tab label).
  static final ValueNotifier<(String?, String?)?> open = ValueNotifier(null);

  static void openSection(String? portfolio, [String? tab]) {
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    open.value = (portfolio, tab);
  }

  static void push(Widget page) {
    navigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => page));
  }

  /// Rebuilds the page on top (same as its Refresh button).
  static final noRefresh = Expando<bool>('noRefresh');

  static Future<void> refreshTop() async {
    final nav = navigatorKey.currentState;
    final route = observer.top;
    if (route != null && noRefresh[route] == true) return; // a form: keep what was typed
    if (nav != null && route is MaterialPageRoute && !route.isFirst) {
      nav.pushReplacement(_InstantRoute<Object?>(builder: route.builder, settings: route.settings));
    } else {
      AppRefresh.bump();
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
}

class _TopRouteObserver extends NavigatorObserver {
  Route<dynamic>? top;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => top = route;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => top = previousRoute;
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => top = newRoute ?? top;
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (top == route) top = previousRoute;
  }
}

/// One entry in the swipe-up menu.
class MenuEntry {
  final String group, label;
  final IconData icon;
  final VoidCallback onTap;
  const MenuEntry(this.group, this.label, this.icon, this.onTap);
}

/// Wraps the whole app (MaterialApp.builder) with the gestures above.
/// [menu] returns the swipe-up menu, or an empty list when logged out.
class GestureShell extends StatelessWidget {
  final Widget child;
  final List<MenuEntry> Function() menu;
  const GestureShell({super.key, required this.child, required this.menu});

  void _back() => AppNav.navigatorKey.currentState?.maybePop();

  void _showMenu() {
    final ctx = AppNav.navigatorKey.currentContext;
    final items = menu();
    if (ctx == null || items.isEmpty) return;
    final groups = <String>[for (final m in items) m.group].toSet().toList();
    showModalBottomSheet(
      context: ctx,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(sheet).size.height * 0.75),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), shrinkWrap: true, children: [
            Text('Go to', style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('Tip: swipe left / right to change section, pull down to refresh, swipe from the left edge to go back.',
                style: Theme.of(sheet).textTheme.bodySmall),
            for (final g in groups) ...[
              Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 6),
                child: Text(g.toUpperCase(), style: Theme.of(sheet).textTheme.labelMedium),
              ),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in items.where((x) => x.group == g))
                  ActionChip(
                    avatar: Icon(m.icon, size: 18),
                    label: Text(m.label),
                    onPressed: () {
                      Navigator.pop(sheet);
                      m.onTap();
                    },
                  ),
              ]),
            ],
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.of(context).padding;
    return Stack(children: [
      Positioned.fill(
        child: RefreshIndicator(
          // Any list scrolled to its top and pulled down.
          notificationPredicate: (n) => n.metrics.axis == Axis.vertical && n.depth <= 6,
          onRefresh: AppNav.refreshTop,
          child: child,
        ),
      ),
      // Left edge: swipe right to go back.
      Positioned(
        left: 0,
        top: pad.top + kToolbarHeight,
        bottom: 0,
        width: 18,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 250) _back();
          },
        ),
      ),
      // Bottom edge: swipe up for the menu.
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: 18 + pad.bottom,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -250) _showMenu();
          },
        ),
      ),
    ]);
  }
}

/// Marks a form page, so pulling down does not reload it and lose typing.
class _NoPullRefresh extends StatelessWidget {
  const _NoPullRefresh();
  @override
  Widget build(BuildContext context) {
    final r = ModalRoute.of(context);
    if (r != null) AppNav.noRefresh[r] = true;
    return const SizedBox.shrink();
  }
}
