import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_lock.dart';
import '../db.dart';
import '../session.dart';
import 'history_screen.dart';
import 'id_widgets.dart';
import 'page_banner.dart';

/// Profile icon in every app bar: shows who is logged in, My attendance,
/// App users (coordinators only) and Log out.
/// Asks, then logs out.
Future<void> confirmLogout(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Log out?'),
      content: const Text('You will need your email and password to log in again.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
      ],
    ),
  );
  if (ok == true) await Session.instance.signOut();
}

/// Turns the fingerprint lock on or off (Android); explains on the web.
Future<void> toggleFingerprintLock(BuildContext context) async {
  if (kIsWeb) {
    // The website cannot use the fingerprint: point to the Android app.
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fingerprint lock needs the Android app'),
        content: const Text('You are using the web version of CoordiNet. On an Android phone, '
            'install the app with the “Download app” button, then turn on Fingerprint lock from this menu.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Close')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Get the Android app')),
        ],
      ),
    );
    if (go == true) await launchUrl(Uri.parse(kInstallLink), mode: LaunchMode.externalApplication);
    return;
  }
  final u = Session.instance.current!;
  final messenger = ScaffoldMessenger.of(context);
  final on = await AppLock.instance.isOn(u.uid);
  if (!on && !await AppLock.instance.available()) {
    messenger.showSnackBar(const SnackBar(
        content: Text('Set up a fingerprint, face or screen lock in your phone settings first.')));
    return;
  }
  final now = await AppLock.instance.setOn(u.uid, !on);
  messenger.showSnackBar(SnackBar(
      content: Text(now
          ? 'Fingerprint lock is on. CoordiNet will ask for it when it opens.'
          : on
              ? 'Fingerprint lock is off.'
              : 'Fingerprint lock was not turned on.')));
}


class AccountButton extends StatelessWidget {
  const AccountButton({super.key});

  @override
  Widget build(BuildContext context) {
    final u = Session.instance.current;
    return PopupMenuButton<String>(
      tooltip: 'Account',
      icon: CircleAvatar(
        radius: 15,
        child: Text((u?.name.isNotEmpty ?? false) ? u!.name[0].toUpperCase() : '?',
            style: const TextStyle(fontSize: 14)),
      ),
      onSelected: (v) {
        switch (v) {
          case 'history':
            Navigator.push(context,
                MaterialPageRoute(builder: (_) => HistoryScreen(facultyCode: u!.facultyCode)));
          case 'profile':
            showEditProfile(context);
          case 'reminders':
            Session.instance.setReminders(!(u?.reminders ?? true));
          case 'users':
            Navigator.push(context, MaterialPageRoute(builder: (_) => const UsersScreen()));
          case 'share':
            shareThisApp();
          case 'lock':
            toggleFingerprintLock(context);
          case 'barcode':
            () async {
              final f = await AppDb.instance.getFaculty(u!.facultyCode).catchError((Object _) => null);
              if (context.mounted) {
                showBarcodeSheet(context, name: u.name, value: f?.barcodeValue ?? u.facultyCode);
              }
            }();
          case 'logout':
            confirmLogout(context);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(u?.name ?? ''),
            subtitle: Text('${u?.email ?? ''}\n'
                '${u?.roleLabel ?? ''}'
                '${(u?.facultyCode.isNotEmpty ?? false) ? '  •  ${u!.facultyCode}' : ''}\n'
                '${kIsWeb ? 'Web version' : 'Android app'}${kBuild.isEmpty ? '' : ' • build $kBuild'}'),
          ),
        ),
        const PopupMenuDivider(),
        if (u?.facultyCode.isNotEmpty ?? false)
          const PopupMenuItem(
              value: 'history', child: ListTile(leading: Icon(Icons.history), title: Text('My attendance'))),
        const PopupMenuItem(
            value: 'profile', child: ListTile(leading: Icon(Icons.edit), title: Text('Edit my details'))),
        const PopupMenuItem(
            value: 'lock', child: ListTile(leading: Icon(Icons.fingerprint), title: Text('Fingerprint lock on/off'))),
        if (u?.facultyCode.isNotEmpty ?? false)
          const PopupMenuItem(value: 'barcode', child: ListTile(leading: Icon(Icons.qr_code), title: Text('My barcode'))),
        PopupMenuItem(
          value: 'reminders',
          child: ListTile(
            leading: Icon((u?.reminders ?? true) ? Icons.notifications_active : Icons.notifications_off),
            title: Text('Meeting reminders: ${(u?.reminders ?? true) ? 'On' : 'Off'}'),
            subtitle: const Text('Day before and 1 hour before'),
          ),
        ),
        if (u?.isAdmin ?? false)
          const PopupMenuItem(
              value: 'users', child: ListTile(leading: Icon(Icons.manage_accounts), title: Text('App users & roles'))),
        const PopupMenuItem(
            value: 'share', child: ListTile(leading: Icon(Icons.share), title: Text('Share this app'))),
        const PopupMenuItem(
            value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('Log out'))),
      ],
    );
  }
}

Future<void> showEditProfile(BuildContext context) async {
  final u = Session.instance.current;
  if (u == null) return;
  final name = TextEditingController(text: u.name);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('My details'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(u.facultyCode.isEmpty ? '—' : u.facultyCode),
          subtitle: const Text('Faculty code (only the admin can change it)'),
        ),
        ListTile(contentPadding: EdgeInsets.zero, title: Text(u.roleLabel), subtitle: const Text('Role (set by the admin)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    ),
  );
  if (ok == true && name.text.trim().isNotEmpty) {
    await Session.instance.updateMyProfile(name: name.text);
  }
}

/// Admin: set each person's role (Management, Principal, HOD, Faculty),
/// fix faculty codes, and remove accounts.
class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  String _search = '';
  String _role = 'all';

  void _err(Object e) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(authErrorText(e))));
  }

  Future<void> _editCode(AppUser u) async {
    final c = TextEditingController(text: u.facultyCode);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Faculty code of ${u.name}'),
        content: TextField(controller: c, textCapitalization: TextCapitalization.characters, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    if (v == null) return;
    try {
      await Session.instance.setCode(u, v);
    } catch (e) {
      _err(e);
    }
  }

  Future<void> _remove(AppUser u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove this account?'),
        content: Text('${u.name} (${u.email}) will lose access. Their attendance records stay. They can sign up again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Session.instance.removeUser(u);
    } catch (e) {
      _err(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = Session.instance.current;
    return Scaffold(
      appBar: colouredAppBar(title: 'App users & roles', colors: PageColors.users),
      body: StreamBuilder<List<AppUser>>(
        stream: Session.instance.allUsers(),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Could not load users: ${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final users = snap.data!;
          final codeCount = <String, int>{};
          for (final u in users) {
            if (u.facultyCode.isNotEmpty) codeCount[u.facultyCode] = (codeCount[u.facultyCode] ?? 0) + 1;
          }
          final q = _search.trim().toLowerCase();
          final shown = [
            for (final u in users)
              if ((_role == 'all' || roleName(u.role) == roleName(_role)) &&
                  (q.isEmpty ||
                      u.name.toLowerCase().contains(q) ||
                      u.email.toLowerCase().contains(q) ||
                      u.facultyCode.toLowerCase().contains(q)))
                u
          ];
          return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            PageBanner(
              icon: Icons.manage_accounts,
              colors: PageColors.users,
              text: 'Set each person\'s role. Management sees every meeting; Principal hosts meetings for HODs; '
                  'HOD hosts meetings for their department; Faculty see only their own data.',
              figures: [
                ('${users.length}', 'users'),
                ('${users.where((u) => u.role == 'hod').length}', 'HODs'),
                ('${users.where((u) => u.role == 'faculty').length}', 'faculty'),
                if (codeCount.values.any((n) => n > 1)) ('${codeCount.values.where((n) => n > 1).length}', '⚠ duplicate codes'),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search name, email, code'),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                for (final r in ['all', ...kRoles])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(r == 'all'
                          ? 'All (${users.length})'
                          : '${roleName(r)} (${users.where((u) => roleName(u.role) == roleName(r)).length})'),
                      selected: _role == r,
                      onSelected: (_) => setState(() => _role = r),
                    ),
                  ),
              ]),
            ),
            for (final u in shown)
              ListTile(
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EditUserScreen(user: u))),
                leading: CircleAvatar(child: Text(roleName(u.role).substring(0, 1))),
                title: Text(u.name.isEmpty ? u.email : u.name),
                subtitle: Text([
                  u.email,
                  if (u.facultyCode.isNotEmpty) u.facultyCode,
                  if (u.department.isNotEmpty) u.department,
                  if ((codeCount[u.facultyCode] ?? 0) > 1) '⚠ same code as another account',
                ].join('  •  ')),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  DropdownButton<String>(
                    value: kRoles.contains(u.role) ? u.role : 'admin',
                    underline: const SizedBox.shrink(),
                    items: [for (final r in kRoles) DropdownMenuItem(value: r, child: Text(roleName(r)))],
                    // You cannot change your own role (so there is always an admin).
                    onChanged: u.uid == me?.uid
                        ? null
                        : (v) async {
                            if (v == null) return;
                            try {
                              await Session.instance.setRole(u.uid, v);
                            } catch (e) {
                              _err(e);
                            }
                          },
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) => switch (v) {
                      'edit' => Navigator.push(context, MaterialPageRoute(builder: (_) => EditUserScreen(user: u))),
                      'code' => _editCode(u),
                      _ => _remove(u),
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit details')),
                      const PopupMenuItem(value: 'code', child: Text('Change faculty code')),
                      if (u.uid != me?.uid) const PopupMenuItem(value: 'remove', child: Text('Remove account')),
                    ],
                  ),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}

const kApkLink = 'https://github.com/sajupillai/RESEARCH-COORDINATOR-MEETING-ATTENDANCE/releases/latest/download/CoordiNet.apk';
const kWebLink = 'https://sajupillai.github.io/RESEARCH-COORDINATOR-MEETING-ATTENDANCE/';
/// Build number, set by the automatic build (--dart-define=BUILD=N).
const kBuild = String.fromEnvironment('BUILD');
const kInstallLink = 'https://sajupillai.github.io/RESEARCH-COORDINATOR-MEETING-ATTENDANCE/install/';

/// Sends the install links through WhatsApp, email, SMS...
Future<void> shareThisApp() => SharePlus.instance.share(ShareParams(
      subject: 'CoordiNet app',
      text: '📲 CoordiNet – meetings, attendance, minutes & funding calls\n\n'
          'Get the app (Android phone, laptop or iPhone):\n$kInstallLink\n\n'
          'Sign up with your email and your faculty code exactly as on your ID card.',
    ));

/// Admin: change a user's name, faculty code, department, phone, barcode and role.
class EditUserScreen extends StatefulWidget {
  final AppUser user;
  const EditUserScreen({super.key, required this.user});

  @override
  State<EditUserScreen> createState() => _EditUserScreenState();
}

class _EditUserScreenState extends State<EditUserScreen> {
  final _key = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.user.name);
  late final _code = TextEditingController(text: widget.user.facultyCode);
  final _phone = TextEditingController();
  final _barcode = TextEditingController();
  late String _dept = widget.user.department;
  late String _role = kRoles.contains(widget.user.role) ? widget.user.role : 'admin';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.user.facultyCode.isNotEmpty) {
      AppDb.instance.getFaculty(widget.user.facultyCode).then((f) {
        if (f == null || !mounted) return;
        setState(() {
          _phone.text = f.phone;
          _barcode.text = f.barcode;
          if (_dept.isEmpty) _dept = f.department;
          if (_name.text.trim().isEmpty) _name.text = f.name;
        });
      }).catchError((Object _) {});
    }
  }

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
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      await Session.instance.adminUpdateUser(
        widget.user,
        name: _name.text,
        facultyCode: _code.text,
        role: _role,
        department: _dept,
        phone: _phone.text,
        barcode: _barcode.text,
      );
      messenger.showSnackBar(const SnackBar(content: Text('Details saved.')));
      nav.pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(authErrorText(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = Session.instance.current;
    return Scaffold(
      appBar: colouredAppBar(refresh: false, 
        title: 'Edit user',
        colors: PageColors.users,
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: _busy ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
      body: Form(
        key: _key,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.email),
            title: Text(widget.user.email),
            subtitle: const Text('Login email (the user changes it themselves)'),
          ),
          TextFormField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Name', prefixIcon: Icon(Icons.person)),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
          ),
          TextFormField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Faculty code (unique)', prefixIcon: Icon(Icons.badge)),
          ),
          const SizedBox(height: 8),
          DepartmentField(value: _dept, allowNew: true, required: false, onChanged: (v) => setState(() => _dept = v)),
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Mobile number', prefixIcon: Icon(Icons.phone)),
          ),
          TextFormField(
            controller: _barcode,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: 'ID card barcode (if not the code)',
              prefixIcon: const Icon(Icons.qr_code_2),
              suffixIcon: IconButton(
                tooltip: 'Scan ID card',
                icon: const Icon(Icons.qr_code_scanner),
                onPressed: () async {
                  final v = await scanOneBarcode(context);
                  if (v != null) setState(() => _barcode.text = v);
                },
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.qr_code),
              label: const Text('Show / generate barcode'),
              onPressed: () {
                final v = _barcode.text.trim().isNotEmpty ? _barcode.text.trim() : _code.text.trim().toUpperCase();
                if (v.isNotEmpty) showBarcodeSheet(context, name: _name.text.trim(), value: v);
              },
            ),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _role,
            decoration: const InputDecoration(labelText: 'Role', prefixIcon: Icon(Icons.admin_panel_settings)),
            items: [for (final r in kRoles) DropdownMenuItem(value: r, child: Text(roleName(r)))],
            // You cannot change your own role (so there is always an admin).
            onChanged: widget.user.uid == me?.uid ? null : (v) => setState(() => _role = v ?? _role),
          ),
        ]),
      ),
    );
  }
}
