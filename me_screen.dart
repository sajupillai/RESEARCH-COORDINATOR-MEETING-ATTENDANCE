import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db.dart';
import '../session.dart';
import 'account_screen.dart';
import 'history_screen.dart';
import 'id_widgets.dart';
import 'page_banner.dart';
import 'photo_widgets.dart';

/// "Me": my photo (take, choose, drag in, remove), my details and settings.
class MeScreen extends StatefulWidget {
  const MeScreen({super.key});

  @override
  State<MeScreen> createState() => _MeScreenState();
}

class _MeScreenState extends State<MeScreen> {
  Uint8List? _photo;
  bool _dragging = false;
  bool _busy = false;

  String get _code => Session.instance.current?.facultyCode ?? '';

  @override
  void initState() {
    super.initState();
    AppDb.instance.photoVersion.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    AppDb.instance.photoVersion.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (_code.isEmpty) return;
    final p = await AppDb.instance.getPhoto(_code);
    if (mounted) setState(() => _photo = p);
  }

  bool _needCode() {
    if (_code.isNotEmpty) return false;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('A photo needs your faculty code. Add it in Edit my details, or ask the admin.')));
    return true;
  }

  Future<void> _run(Future<bool> Function() job) async {
    if (_needCode()) return;
    setState(() => _busy = true);
    try {
      await job();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove your photo?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    await AppDb.instance.deletePhoto(_code);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Photo removed')));
  }

  Widget _avatar(AppUser u) {
    final initials = u.name
        .split(RegExp(r'[\s.]+'))
        .where((w) => w.isNotEmpty && w.toLowerCase() != 'dr')
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    final circle = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 116,
      height: 116,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _dragging ? const Color(0xFF80CBC4) : const Color(0xFFB2DFDB),
        border: Border.all(color: _photo == null ? const Color(0xFF00695C) : Colors.white, width: 3),
        boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 8, offset: Offset(0, 2))],
        image: _photo == null ? null : DecorationImage(image: MemoryImage(_photo!), fit: BoxFit.cover),
      ),
      child: _photo != null
          ? null
          : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(initials.isEmpty ? '?' : initials,
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Color(0xFF004D40))),
              if (kIsWeb)
                const Text('Drop photo', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF004D40))),
            ]),
    );
    final withBadge = SizedBox(
      width: 120,
      height: 120,
      child: Stack(children: [
        Center(child: circle),
        if (_busy) const Center(child: CircularProgressIndicator()),
        Positioned(
          right: 0,
          bottom: 0,
          child: Material(
            color: const Color(0xFF00695C),
            shape: const CircleBorder(side: BorderSide(color: Colors.white, width: 3)),
            child: IconButton(
              tooltip: 'Take photo',
              icon: const Icon(Icons.photo_camera, color: Colors.white, size: 20),
              onPressed: () => _run(() => takeOrPickPhoto(context, _code, camera: true)),
            ),
          ),
        ),
      ]),
    );
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) async {
        setState(() => _dragging = false);
        if (_needCode() || details.files.isEmpty) return;
        final bytes = await details.files.first.readAsBytes();
        if (!mounted) return;
        await _run(() => savePhotoBytes(context, _code, bytes));
      },
      child: withBadge,
    );
  }

  Widget _row(String label, String value) => ListTile(
        dense: true,
        title: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        trailing: Text(value.isEmpty ? '-' : value, style: const TextStyle(fontSize: 14)),
      );

  @override
  Widget build(BuildContext context) {
    final u = Session.instance.current!;
    const colors = [Color(0xFF00695C), Color(0xFF26A69A)];
    return Scaffold(
      appBar: colouredAppBar(title: 'Me', colors: colors, refresh: false),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
            child: Column(children: [
              _avatar(u),
              const SizedBox(height: 10),
              Text(u.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
              const SizedBox(height: 2),
              Text(
                [u.roleLabel, if (u.department.isNotEmpty) u.department, if (u.facultyCode.isNotEmpty) u.facultyCode].join(' · '),
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _run(() => takeOrPickPhoto(context, _code, camera: true)),
                  icon: const Icon(Icons.photo_camera),
                  label: const Text('Take photo'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _run(() => takeOrPickPhoto(context, _code, camera: false)),
                  icon: const Icon(Icons.photo_library),
                  label: const Text('From gallery'),
                ),
              ]),
              if (_photo != null)
                TextButton(
                  onPressed: _busy ? null : _remove,
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFFB42318)),
                  child: const Text('Remove photo'),
                ),
              const SizedBox(height: 4),
              Text(
                '${kIsWeb ? 'Drag a photo onto the circle, or use the buttons. ' : ''}'
                'Shown on your home page, attendance lists and the faculty list; made small (about 30 KB).',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Text('MY DETAILS', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        Card(
          child: Column(children: [
            _row('Email', u.email),
            _row('Department', u.department),
            _row('Faculty code', u.facultyCode),
          ]),
        ),
        const SizedBox(height: 12),
        Text('SETTINGS', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        Card(
          child: Column(children: [
            ListTile(leading: const Icon(Icons.edit), title: const Text('Edit my details'), onTap: () => showEditProfile(context)),
            if (u.facultyCode.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('My attendance'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HistoryScreen(facultyCode: u.facultyCode))),
              ),
            if (u.facultyCode.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.qr_code),
                title: const Text('My barcode'),
                onTap: () async {
                  final f = await AppDb.instance.getFaculty(u.facultyCode).catchError((Object _) => null);
                  if (context.mounted) showBarcodeSheet(context, name: u.name, value: f?.barcodeValue ?? u.facultyCode);
                },
              ),
            ListTile(leading: const Icon(Icons.fingerprint), title: const Text('Fingerprint lock on/off'), onTap: () => toggleFingerprintLock(context)),
            ListTile(
              leading: Icon(u.reminders ? Icons.notifications_active : Icons.notifications_off),
              title: Text('Meeting reminders: ${u.reminders ? 'On' : 'Off'}'),
              onTap: () async {
                await Session.instance.setReminders(!u.reminders);
                if (mounted) setState(() {});
              },
            ),
            ListTile(leading: const Icon(Icons.share), title: const Text('Share the app'), onTap: shareThisApp),
            ListTile(
              leading: const Icon(Icons.logout, color: Color(0xFFB42318)),
              title: const Text('Log out', style: TextStyle(color: Color(0xFFB42318))),
              onTap: () => confirmLogout(context),
            ),
            ListTile(
              leading: const Icon(Icons.person_remove_outlined, color: Color(0xFFB42318)),
              title: const Text('Delete my account', style: TextStyle(color: Color(0xFFB42318))),
              subtitle: const Text('Ask for your account and personal data to be deleted'),
              onTap: () => _requestDeletion(context),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Google Play account deletion: records the request for the admin, opens an
/// email to the help desk, and signs the person out.
Future<void> _requestDeletion(BuildContext context) async {
  final u = Session.instance.current;
  if (u == null) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Delete my account?'),
      content: const Text('Your login, profile, photo, research profile and login records will be deleted within 30 days. '
          'Attendance already in meeting reports may be kept as an institute record.\n\nYou will be signed out now.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB42318)),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Request deletion'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  try {
    await FirebaseFirestore.instance.collection('deletionRequests').doc(u.uid).set({
      'uid': u.uid,
      'name': u.name,
      'email': u.email,
      'code': u.facultyCode,
      'ms': DateTime.now().millisecondsSinceEpoch,
    }).timeout(const Duration(seconds: 10));
  } catch (_) {}
  final mail = Uri(
    scheme: 'mailto',
    path: 'sajube82@gmail.com',
    query: 'subject=${Uri.encodeComponent('Delete my CoordiNet account')}'
        '&body=${Uri.encodeComponent('Please delete my CoordiNet account.\nName: ${u.name}\nEmail: ${u.email}\nFaculty code: ${u.facultyCode}')}',
  );
  try {
    await launchUrl(mail, mode: LaunchMode.externalApplication);
  } catch (_) {}
  await Session.instance.signOut();
}
