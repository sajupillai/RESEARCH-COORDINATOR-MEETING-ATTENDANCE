import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../session.dart';
import 'history_screen.dart';

/// Profile icon in every app bar: shows who is logged in, My attendance,
/// App users (coordinators only) and Log out.
class AccountButton extends StatelessWidget {
  const AccountButton({super.key});

  Future<void> _logout(BuildContext context) async {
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
          case 'logout':
            _logout(context);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(u?.name ?? ''),
            subtitle: Text('${u?.email ?? ''}\n'
                '${u?.isCoordinator == true ? 'Coordinator' : 'Faculty'}'
                '${(u?.facultyCode.isNotEmpty ?? false) ? '  •  ${u!.facultyCode}' : ''}'),
          ),
        ),
        const PopupMenuDivider(),
        if (u?.facultyCode.isNotEmpty ?? false)
          const PopupMenuItem(
              value: 'history', child: ListTile(leading: Icon(Icons.history), title: Text('My attendance'))),
        const PopupMenuItem(
            value: 'profile', child: ListTile(leading: Icon(Icons.edit), title: Text('Edit my details'))),
        PopupMenuItem(
          value: 'reminders',
          child: ListTile(
            leading: Icon((u?.reminders ?? true) ? Icons.notifications_active : Icons.notifications_off),
            title: Text('Meeting reminders: ${(u?.reminders ?? true) ? 'On' : 'Off'}'),
            subtitle: const Text('Day before and 1 hour before'),
          ),
        ),
        if (u?.isCoordinator ?? false)
          const PopupMenuItem(
              value: 'users', child: ListTile(leading: Icon(Icons.manage_accounts), title: Text('App users'))),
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
  final code = TextEditingController(text: u.facultyCode);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('My details'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
        TextField(
          controller: code,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Faculty code (as on your ID card)'),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    ),
  );
  if (ok == true && name.text.trim().isNotEmpty) {
    await Session.instance.updateMyProfile(name: name.text, facultyCode: code.text);
  }
}

/// Coordinators choose who else may scan and edit (Coordinator)
/// and who can only view (Faculty).
class UsersScreen extends StatelessWidget {
  const UsersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final me = Session.instance.current;
    return Scaffold(
      appBar: AppBar(title: const Text('App users')),
      body: StreamBuilder<List<AppUser>>(
        stream: Session.instance.allUsers(),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Could not load users: ${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final users = snap.data!;
          return ListView(children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Coordinators can scan ID cards and edit meetings and the faculty list. '
                  'Faculty can see everyone\'s presence and absence, and their own history.'),
            ),
            for (final u in users)
              SwitchListTile(
                title: Text(u.name.isEmpty ? u.email : u.name),
                subtitle: Text('${u.email}${u.facultyCode.isNotEmpty ? '  •  ${u.facultyCode}' : ''}'),
                secondary: Icon(u.isCoordinator ? Icons.verified_user : Icons.person),
                value: u.isCoordinator,
                // You cannot remove your own coordinator access (so there is always one).
                onChanged: u.uid == me?.uid
                    ? null
                    : (v) async {
                        try {
                          await Session.instance.setRole(u.uid, v ? 'coordinator' : 'faculty');
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(content: Text(authErrorText(e))));
                          }
                        }
                      },
              ),
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Switch on = Coordinator', textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey)),
            ),
          ]);
        },
      ),
    );
  }
}

const kApkLink = 'https://github.com/sajupillai/RESEARCH-COORDINATOR-MEETING-ATTENDANCE/releases/latest/download/CoordiNet.apk';
const kWebLink = 'https://sajupillai.github.io/RESEARCH-COORDINATOR-MEETING-ATTENDANCE/';

/// Sends the install links through WhatsApp, email, SMS...
Future<void> shareThisApp() => SharePlus.instance.share(ShareParams(
      subject: 'CoordiNet app',
      text: '📲 CoordiNet – research meetings, attendance & funding calls\n\n'
          'Android phone (install):\n$kApkLink\n\n'
          'Open the link → tap the downloaded file → Install (allow "Install unknown apps" if asked) → Create an account.\n\n'
          'iPhone / laptop (no install):\n$kWebLink',
    ));
