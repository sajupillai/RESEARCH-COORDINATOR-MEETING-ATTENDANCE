import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

// Login activity: one record each time someone opens the app (or logs in),
// with the time they logged out, or the last time the app was seen open.
//
//   logins/{id}   uid, name, code, role, platform, inMs, outMs (0 = not logged out), lastSeenMs

/// How often an open app says "still here".
const kHeartbeat = Duration(minutes: 5);

class LoginSession {
  final String id, uid, name, code, role, platform;
  final int inMs, outMs, lastSeenMs;
  const LoginSession({
    required this.id,
    required this.uid,
    required this.name,
    this.code = '',
    this.role = '',
    this.platform = '',
    required this.inMs,
    this.outMs = 0,
    this.lastSeenMs = 0,
  });

  DateTime get loginTime => DateTime.fromMillisecondsSinceEpoch(inMs);
  DateTime? get logoutTime => outMs == 0 ? null : DateTime.fromMillisecondsSinceEpoch(outMs);
  DateTime get lastSeen => DateTime.fromMillisecondsSinceEpoch(lastSeenMs == 0 ? inMs : lastSeenMs);

  /// Logged in and the app was seen in the last few minutes.
  bool isOnline(DateTime now) => outMs == 0 && now.difference(lastSeen) <= kHeartbeat + const Duration(minutes: 2);

  /// Time spent: until logout, or until last seen.
  Duration get length => (logoutTime ?? lastSeen).difference(loginTime);

  factory LoginSession.fromMap(String id, Map<String, dynamic> m) => LoginSession(
        id: id,
        uid: (m['uid'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        code: (m['code'] as String?) ?? '',
        role: (m['role'] as String?) ?? '',
        platform: (m['platform'] as String?) ?? '',
        inMs: (m['inMs'] as num?)?.toInt() ?? 0,
        outMs: (m['outMs'] as num?)?.toInt() ?? 0,
        lastSeenMs: (m['lastSeenMs'] as num?)?.toInt() ?? 0,
      );
}

/// "2 h 35 m", "25 m", "under 1 m"
String loginDurationText(Duration d) {
  if (d.inMinutes < 1) return 'under 1 m';
  final h = d.inHours, m = d.inMinutes % 60;
  return h == 0 ? '$m m' : (m == 0 ? '$h h' : '$h h $m m');
}

String platformName() {
  if (kIsWeb) return 'Web';
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iPhone',
    TargetPlatform.windows => 'Windows',
    TargetPlatform.macOS => 'Mac',
    _ => 'Other',
  };
}

/// Records this device's login, keeps "last seen" fresh while the app is
/// open, and writes the logout time when the user taps Log out.
class LoginTracker with WidgetsBindingObserver {
  LoginTracker._();
  static final LoginTracker instance = LoginTracker._();

  CollectionReference<Map<String, dynamic>> get _col => FirebaseFirestore.instance.collection('logins');
  DocumentReference<Map<String, dynamic>>? _doc;
  String? _uid;
  Timer? _timer;

  Future<void> start({required String uid, required String name, String code = '', String role = ''}) async {
    if (_uid == uid && _doc != null) return;
    stop();
    _uid = uid;
    final now = DateTime.now().millisecondsSinceEpoch;
    _doc = _col.doc();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(kHeartbeat, (_) => _beat());
    try {
      await _doc!.set({
        'uid': uid,
        'name': name,
        'code': code,
        'role': role,
        'platform': platformName(),
        'inMs': now,
        'outMs': 0,
        'lastSeenMs': now,
      });
    } catch (e) {
      debugPrint('Login log failed: $e');
    }
  }

  void _beat() {
    _doc?.update({'lastSeenMs': DateTime.now().millisecondsSinceEpoch}).catchError((Object _) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _beat();
      _timer?.cancel();
      _timer = Timer.periodic(kHeartbeat, (_) => _beat());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _beat();
      _timer?.cancel();
    }
  }

  /// Call just before signing out.
  Future<void> logout() async {
    final d = _doc;
    stop();
    if (d == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      await d.update({'outMs': now, 'lastSeenMs': now}).timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    if (_doc != null) WidgetsBinding.instance.removeObserver(this);
    _doc = null;
    _uid = null;
  }

  /// Sessions that started on or after [from] (admin only), newest first.
  Stream<List<LoginSession>> since(DateTime from) => _col
      .where('inMs', isGreaterThanOrEqualTo: from.millisecondsSinceEpoch)
      .snapshots()
      .map((s) => [for (final d in s.docs) LoginSession.fromMap(d.id, d.data())]..sort((a, b) => b.inMs.compareTo(a.inMs)));

  /// One person's sessions in the last [days] days, newest first.
  Future<List<LoginSession>> history(String uid, {int days = 30}) async {
    final from = DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch;
    final s = await _col.where('uid', isEqualTo: uid).get();
    return [
      for (final d in s.docs)
        if (((d.data()['inMs'] as num?)?.toInt() ?? 0) >= from) LoginSession.fromMap(d.id, d.data())
    ]..sort((a, b) => b.inMs.compareTo(a.inMs));
  }
}
