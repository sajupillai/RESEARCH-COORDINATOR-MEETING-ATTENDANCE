import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../session.dart';

/// "Host now" card on a meeting: change host (host or admin), take over
/// (the other person in a one-to-one, if allowed) and the host history.
class HostCard extends StatelessWidget {
  final Meeting meeting;
  final Map<String, Faculty> faculty;
  const HostCard({super.key, required this.meeting, this.faculty = const {}});

  @override
  Widget build(BuildContext context) {
    final m = meeting;
    final me = Session.instance.current;
    if (me == null || m.id == null) return const SizedBox.shrink();
    final iAmHost = m.hostUid == me.uid;
    final canChange = iAmHost || me.isAdmin;
    final canTakeOver = !iAmHost &&
        m.isOneToOne &&
        m.allowTakeover &&
        me.facultyCode.isNotEmpty &&
        m.invitees.contains(me.facultyCode);
    final fmt = DateFormat('d MMM, h:mm a');
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.manage_accounts, color: Colors.teal),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Host now', style: Theme.of(context).textTheme.labelMedium),
                Text(iAmHost ? '${m.hostName} (you)' : (m.hostName.isEmpty ? '—' : m.hostName),
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              ]),
            ),
            if (canChange)
              OutlinedButton.icon(
                onPressed: () => _change(context),
                icon: const Icon(Icons.swap_horiz, size: 18),
                label: const Text('Change host'),
              )
            else if (canTakeOver)
              FilledButton.icon(
                onPressed: () => _takeOver(context),
                icon: const Icon(Icons.how_to_reg, size: 18),
                label: const Text('Take over'),
              ),
          ]),
          if (m.hostHistory.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Host history', style: Theme.of(context).textTheme.labelMedium),
            for (final h in m.hostHistory)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${fmt.format(h.time)}: ${h.fromName} → ${h.toName}'
                  '${h.byName.isNotEmpty && h.byName != h.fromName ? ' (by ${h.byName})' : ''}'
                  '${h.reason.isNotEmpty ? ' · ${h.reason}' : ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ]),
      ),
    );
  }

  String _name(String code) => faculty[code]?.name ?? code;

  Future<void> _change(BuildContext context) async {
    final me = Session.instance.current!;
    final people = [
      for (final c in meeting.invitees)
        if (c != me.facultyCode || meeting.hostUid != me.uid) c
    ]..sort((a, b) => _name(a).toLowerCase().compareTo(_name(b).toLowerCase()));
    if (people.isEmpty) {
      _say(context, 'No one else is invited to this meeting.');
      return;
    }
    final picked = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ChangeHostSheet(people: people, nameOf: _name, departmentOf: (c) => faculty[c]?.department ?? ''),
    );
    if (picked == null || !context.mounted) return;
    final (code, reason) = picked;
    await _run(context, code, _name(code), reason, me.name);
  }

  Future<void> _takeOver(BuildContext context) async {
    final me = Session.instance.current!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Take over as host?'),
        content: Text('You will run "${meeting.title}". ${meeting.hostName} stays in the meeting.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Take over')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _run(context, me.facultyCode, me.name, 'Took over', me.name);
  }

  Future<void> _run(BuildContext context, String code, String name, String reason, String byName) async {
    try {
      await AppDb.instance.changeHost(meeting, newCode: code, newName: name, byName: byName, reason: reason);
      if (context.mounted) _say(context, '$name is now the host.');
    } catch (e) {
      if (context.mounted) _say(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _say(BuildContext context, String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
}

class _ChangeHostSheet extends StatefulWidget {
  final List<String> people;
  final String Function(String) nameOf;
  final String Function(String) departmentOf;
  const _ChangeHostSheet({required this.people, required this.nameOf, required this.departmentOf});

  @override
  State<_ChangeHostSheet> createState() => _ChangeHostSheetState();
}

class _ChangeHostSheetState extends State<_ChangeHostSheet> {
  final _search = TextEditingController();
  final _reason = TextEditingController();
  String? _picked;

  @override
  void dispose() {
    _search.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final list = [
      for (final c in widget.people)
        if (q.isEmpty || widget.nameOf(c).toLowerCase().contains(q) || c.toLowerCase().contains(q)) c
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Change host', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        const Text('Choose who runs this meeting from now. The old host stays as a member.'),
        const SizedBox(height: 10),
        if (widget.people.length > 6)
          TextField(
            controller: _search,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search invited members'),
            onChanged: (_) => setState(() {}),
          ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.4),
          child: ListView(shrinkWrap: true, children: [
            for (final c in list)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(_picked == c ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: _picked == c ? Colors.teal : null),
                title: Text(widget.nameOf(c)),
                subtitle: Text([c, widget.departmentOf(c)].where((x) => x.isNotEmpty).join(' · ')),
                selected: _picked == c,
                onTap: () => setState(() => _picked = c),
              ),
          ]),
        ),
        TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Reason (optional)')),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: FilledButton(
              onPressed: _picked == null ? null : () => Navigator.pop(context, (_picked!, _reason.text)),
              child: Text(_picked == null ? 'Choose a person' : 'Make ${widget.nameOf(_picked!)} host',
                  overflow: TextOverflow.ellipsis),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Text('The new host is notified. The change is kept in the host history.',
            style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }
}
