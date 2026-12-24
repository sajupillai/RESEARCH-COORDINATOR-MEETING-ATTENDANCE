import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import 'db.dart' show docIdForCode, Faculty;
import 'login_log.dart';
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
  final String role; // admin | management | principal | hod | faculty  ('coordinator' = old name of admin)
  final bool reminders; // meeting reminder notifications on this user's phones
  final int noticesSeenMs; // when this user last opened the notifications list
  final String department;

  const AppUser({
    required this.uid,
    required this.email,
    required this.name,
    required this.facultyCode,
    required this.role,
    this.reminders = true,
    this.noticesSeenMs = 0,
    this.department = '',
  });

  /// Admin: sets roles, manages the faculty list and funding calls.
  bool get isAdmin => role == 'admin' || role == 'coordinator';
  bool get isCoordinator => isAdmin; // old name, kept for the existing screens
  bool get isManagement => role == 'management';
  bool get isPrincipal => role == 'principal';
  bool get isHod => role == 'hod';

  /// Can see every meeting (view only unless they are the host).
  bool get canViewAll => isAdmin || isManagement;

  /// Can create meetings.
  bool get canHost => isAdmin || isManagement || isPrincipal || isHod;

  String get roleLabel => roleName(role);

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
      department: (m['department'] as String?) ?? '',
    );
  }
}

const kRoles = ['admin', 'management', 'principal', 'hod', 'faculty'];

String roleName(String role) => switch (role) {
      'admin' || 'coordinator' => 'Admin',
      'management' => 'Management',
      'principal' => 'Principal',
      'hod' => 'HOD',
      _ => 'Faculty',
    };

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
    await LoginTracker.instance.logout();
    current = null;
    await _auth.signOut();
  }

  CollectionReference<Map<String, dynamic>> get _codes => _fs.collection('codes');

  /// Creates the profile for the logged-in account. The very first account in
  /// a new Firebase project becomes the admin; everyone after that starts as
  /// faculty (the admin sets roles in "App users").
  /// Each faculty code can belong to one account only (codes/{code}), so nobody
  /// can use someone else's code to see their meetings.
  /// Also adds the person to the faculty list under their department (if
  /// they are not there yet), so they can be invited and scanned at once.
  Future<void> createProfile({
    required String name,
    required String facultyCode,
    String department = '',
    String phone = '',
    String barcode = '',
  }) async {
    final u = _auth.currentUser!;
    final code = normalizeCode(facultyCode);
    final dept = department.trim();
    final cfg = _fs.collection('config').doc('app');
    final claim = _codes.doc(docIdForCode(code));
    final fac = _fs.collection('faculty').doc(docIdForCode(code));
    await _fs.runTransaction((tx) async {
      final c = await tx.get(cfg);
      final first = !c.exists;
      DocumentSnapshot<Map<String, dynamic>>? existing;
      if (code.isNotEmpty) {
        final cl = await tx.get(claim);
        if (cl.exists && cl.data()?['uid'] != u.uid) {
          throw const CodeTakenException();
        }
        existing = await tx.get(fac);
        tx.set(claim, {'uid': u.uid, 'code': code});
      }
      tx.set(users.doc(u.uid), {
        'email': u.email ?? '',
        'name': name.trim(),
        'facultyCode': code,
        'codeId': code.isEmpty ? '' : docIdForCode(code),
        'department': dept,
        'role': first ? 'admin' : 'faculty',
        'createdMs': DateTime.now().millisecondsSinceEpoch,
      });
      if (first) tx.set(cfg, {'firstCoordinator': u.uid});
      if (code.isNotEmpty && existing != null) {
        if (!existing.exists) {
          tx.set(fac, Faculty(
            code: code,
            name: name.trim(),
            department: dept,
            phone: phone.trim(),
            barcode: normalizeCode(barcode) == code ? '' : normalizeCode(barcode),
          ).toMap());
        } else if (((existing.data()?['department'] as String?) ?? '').isEmpty && dept.isNotEmpty) {
          tx.update(fac, {'department': dept});
        }
      }
    });
  }

  /// Admin: change any user's details. Updates the profile, the code lock
  /// and the faculty list record together.
  Future<void> adminUpdateUser(
    AppUser u, {
    required String name,
    required String facultyCode,
    required String role,
    required String department,
    required String phone,
    required String barcode,
  }) async {
    final code = normalizeCode(facultyCode);
    if (code != u.facultyCode) {
      if (code.isNotEmpty) {
        final cl = await _codes.doc(docIdForCode(code)).get();
        if (cl.exists && cl.data()?['uid'] != u.uid) throw const CodeTakenException();
      }
      await setCode(u, code);
    }
    final batch = _fs.batch()
      ..update(users.doc(u.uid), {'name': name.trim(), 'role': role, 'department': department.trim()});
    if (code.isNotEmpty) {
      batch.set(
        _fs.collection('faculty').doc(docIdForCode(code)),
        Faculty(
          code: code,
          name: name.trim(),
          department: department.trim(),
          phone: phone.trim(),
          barcode: normalizeCode(barcode) == code ? '' : normalizeCode(barcode),
        ).toMap(),
      );
    }
    await batch.commit();
  }

  /// Accounts made before codes were locked: claim the code now if it is free.
  Future<void> claimMyCode() async {
    final u = current;
    if (u == null || u.facultyCode.isEmpty) return;
    final claim = _codes.doc(docIdForCode(u.facultyCode));
    try {
      final cl = await claim.get();
      if (!cl.exists) await claim.set({'uid': u.uid, 'code': u.facultyCode});
      // Older accounts: store the code's id too (the rules use it to find the department).
      final me = await users.doc(u.uid).get();
      if (me.data()?['codeId'] == null) await users.doc(u.uid).update({'codeId': docIdForCode(u.facultyCode)});
      // Accounts made before sign-up added people to the faculty list.
      final fac = _fs.collection('faculty').doc(docIdForCode(u.facultyCode));
      if (!(await fac.get()).exists) {
        await fac.set(Faculty(code: u.facultyCode, name: u.name, department: u.department).toMap());
      }
    } catch (_) {
      // Offline, or already claimed by someone else (the admin sees duplicates in App users).
    }
  }

  /// Everyone can change their name. The faculty code is fixed once set;
  /// only the admin can change it (App users).
  Future<void> updateMyProfile({required String name}) => users.doc(current!.uid).update({'name': name.trim()});

  /// Admin: change someone's faculty code (moves the code lock too).
  Future<void> setCode(AppUser u, String newCode) async {
    final code = normalizeCode(newCode);
    final batch = _fs.batch();
    if (u.facultyCode.isNotEmpty) batch.delete(_codes.doc(docIdForCode(u.facultyCode)));
    if (code.isNotEmpty) batch.set(_codes.doc(docIdForCode(code)), {'uid': u.uid, 'code': code});
    batch.update(users.doc(u.uid), {'facultyCode': code, 'codeId': code.isEmpty ? '' : docIdForCode(code)});
    await batch.commit();
  }

  /// Admin: delete a user's profile (they can sign up again).
  Future<void> removeUser(AppUser u) async {
    final batch = _fs.batch();
    if (u.facultyCode.isNotEmpty) {
      final cl = await _codes.doc(docIdForCode(u.facultyCode)).get();
      if (cl.data()?['uid'] == u.uid) batch.delete(cl.reference);
    }
    batch.delete(users.doc(u.uid));
    await batch.commit();
  }

  Future<void> markNoticesSeen() =>
      users.doc(current!.uid).update({'noticesSeenMs': DateTime.now().millisecondsSinceEpoch});

  Future<void> setReminders(bool on) => users.doc(current!.uid).update({'reminders': on});

  Future<void> setRole(String uid, String role) => users.doc(uid).update({'role': role});
}

class CodeTakenException implements Exception {
  const CodeTakenException();
  @override
  String toString() => 'This faculty code is already used by another account. Check the code, or ask the admin.';
}

/// Plain-language message for Firebase login errors.
String authErrorText(Object e) {
  if (e is CodeTakenException) return e.toString();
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
