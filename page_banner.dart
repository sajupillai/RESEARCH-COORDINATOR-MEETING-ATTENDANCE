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
      actions: [if (refresh) const RefreshButton(), ...?actions],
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
