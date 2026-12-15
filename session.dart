import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import 'qr_parser.dart';

const kAndroidPackage = 'edu.college.rc.faculty_attendance';
const kFirebaseConfigAsset = 'assets/firebase/google-services.json';

/// Reads the google-services.json that the build copies into the app and
/// turns it into FirebaseOptions. Returns null if it is missing.
Future<FirebaseOptions?> loadFirebaseOptions() async {
  try {
    final json = jsonDecode(await rootBundle.loadString(kFirebaseConfigAsset)) as Map<String, dynamic>;
    final project = json['project_info'] as Map<String, dynamic>;
    final clients = (json['client'] as List).cast<Map<String, dynamic>>();
    final client = clients.firstWhere(
      (c) => (c['client_info']?['android_client_info']?['package_name']) == kAndroidPackage,
      orElse: () => clients.first,
    );
    return FirebaseOptions(
      apiKey: (client['api_key'] as List).first['current_key'] as String,
      appId: client['client_info']['mobilesdk_app_id'] as String,
      messagingSenderId: project['project_number'] as String,
      projectId: project['project_id'] as String,
      storageBucket: project['storage_bucket'] as String?,
      // Needed for login in the browser (web version).
      authDomain: kIsWeb ? '${project['project_id']}.firebaseapp.com' : null,
    );
  } catch (_) {
    return null;
  }
}

class AppUser {
  final String uid;
  final String email;
  final String name;
  final String facultyCode;
  final String role; // coordinator | faculty
  final bool reminders; // meeting reminder notifications on this user's phones
  final int noticesSeenMs; // when this user last opened the notifications list

  const AppUser({
    required this.uid,
    required this.email,
    required this.name,
    required this.facultyCode,
    required this.role,
    this.reminders = true,
    this.noticesSeenMs = 0,
  });

  bool get isCoordinator => role == 'coordinator';

  factory AppUser.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? const {};
    return AppUser(
      uid: d.id,
      email: (m['email'] as String?) ?? '',
      name: (m['name'] as String?) ?? '',
      facultyCode: (m['facultyCode'] as String?) ?? '',
      role: (m['role'] as String?) ?? 'faculty',
      reminders: (m['reminders'] as bool?) ?? true,
      noticesSeenMs: (m['noticesSeenMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Login, logout and user roles.
class Session {
  Session._();
  static final Session instance = Session._();

  /// The logged-in user's profile. Set by the AuthGate in main.dart.
  AppUser? current;

  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _fs => FirebaseFirestore.instance;
  CollectionReference<Map<String, dynamic>> get users => _fs.collection('users');

  Stream<User?> authChanges() => _auth.authStateChanges();

  Stream<AppUser?> profileStream(String uid) =>
      users.doc(uid).snapshots().map((d) => d.exists ? AppUser.fromDoc(d) : null);

  Stream<List<AppUser>> allUsers() => users.snapshots().map((s) =>
      s.docs.map(AppUser.fromDoc).toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));

  Future<void> signIn(String email, String password) =>
      _auth.signInWithEmailAndPassword(email: email.trim(), password: password);

  Future<void> signUp(String email, String password) =>
      _auth.createUserWithEmailAndPassword(email: email.trim(), password: password);

  Future<void> resetPassword(String email) => _auth.sendPasswordResetEmail(email: email.trim());

  Future<void> signOut() async {
    current = null;
    await _auth.signOut();
  }

  /// Creates the profile for the logged-in account. The very first account in
  /// a new Firebase project becomes the coordinator; everyone after that
  /// starts as faculty (a coordinator can promote them in "App users").
  Future<void> createProfile({required String name, required String facultyCode}) async {
    final u = _auth.currentUser!;
    final cfg = _fs.collection('config').doc('app');
    await _fs.runTransaction((tx) async {
      final c = await tx.get(cfg);
      final first = !c.exists;
      tx.set(users.doc(u.uid), {
        'email': u.email ?? '',
        'name': name.trim(),
        'facultyCode': normalizeCode(facultyCode),
        'role': first ? 'coordinator' : 'faculty',
        'createdMs': DateTime.now().millisecondsSinceEpoch,
      });
      if (first) tx.set(cfg, {'firstCoordinator': u.uid});
    });
  }

  Future<void> updateMyProfile({required String name, required String facultyCode}) =>
      users.doc(current!.uid).update({'name': name.trim(), 'facultyCode': normalizeCode(facultyCode)});

  Future<void> markNoticesSeen() =>
      users.doc(current!.uid).update({'noticesSeenMs': DateTime.now().millisecondsSinceEpoch});

  Future<void> setReminders(bool on) => users.doc(current!.uid).update({'reminders': on});

  Future<void> setRole(String uid, String role) => users.doc(uid).update({'role': role});
}

/// Plain-language message for Firebase login errors.
String authErrorText(Object e) {
  if (e is FirebaseAuthException) {
    return switch (e.code) {
      'invalid-email' => 'That email address is not valid.',
      'user-not-found' || 'wrong-password' || 'invalid-credential' => 'Wrong email or password.',
      'email-already-in-use' => 'An account with this email already exists. Log in instead.',
      'weak-password' => 'Password must be at least 6 characters.',
      'network-request-failed' => 'No internet connection.',
      'too-many-requests' => 'Too many attempts. Wait a minute and try again.',
      'operation-not-allowed' => 'Email/password login is not turned on in the Firebase console.',
      _ => e.message ?? e.code,
    };
  }
  if (e is FirebaseException) return e.message ?? e.code;
  return e.toString();
}
