// Fingerprint / face unlock for the Android app.
//
// The password is still used to sign in the first time. After that, if the
// user turns on "Fingerprint lock", the app asks for the fingerprint, face or
// phone screen lock each time it opens, and after it has been in the
// background for more than a minute. Not used in the web version.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppLock {
  AppLock._();
  static final AppLock instance = AppLock._();

  final _auth = LocalAuthentication();

  /// Whether this phone can use a fingerprint, face or screen lock.
  Future<bool> available() async {
    if (kIsWeb) return false;
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  String _key(String uid) => 'applock_$uid';

  Future<bool> isOn(String uid) async {
    if (kIsWeb) return false;
    final p = await SharedPreferences.getInstance();
    return p.getBool(_key(uid)) ?? false;
  }

  /// Turns the lock on (after a successful check) or off. Returns the new state.
  Future<bool> setOn(String uid, bool on) async {
    final p = await SharedPreferences.getInstance();
    if (on) {
      if (!await available()) return false;
      if (!await check('Confirm to turn on fingerprint lock')) return false;
    }
    await p.setBool(_key(uid), on);
    return on;
  }

  /// Asks for the fingerprint, face or phone screen lock.
  Future<bool> check([String reason = 'Unlock CoordiNet']) async {
    try {
      return await _auth.authenticate(localizedReason: reason, persistAcrossBackgrounding: true);
    } catch (_) {
      return false;
    }
  }
}

/// Shows [child] only after the fingerprint check, when the lock is on.
class LockGate extends StatefulWidget {
  final String uid;
  final Widget child;
  const LockGate({super.key, required this.uid, required this.child});

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  bool _locked = false;
  bool _checking = false;
  DateTime? _wentAway;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLock.instance.isOn(widget.uid).then((on) {
      if (on && mounted) {
        setState(() => _locked = true);
        _unlock();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_checking) return; // the fingerprint dialog itself pauses the app
    if (state == AppLifecycleState.paused) {
      _wentAway = DateTime.now();
    } else if (state == AppLifecycleState.resumed && _wentAway != null) {
      final away = DateTime.now().difference(_wentAway!);
      _wentAway = null;
      if (away.inSeconds > 60) {
        AppLock.instance.isOn(widget.uid).then((on) {
          if (on && mounted) {
            setState(() => _locked = true);
            _unlock();
          }
        });
      }
    }
  }

  Future<void> _unlock() async {
    if (_checking) return;
    _checking = true;
    final ok = await AppLock.instance.check();
    _checking = false;
    if (ok && mounted) setState(() => _locked = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!_locked) return widget.child;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.fingerprint, size: 72, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            const Text('CoordiNet is locked', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            const Text('Use your fingerprint, face or phone screen lock to open it.', textAlign: TextAlign.center),
            const SizedBox(height: 24),
            FilledButton.icon(onPressed: _unlock, icon: const Icon(Icons.lock_open), label: const Text('Unlock')),
          ]),
        ),
      ),
    );
  }
}
