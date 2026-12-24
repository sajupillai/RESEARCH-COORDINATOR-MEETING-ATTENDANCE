import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db.dart';
import '../session.dart';
import 'account_screen.dart';
import 'funding_import.dart';
import 'notifications_screen.dart';
import 'page_banner.dart';

/// Funding calls with deadlines. Coordinators add them; everyone sees them,
/// can mark "I'm applying", and gets deadline reminders.
class FundingTab extends StatefulWidget {
  const FundingTab({super.key});

  @override
  State<FundingTab> createState() => _FundingTabState();
}

class _FundingTabState extends State<FundingTab> {
  late final Stream<List<FundingCall>> _stream = AppDb.instance.fundingCallsStream();
  String _filter = 'Upcoming'; // Upcoming | Always open | Applying | Closed
  String _search = '';

  bool get _canEdit => Session.instance.current?.isCoordinator ?? false;

  @override
  Widget build(BuildContext context) {
    final uid = Session.instance.current?.uid ?? '';
    return Scaffold(
      appBar: colouredAppBar(
        title: 'Funding calls',
        colors: PageColors.funding,
        actions: [
          if (_canEdit)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (v) {
                if (v == 'import') importFundingCalls(context);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'import',
                  child: ListTile(leading: Icon(Icons.upload_file), title: Text('Import from Excel')),
                ),
              ],
            ),
          const NotificationBell(),
          const AccountButton(),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: _canEdit
          ? FloatingActionButton.extended(
              onPressed: () => showFundingCallForm(context),
              icon: const Icon(Icons.add),
              label: const Text('Add call'),
            )
          : null,
      body: StreamBuilder<List<FundingCall>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Could not load funding calls.\n${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final all = snap.data!;
          final q = _search.trim().toLowerCase();
          bool match(FundingCall c) =>
              q.isEmpty ||
              c.title.toLowerCase().contains(q) ||
              c.agency.toLowerCase().contains(q) ||
              c.notes.toLowerCase().contains(q);
          final upcoming = all.where((c) => c.isOpen && !c.alwaysOpen).toList();
          final always = all.where((c) => c.alwaysOpen).toList();
          final closed = all.where((c) => !c.isOpen).toList().reversed.toList(); // most recent first
          final applying = all.where((c) => c.isOpen && c.applying.containsKey(uid)).toList();
          final List<FundingCall> base = switch (_filter) {
            'Always open' => always,
            'Applying' => applying,
            'Closed' => closed,
            _ => upcoming,
          };
          final shown = base.where(match).toList();

          final soon = upcoming.where((c) => (c.daysLeft ?? 99) <= 7).length;
          return Column(children: [
            PageBanner(
              icon: Icons.campaign,
              colors: PageColors.funding,
              text: 'Research grant calls from ANRF, DST, AICTE and others. Mark "I\'m applying" to get deadline reminders.',
              figures: [
                ('${upcoming.length}', 'open with deadline'),
                ('$soon', 'closing in 7 days'),
                ('${always.length}', 'always open'),
                ('${applying.length}', 'I\'m applying'),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search agency, scheme or notes',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                for (final (label, n) in [
                  ('Upcoming', upcoming.length),
                  ('Always open', always.length),
                  ('Applying', applying.length),
                  ('Closed', closed.length),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(label == 'Applying' ? 'I\'m applying ($n)' : '$label ($n)'),
                      selected: _filter == label,
                      onSelected: (_) => setState(() => _filter = label),
                    ),
                  ),
              ]),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          all.isEmpty
                              ? (_canEdit
                                  ? 'No funding calls yet.\nTap "Add call", or ⋮ → Import from Excel to add many at once.'
                                  : 'No funding calls yet.\nCalls added by the coordinator appear here, with deadline reminders.')
                              : 'Nothing here.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
                      itemCount: shown.length,
                      itemBuilder: (_, i) => _CallCard(call: shown[i], uid: uid),
                    ),
            ),
          ]);
        },
      ),
    );
  }
}

Color deadlineColor(FundingCall c) {
  if (c.alwaysOpen) return Colors.blue;
  if (!c.isOpen) return Colors.grey;
  final d = c.daysLeft!;
  if (d <= 3) return Colors.red;
  if (d <= 7) return Colors.orange;
  return Colors.green;
}

String deadlineText(FundingCall c) {
  if (c.alwaysOpen) return c.deadlineNote.isNotEmpty && c.deadlineNote.length <= 24 ? c.deadlineNote : 'Always open';
  if (!c.isOpen) return 'Closed';
  final d = c.daysLeft!;
  if (d <= 0) return 'Today';
  if (d == 1) return 'Tomorrow';
  return '$d days left';
}

class _CallCard extends StatelessWidget {
  final FundingCall call;
  final String uid;
  const _CallCard({required this.call, required this.uid});

  @override
  Widget build(BuildContext context) {
    final c = call;
    final color = deadlineColor(c);
    final mine = c.applying.containsKey(uid);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FundingCallScreen(callId: c.id!))),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 64,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
              child: c.deadline == null
                  ? Column(children: [
                      Icon(Icons.all_inclusive, color: color, size: 26),
                      Text('Open', style: TextStyle(color: color)),
                    ])
                  : Column(children: [
                      Text(DateFormat('d').format(c.deadline!),
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
                      Text(DateFormat(c.deadline!.year == DateTime.now().year ? 'MMM' : 'MMM yy').format(c.deadline!),
                          style: TextStyle(color: color)),
                    ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (c.agency.isNotEmpty)
                  Text(c.agency,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.primary)),
                Text(c.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                if (c.amount.isNotEmpty) Text(c.amount, style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(c.alwaysOpen ? Icons.all_inclusive : Icons.hourglass_bottom, size: 16, color: color),
                    label: Text(deadlineText(c), style: TextStyle(color: color, fontWeight: FontWeight.w600)),
                    side: BorderSide(color: color.withValues(alpha: 0.4)),
                  ),
                  if (c.applying.isNotEmpty)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.people, size: 16),
                      label: Text('${c.applying.length} applying'),
                    ),
                  if (mine)
                    const Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(Icons.check, size: 16, color: Colors.green),
                      label: Text('You'),
                    ),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One funding call: details, link, notes, "I'm applying", who is applying,
/// share, and (coordinators) edit/delete.
class FundingCallScreen extends StatelessWidget {
  final String callId;
  const FundingCallScreen({super.key, required this.callId});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<FundingCall>>(
      stream: AppDb.instance.fundingCallsStream(),
      builder: (context, snap) {
        if (!snap.hasData) return const Scaffold(body: Center(child: CircularProgressIndicator()));
        final list = snap.data!.where((c) => c.id == callId).toList();
        if (list.isEmpty) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('This funding call was deleted.')));
        }
        return _CallDetail(call: list.first);
      },
    );
  }
}

class _CallDetail extends StatelessWidget {
  final FundingCall call;
  const _CallDetail({required this.call});

  Future<void> _share() async {
    final c = call;
    final text = [
      '📢 Funding call${c.agency.isEmpty ? '' : ' – ${c.agency}'}',
      c.title,
      if (c.amount.isNotEmpty) 'Support: ${c.amount}',
      c.deadline == null
          ? 'Deadline: ${c.deadlineNote.isEmpty ? 'Open throughout the year' : c.deadlineNote}'
          : 'Deadline: ${DateFormat('EEE d MMM yyyy, h:mm a').format(c.deadline!)}',
      if (c.notes.isNotEmpty) '\n${c.notes}',
      if (c.link.isNotEmpty) '\n${c.link}',
    ].join('\n');
    await SharePlus.instance.share(ShareParams(text: text));
  }

  Future<void> _open(BuildContext context) async {
    final uri = Uri.tryParse(call.link.startsWith('http') ? call.link : 'https://${call.link}');
    final ok = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((Object _) => false);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open the link.')));
    }
  }

  Future<void> _delete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this funding call?'),
        content: Text('"${call.title}" will be removed for everyone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    Navigator.pop(context);
    await AppDb.instance.deleteFundingCall(call.id!);
  }

  @override
  Widget build(BuildContext context) {
    final c = call;
    final u = Session.instance.current;
    final mine = u != null && c.applying.containsKey(u.uid);
    final canEdit = u?.isCoordinator ?? false;
    final color = deadlineColor(c);
    final applicants = c.applying.values.toList()..sort((a, b) => a.since.compareTo(b.since));

    return Scaffold(
      appBar: AppBar(
        title: LogoTitle(c.agency.isEmpty ? 'Funding call' : c.agency),
        actions: [
          IconButton(onPressed: _share, icon: const Icon(Icons.share), tooltip: 'Share'),
          if (canEdit)
            PopupMenuButton<String>(
              onSelected: (v) => v == 'edit' ? showFundingCallForm(context, existing: c) : _delete(context),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(c.title, style: Theme.of(context).textTheme.headlineSmall),
        if (c.amount.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(c.amount, style: Theme.of(context).textTheme.titleMedium),
        ],
        const SizedBox(height: 12),
        Card(
          color: color.withValues(alpha: 0.10),
          child: ListTile(
            leading: Icon(c.alwaysOpen ? Icons.all_inclusive : Icons.event_busy, color: color),
            title: Text(c.deadline == null
                ? 'No fixed deadline'
                : 'Deadline: ${DateFormat('EEE d MMM yyyy, h:mm a').format(c.deadline!)}'),
            subtitle: Text(
                c.alwaysOpen
                    ? (c.deadlineNote.isEmpty ? 'Open throughout the year' : c.deadlineNote)
                    : deadlineText(c),
                style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          ),
        ),
        if (c.link.isNotEmpty)
          Card(
            child: ListTile(
              leading: const Icon(Icons.link),
              title: Text(c.link, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: const Text('Official call / guidelines'),
              onTap: () => _open(context),
              trailing: IconButton(
                icon: const Icon(Icons.copy),
                tooltip: 'Copy link',
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: c.link));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied')));
                  }
                },
              ),
            ),
          ),
        if (c.notes.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Eligibility & notes', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          SelectableText(c.notes),
        ],
        const SizedBox(height: 16),
        if (c.isOpen && u != null)
          SizedBox(
            width: double.infinity,
            child: mine
                ? OutlinedButton.icon(
                    onPressed: () => AppDb.instance.setApplying(c.id!, u.uid, on: false),
                    icon: const Icon(Icons.check_circle, color: Colors.green),
                    label: const Text('You are applying  •  tap to undo'),
                  )
                : FilledButton.icon(
                    onPressed: () =>
                        AppDb.instance.setApplying(c.id!, u.uid, on: true, name: u.name, code: u.facultyCode),
                    icon: const Icon(Icons.how_to_reg),
                    label: const Text('I\'m applying'),
                  ),
          ),
        if (c.isOpen && !c.alwaysOpen)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Everyone gets a reminder 7 days before. People applying also get one the day before and on the deadline morning.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
        const SizedBox(height: 16),
        Text('Applying (${applicants.length})', style: Theme.of(context).textTheme.titleSmall),
        if (applicants.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No one has marked this yet.'))
        else if (!((u?.canViewAll ?? false) || (u?.isPrincipal ?? false) || (u?.isHod ?? false)))
          // Faculty see how many are applying, not who.
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(mine ? 'You and ${applicants.length - 1} other(s) are applying.' : '${applicants.length} faculty are applying.'),
          )
        else
          for (final a in applicants)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(child: Text(a.name.isEmpty ? '?' : a.name[0].toUpperCase())),
              title: Text(a.name.isEmpty ? '(no name)' : a.name),
              subtitle: Text([if (a.code.isNotEmpty) a.code, 'since ${DateFormat('d MMM').format(a.since)}'].join('  •  ')),
            ),
      ]),
    );
  }
}

/// Add / edit form (coordinators).
Future<void> showFundingCallForm(BuildContext context, {FundingCall? existing}) async {
  final res = await Navigator.push<FundingCall>(
    context,
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _CallForm(existing: existing)),
  );
  if (res != null) await AppDb.instance.saveFundingCall(res);
}

class _CallForm extends StatefulWidget {
  final FundingCall? existing;
  const _CallForm({this.existing});

  @override
  State<_CallForm> createState() => _CallFormState();
}

class _CallFormState extends State<_CallForm> {
  final _key = GlobalKey<FormState>();
  late final _agency = TextEditingController(text: widget.existing?.agency ?? '');
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _amount = TextEditingController(text: widget.existing?.amount ?? '');
  late final _link = TextEditingController(text: widget.existing?.link ?? '');
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late DateTime _deadline = widget.existing?.deadline ??
      DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day + 30, 17);
  late bool _always = widget.existing != null && widget.existing!.deadline == null;
  late final _deadlineNote = TextEditingController(text: widget.existing?.deadlineNote ?? '');

  @override
  void dispose() {
    for (final c in [_agency, _title, _amount, _link, _notes, _deadlineNote]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _deadline,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_deadline));
    setState(() => _deadline = DateTime(d.year, d.month, d.day, t?.hour ?? 17, t?.minute ?? 0));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: LogoTitle(widget.existing == null ? 'New funding call' : 'Edit funding call'),
        actions: [
          TextButton(
            onPressed: () {
              if (!_key.currentState!.validate()) return;
              Navigator.pop(
                context,
                FundingCall(
                  id: widget.existing?.id,
                  agency: _agency.text.trim(),
                  title: _title.text.trim(),
                  deadline: _always ? null : _deadline,
                  deadlineNote: _deadlineNote.text.trim(),
                  amount: _amount.text.trim(),
                  link: _link.text.trim(),
                  notes: _notes.text.trim(),
                ),
              );
            },
            child: const Text('Save'),
          ),
        ],
      ),
      body: Form(
        key: _key,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextFormField(
            controller: _agency,
            decoration: InputDecoration(
              labelText: 'Agency',
              hintText: 'ANRF (SERB), DST, DBT, ICMR ...',
              suffixIcon: PopupMenuButton<String>(
                icon: const Icon(Icons.arrow_drop_down),
                tooltip: 'Choose agency',
                onSelected: (v) => setState(() => _agency.text = v),
                itemBuilder: (_) => [for (final a in kFundingAgencies) PopupMenuItem(value: a, child: Text(a))],
              ),
            ),
          ),
          TextFormField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Scheme / call name *', hintText: 'e.g. Core Research Grant 2027'),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('No fixed deadline'),
            subtitle: const Text('Open throughout the year / rolling'),
            value: _always,
            onChanged: (v) => setState(() => _always = v),
          ),
          if (!_always)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_busy),
              title: const Text('Deadline *'),
              subtitle: Text(DateFormat('EEE d MMM yyyy, h:mm a').format(_deadline)),
              trailing: const Icon(Icons.edit_calendar),
              onTap: _pickDate,
            ),
          TextFormField(
            controller: _deadlineNote,
            decoration: InputDecoration(
              labelText: 'Deadline note (optional)',
              hintText: _always ? 'e.g. Two calls a year: July and December' : 'e.g. Internal deadline 3 days earlier',
            ),
          ),
          TextFormField(
            controller: _amount,
            decoration: const InputDecoration(labelText: 'Funding amount (optional)', hintText: 'e.g. Up to ₹60 lakh for 3 years'),
          ),
          TextFormField(
            controller: _link,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'Link to the call (optional)', hintText: 'https://...'),
          ),
          TextFormField(
            controller: _notes,
            minLines: 3,
            maxLines: 10,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Eligibility & notes (optional)',
              hintText: 'Who can apply, internal deadline, documents needed, contact person...',
            ),
          ),
        ]),
      ),
    );
  }
}
