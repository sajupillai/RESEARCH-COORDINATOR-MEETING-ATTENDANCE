import 'package:flutter/material.dart';

import '../campus_photo.dart';
import '../session.dart';
import 'account_screen.dart';
import 'id_widgets.dart';
import 'page_banner.dart';

/// Email + password login, with "Create account" and "Forgot password".
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _key = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _phone = TextEditingController();
  final _barcode = TextEditingController();
  String _dept = '';
  bool _signUp = false;
  bool _busy = false;
  bool _hide = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    _code.dispose();
    _phone.dispose();
    _barcode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_key.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_signUp) {
        await Session.instance.signUp(_email.text, _password.text);
        await Session.instance.createProfile(
            name: _name.text, facultyCode: _code.text, department: _dept, phone: _phone.text, barcode: _barcode.text);
      } else {
        await Session.instance.signIn(_email.text, _password.text);
      }
    } catch (e) {
      if (mounted) setState(() => _error = authErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Type your email above, then tap "Forgot password?" again.');
      return;
    }
    try {
      await Session.instance.resetPassword(email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Password reset link sent to $email. Check your inbox.')));
    } catch (e) {
      if (mounted) setState(() => _error = authErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: CampusBackground(
        alignment: const Alignment(0, -0.3),
        child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                elevation: 8,
                color: Colors.white.withValues(alpha: 0.95),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                child: Form(
                key: _key,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.4, end: 1),
                    duration: const Duration(milliseconds: 900),
                    curve: Curves.elasticOut,
                    builder: (_, v, child) => Transform.scale(scale: v, child: Opacity(opacity: v.clamp(0, 1).toDouble(), child: child)),
                    child: const Center(child: AppLogo(size: 110)),
                  ),
                  const SizedBox(height: 8),
                  Text('CoordiNet',
                      textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Text(_signUp ? 'Create your account' : 'Log in to continue',
                      textAlign: TextAlign.center, style: TextStyle(color: scheme.outline)),
                  const SizedBox(height: 24),
                  if (_signUp) ...[
                    TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Your name', prefixIcon: Icon(Icons.person)),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Faculty code (as on your ID card)',
                        prefixIcon: Icon(Icons.badge),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    ...accountExtraFields(context,
                        dept: _dept, onDept: (d) => setState(() => _dept = d), phone: _phone, barcode: _barcode, code: _code),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.email)),
                    validator: (v) => (v == null || !v.contains('@')) ? 'Enter your email' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _password,
                    obscureText: _hide,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock),
                      suffixIcon: IconButton(
                        icon: Icon(_hide ? Icons.visibility : Icons.visibility_off),
                        onPressed: () => setState(() => _hide = !_hide),
                      ),
                    ),
                    validator: (v) => (v == null || v.length < 6) ? 'At least 6 characters' : null,
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: scheme.error)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(_signUp ? 'Create account' : 'Log in'),
                  ),
                  if (!_signUp)
                    TextButton(onPressed: _busy ? null : _forgot, child: const Text('Forgot password?')),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: shareThisApp,
                    icon: const Icon(Icons.share, size: 18),
                    label: const Text('Share this app'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _signUp = !_signUp;
                              _error = null;
                            }),
                    child: Text(_signUp ? 'Already have an account? Log in' : 'New here? Create an account'),
                  ),
                ]),
              ),
              ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Shown when someone is logged in but has no profile yet
/// (for example an account that was created in the Firebase console).
class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({super.key});

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  final _key = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _phone = TextEditingController();
  final _barcode = TextEditingController();
  String _dept = '';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _phone.dispose();
    _barcode.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Session.instance.createProfile(
          name: _name.text, facultyCode: _code.text, department: _dept, phone: _phone.text, barcode: _barcode.text);
    } catch (e) {
      if (mounted) setState(() => _error = authErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const LogoTitle('Your details'),
        actions: [
          TextButton(onPressed: () => Session.instance.signOut(), child: const Text('Log out')),
        ],
      ),
      body: Form(
        key: _key,
        child: ListView(padding: const EdgeInsets.all(24), children: [
          const Text('Tell us who you are so your attendance can be matched to your ID card.'),
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Your name'),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
          ),
          TextFormField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Faculty code (as on your ID card)'),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
          ),
          ...accountExtraFields(context,
              dept: _dept, onDept: (d) => setState(() => _dept = d), phone: _phone, barcode: _barcode, code: _code),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 20),
          FilledButton(onPressed: _busy ? null : _save, child: const Text('Continue')),
        ]),
      ),
    );
  }
}

/// Shown when Firebase could not start; says exactly why.
class FirebaseSetupNeededScreen extends StatelessWidget {
  final String problem;
  const FirebaseSetupNeededScreen({super.key, required this.problem});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_off, size: 56),
                  const SizedBox(height: 12),
                  const Text('Firebase is not set up yet',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  SelectableText('Reason: $problem', textAlign: TextAlign.center,
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  const SizedBox(height: 12),
                  const Text(
                    'If the reason says the file was not found, this APK is an older build. '
                    'Download the newest "CoordiNet-APK-build-…" from the Actions tab on GitHub.',
                    textAlign: TextAlign.center,
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Department, phone and ID-card barcode fields shown when creating an account.
List<Widget> accountExtraFields(
  BuildContext context, {
  required String dept,
  required ValueChanged<String> onDept,
  required TextEditingController phone,
  required TextEditingController barcode,
  required TextEditingController code,
}) =>
    [
      const SizedBox(height: 12),
      DepartmentField(value: dept, onChanged: onDept),
      const SizedBox(height: 12),
      TextFormField(
        controller: phone,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(labelText: 'Mobile number (optional)', prefixIcon: Icon(Icons.phone)),
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: barcode,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: 'ID card barcode (optional)',
          helperText: 'Leave empty if the barcode on your ID card is your faculty code',
          prefixIcon: const Icon(Icons.qr_code_2),
          suffixIcon: IconButton(
            tooltip: 'Scan ID card',
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () async {
              final v = await scanOneBarcode(context);
              if (v != null) barcode.text = v;
            },
          ),
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: const Icon(Icons.qr_code),
          label: const Text('No ID card? Preview the barcode the app will make for you'),
          onPressed: () {
            final v = barcode.text.trim().isNotEmpty ? barcode.text.trim() : code.text.trim().toUpperCase();
            if (v.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter your faculty code first.')));
              return;
            }
            showBarcodeSheet(context, name: 'Your barcode', value: v);
          },
        ),
      ),
    ];
