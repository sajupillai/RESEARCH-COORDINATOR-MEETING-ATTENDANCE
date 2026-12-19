import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../rnd.dart';
import '../session.dart';
import 'account_screen.dart';
import 'notifications_screen.dart';

final _d = DateFormat('MMM yyyy');
final _lakh = NumberFormat('#,##0.##');

/// Who is looking, in words, for the top of each R&D list.
String _scopeLine() {
  final u = Session.instance.current;
  if (u == null) return '';
  if (u.canViewAll || u.isPrincipal) return 'Showing everyone';
  if (u.isHod) return 'Showing your department';
  return 'Showing only your records';
}

bool _canChange(String ownerUid) {
  final u = Session.instance.current;
  return u != null && (u.uid == ownerUid || u.isAdmin);
}

Future<String> _myDept() => AppDb.instance.myDepartment();

Widget _chips(List<String> options, String selected, ValueChanged<String> onPick) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(children: [
        for (final o in options)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(label: Text(o), selected: o == selected, onSelected: (_) => onPick(o)),
          ),
      ]),
    );

Widget _summary(BuildContext context, List<(String, String)> items) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final it in items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(it.$1, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text(it.$2, style: const TextStyle(fontSize: 12)),
            ]),
          ),
      ]),
    );

// ---------------------------------------------------------------- Projects

class ProjectsTab extends StatefulWidget {
  const ProjectsTab({super.key});

  @override
  State<ProjectsTab> createState() => _ProjectsTabState();
}

class _ProjectsTabState extends State<ProjectsTab> {
  late final Stream<List<Project>> _stream = RndDb.instance.projectsStream();
  String _status = 'All';
  String _dept = 'All';
  String _search = '';

  Future<void> _edit([Project? p]) async {
    final saved = await Navigator.push<Project>(
      context,
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _ProjectForm(existing: p)),
    );
    if (saved == null) return;
    try {
      await RndDb.instance.saveProject(saved);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }

  void _export(List<Project> list) => shareCsv('Projects_${DateFormat('yyyyMMdd').format(DateTime.now())}.csv', [
        ['Faculty', 'Code', 'Department', 'Title', 'Agency', 'Scheme', 'Role', 'Amount (lakh)', 'Status', 'Start', 'End', 'Notes'],
        for (final p in list)
          [
            p.ownerName,
            p.ownerCode,
            p.department,
            p.title,
            p.agency,
            p.scheme,
            p.role,
            p.amountLakh,
            p.status,
            p.start == null ? '' : DateFormat('yyyy-MM-dd').format(p.start!),
            p.end == null ? '' : DateFormat('yyyy-MM-dd').format(p.end!),
            p.notes,
          ],
      ]);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Project>>(
      stream: _stream,
      builder: (context, snap) {
        final all = snap.data ?? const <Project>[];
        final depts = ['All', ...({for (final p in all) if (p.department.trim().isNotEmpty) p.department.trim()}.toList()..sort())];
        if (!depts.contains(_dept)) _dept = 'All';
        final q = _search.trim().toLowerCase();
        final list = [
          for (final p in all)
            if ((_status == 'All' || p.status == _status) &&
                (_dept == 'All' || p.department.trim() == _dept) &&
                (q.isEmpty ||
                    p.title.toLowerCase().contains(q) ||
                    p.agency.toLowerCase().contains(q) ||
                    p.ownerName.toLowerCase().contains(q)))
              p
        ];
        final sanctioned = list.where((p) => p.status == 'Sanctioned' || p.status == 'Ongoing' || p.status == 'Completed');
        final amount = sanctioned.fold<double>(0, (a, p) => a + p.amountLakh);
        return Scaffold(
          appBar: AppBar(
            title: const Text('Projects & grants'),
            actions: [
              IconButton(onPressed: list.isEmpty ? null : () => _export(list), icon: const Icon(Icons.share), tooltip: 'Export CSV'),
              const NotificationBell(),
              const AccountButton(),
              const SizedBox(width: 8),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _edit(),
            icon: const Icon(Icons.add),
            label: const Text('Add project'),
          ),
          body: snap.hasError
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Could not load: ${snap.error}')))
              : !snap.hasData
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(_scopeLine(), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      ),
                      _summary(context, [
                        ('${list.length}', 'projects'),
                        ('${sanctioned.length}', 'sanctioned'),
                        ('₹${_lakh.format(amount)} L', 'sanctioned amount'),
                      ]),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: TextField(
                          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search title, agency, faculty'),
                          onChanged: (v) => setState(() => _search = v),
                        ),
                      ),
                      _chips(['All', ...kProjectStatus], _status, (v) => setState(() => _status = v)),
                      if (depts.length > 2) _chips(depts, _dept, (v) => setState(() => _dept = v)),
                      if (list.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(32),
                          child: Text('No projects yet. Tap “Add project” to record a proposal or a sanctioned grant.',
                              textAlign: TextAlign.center),
                        ),
                      for (final p in list)
                        ListTile(
                          leading: CircleAvatar(child: Icon(_statusIcon(p.status))),
                          title: Text(p.title),
                          subtitle: Text([
                            [p.agency, if (p.scheme.isNotEmpty) p.scheme].where((x) => x.isNotEmpty).join(' • '),
                            '${p.status}${p.amountLakh > 0 ? '  •  ₹${_lakh.format(p.amountLakh)} lakh' : ''}'
                                '${p.start == null ? '' : '  •  ${_d.format(p.start!)}${p.end == null ? '' : '–${_d.format(p.end!)}'}'}',
                            '${p.ownerName} (${p.role})${p.department.isEmpty ? '' : ' • ${p.department}'}',
                          ].where((x) => x.isNotEmpty).join('\n')),
                          isThreeLine: true,
                          onTap: _canChange(p.ownerUid) ? () => _edit(p) : null,
                        ),
                    ]),
        );
      },
    );
  }

  IconData _statusIcon(String s) => switch (s) {
        'Sanctioned' => Icons.verified,
        'Ongoing' => Icons.autorenew,
        'Completed' => Icons.task_alt,
        'Not sanctioned' => Icons.block,
        _ => Icons.outbox,
      };
}

class _ProjectForm extends StatefulWidget {
  final Project? existing;
  const _ProjectForm({this.existing});

  @override
  State<_ProjectForm> createState() => _ProjectFormState();
}

class _ProjectFormState extends State<_ProjectForm> {
  final _key = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _agency = TextEditingController(text: widget.existing?.agency ?? '');
  late final _scheme = TextEditingController(text: widget.existing?.scheme ?? '');
  late final _amount = TextEditingController(
      text: (widget.existing?.amountLakh ?? 0) == 0 ? '' : _lakh.format(widget.existing!.amountLakh).replaceAll(',', ''));
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late String _status = widget.existing?.status ?? 'Submitted';
  late String _role = widget.existing?.role ?? 'PI';
  late DateTime? _start = widget.existing?.start;
  late DateTime? _end = widget.existing?.end;

  Future<DateTime?> _pick(DateTime? d) => showDatePicker(
        context: context,
        initialDate: d ?? DateTime.now(),
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    final e = widget.existing;
    final me = Session.instance.current!;
    final dept = e?.department ?? await _myDept();
    if (!mounted) return;
    Navigator.pop(
      context,
      Project(
        id: e?.id,
        ownerUid: e?.ownerUid ?? me.uid,
        ownerName: e?.ownerName ?? me.name,
        ownerCode: e?.ownerCode ?? me.facultyCode,
        department: dept,
        title: _title.text.trim(),
        agency: _agency.text.trim(),
        scheme: _scheme.text.trim(),
        status: _status,
        role: _role,
        notes: _notes.text.trim(),
        amountLakh: double.tryParse(_amount.text.trim()) ?? 0,
        start: _start,
        end: _end,
      ),
    );
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this project?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await RndDb.instance.deleteProject(widget.existing!.id!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Add project' : 'Edit project'),
        actions: [
          if (widget.existing != null) IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline)),
          TextButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
      body: Form(
        key: _key,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 48), children: [
          TextFormField(
            controller: _title,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Project title'),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
          ),
          TextFormField(
            controller: _agency,
            decoration: const InputDecoration(labelText: 'Funding agency', hintText: 'e.g. ANRF, DST, AICTE, Industry'),
          ),
          TextFormField(controller: _scheme, decoration: const InputDecoration(labelText: 'Scheme (optional)')),
          DropdownButtonFormField<String>(
            initialValue: _status,
            decoration: const InputDecoration(labelText: 'Status'),
            items: [for (final s in kProjectStatus) DropdownMenuItem(value: s, child: Text(s))],
            onChanged: (v) => setState(() => _status = v ?? _status),
          ),
          DropdownButtonFormField<String>(
            initialValue: _role,
            decoration: const InputDecoration(labelText: 'My role'),
            items: [for (final s in kProjectRoles) DropdownMenuItem(value: s, child: Text(s))],
            onChanged: (v) => setState(() => _role = v ?? _role),
          ),
          TextFormField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount (₹ lakh)', hintText: 'e.g. 25.5'),
            validator: (v) => (v == null || v.trim().isEmpty || double.tryParse(v.trim()) != null) ? null : 'Enter a number',
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final d = await _pick(_start);
                  if (d != null) setState(() => _start = d);
                },
                icon: const Icon(Icons.event, size: 18),
                label: Text(_start == null ? 'Start date' : 'From ${DateFormat('d MMM yyyy').format(_start!)}'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final d = await _pick(_end);
                  if (d != null) setState(() => _end = d);
                },
                icon: const Icon(Icons.event_available, size: 18),
                label: Text(_end == null ? 'End date' : 'To ${DateFormat('d MMM yyyy').format(_end!)}'),
              ),
            ),
          ]),
          TextFormField(
            controller: _notes,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(labelText: 'Notes (optional)'),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- Publications

class PublicationsTab extends StatefulWidget {
  const PublicationsTab({super.key});

  @override
  State<PublicationsTab> createState() => _PublicationsTabState();
}

class _PublicationsTabState extends State<PublicationsTab> {
  late final Stream<List<Publication>> _stream = RndDb.instance.pubsStream();
  String _type = 'All';
  String _year = 'All';
  String _dept = 'All';
  String _search = '';

  Future<void> _edit([Publication? p]) async {
    final saved = await Navigator.push<Publication>(
      context,
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _PubForm(existing: p)),
    );
    if (saved == null) return;
    try {
      await RndDb.instance.savePub(saved);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }

  void _export(List<Publication> list) => shareCsv('Publications_${DateFormat('yyyyMMdd').format(DateTime.now())}.csv', [
        ['Faculty', 'Code', 'Department', 'Type', 'Title', 'Authors', 'Journal / conference / patent office', 'Year', 'Indexing', 'Number', 'Link'],
        for (final p in list)
          [p.ownerName, p.ownerCode, p.department, p.type, p.title, p.authors, p.venue, p.year, p.indexing, p.number, p.link],
      ]);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Publication>>(
      stream: _stream,
      builder: (context, snap) {
        final all = snap.data ?? const <Publication>[];
        final years = ['All', ...({for (final p in all) '${p.year}'}.toList()..sort((a, b) => b.compareTo(a)))];
        if (!years.contains(_year)) _year = 'All';
        final depts = ['All', ...({for (final p in all) if (p.department.trim().isNotEmpty) p.department.trim()}.toList()..sort())];
        if (!depts.contains(_dept)) _dept = 'All';
        final q = _search.trim().toLowerCase();
        final list = [
          for (final p in all)
            if ((_type == 'All' || (_type == 'Patents' ? p.isPatent : p.type == _type)) &&
                (_year == 'All' || '${p.year}' == _year) &&
                (_dept == 'All' || p.department.trim() == _dept) &&
                (q.isEmpty ||
                    p.title.toLowerCase().contains(q) ||
                    p.authors.toLowerCase().contains(q) ||
                    p.venue.toLowerCase().contains(q) ||
                    p.ownerName.toLowerCase().contains(q)))
              p
        ];
        final journals = list.where((p) => p.type == 'Journal paper').length;
        final indexed = list.where((p) => !p.isPatent && p.indexing != 'Not indexed' && p.indexing != 'Other').length;
        final patents = list.where((p) => p.isPatent).length;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Publications & patents'),
            actions: [
              IconButton(onPressed: list.isEmpty ? null : () => _export(list), icon: const Icon(Icons.share), tooltip: 'Export CSV'),
              const NotificationBell(),
              const AccountButton(),
              const SizedBox(width: 8),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _edit(),
            icon: const Icon(Icons.add),
            label: const Text('Add'),
          ),
          body: snap.hasError
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Could not load: ${snap.error}')))
              : !snap.hasData
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(_scopeLine(), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      ),
                      _summary(context, [
                        ('${list.length}', 'total'),
                        ('$journals', 'journal papers'),
                        ('$indexed', 'indexed (Scopus/WoS/SCI/UGC)'),
                        ('$patents', 'patents'),
                      ]),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: TextField(
                          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search title, author, journal'),
                          onChanged: (v) => setState(() => _search = v),
                        ),
                      ),
                      _chips(['All', 'Journal paper', 'Conference paper', 'Book chapter', 'Book', 'Patents'], _type,
                          (v) => setState(() => _type = v)),
                      if (years.length > 2) _chips(years, _year, (v) => setState(() => _year = v)),
                      if (depts.length > 2) _chips(depts, _dept, (v) => setState(() => _dept = v)),
                      if (list.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(32),
                          child: Text('Nothing here yet. Tap “Add” to record a paper, book or patent.', textAlign: TextAlign.center),
                        ),
                      for (final p in list)
                        ListTile(
                          leading: CircleAvatar(child: Icon(p.isPatent ? Icons.lightbulb_outline : Icons.article_outlined)),
                          title: Text(p.title),
                          subtitle: Text([
                            [p.type, '${p.year}', if (!p.isPatent && p.indexing != 'Not indexed') p.indexing].join(' • '),
                            [p.venue, if (p.number.isNotEmpty) p.number].where((x) => x.isNotEmpty).join(' • '),
                            '${p.ownerName}${p.department.isEmpty ? '' : ' • ${p.department}'}',
                          ].where((x) => x.isNotEmpty).join('\n')),
                          isThreeLine: true,
                          trailing: p.link.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.open_in_new),
                                  tooltip: 'Open link',
                                  onPressed: () {
                                    final l = p.link.trim();
                                    final u = Uri.tryParse(l.startsWith('http') ? l : 'https://$l');
                                    if (u != null) launchUrl(u, mode: LaunchMode.externalApplication);
                                  },
                                ),
                          onTap: _canChange(p.ownerUid) ? () => _edit(p) : null,
                        ),
                    ]),
        );
      },
    );
  }
}

class _PubForm extends StatefulWidget {
  final Publication? existing;
  const _PubForm({this.existing});

  @override
  State<_PubForm> createState() => _PubFormState();
}

class _PubFormState extends State<_PubForm> {
  final _key = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _authors = TextEditingController(text: widget.existing?.authors ?? '');
  late final _venue = TextEditingController(text: widget.existing?.venue ?? '');
  late final _year = TextEditingController(text: '${widget.existing?.year ?? DateTime.now().year}');
  late final _link = TextEditingController(text: widget.existing?.link ?? '');
  late final _number = TextEditingController(text: widget.existing?.number ?? '');
  late String _type = widget.existing?.type ?? 'Journal paper';
  late String _indexing = widget.existing?.indexing ?? 'Not indexed';

  bool get _patent => _type.startsWith('Patent');

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    final e = widget.existing;
    final me = Session.instance.current!;
    final dept = e?.department ?? await _myDept();
    if (!mounted) return;
    Navigator.pop(
      context,
      Publication(
        id: e?.id,
        ownerUid: e?.ownerUid ?? me.uid,
        ownerName: e?.ownerName ?? me.name,
        ownerCode: e?.ownerCode ?? me.facultyCode,
        department: dept,
        type: _type,
        title: _title.text.trim(),
        authors: _authors.text.trim(),
        venue: _venue.text.trim(),
        indexing: _patent ? 'Not indexed' : _indexing,
        link: _link.text.trim(),
        number: _number.text.trim(),
        year: int.parse(_year.text.trim()),
      ),
    );
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this entry?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await RndDb.instance.deletePub(widget.existing!.id!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Add publication / patent' : 'Edit'),
        actions: [
          if (widget.existing != null) IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline)),
          TextButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
      body: Form(
        key: _key,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 48), children: [
          DropdownButtonFormField<String>(
            initialValue: _type,
            decoration: const InputDecoration(labelText: 'Type'),
            items: [for (final t in kPubTypes) DropdownMenuItem(value: t, child: Text(t))],
            onChanged: (v) => setState(() => _type = v ?? _type),
          ),
          TextFormField(
            controller: _title,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: _patent ? 'Patent title' : 'Title'),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
          ),
          TextFormField(
            controller: _authors,
            decoration: InputDecoration(labelText: _patent ? 'Inventors' : 'Authors (in order)'),
          ),
          TextFormField(
            controller: _venue,
            decoration: InputDecoration(
              labelText: switch (_type) {
                'Journal paper' => 'Journal name',
                'Conference paper' => 'Conference name',
                'Book chapter' || 'Book' => 'Publisher',
                _ => 'Patent office (e.g. Indian Patent Office)',
              },
            ),
          ),
          if (!_patent)
            DropdownButtonFormField<String>(
              initialValue: _indexing,
              decoration: const InputDecoration(labelText: 'Indexing'),
              items: [for (final t in kIndexing) DropdownMenuItem(value: t, child: Text(t))],
              onChanged: (v) => setState(() => _indexing = v ?? _indexing),
            ),
          TextFormField(
            controller: _year,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Year'),
            validator: (v) {
              final y = int.tryParse(v?.trim() ?? '');
              return (y == null || y < 1950 || y > 2100) ? 'Enter a year' : null;
            },
          ),
          TextFormField(
            controller: _number,
            decoration: InputDecoration(labelText: _patent ? 'Application / patent number' : 'Volume, issue, pages (optional)'),
          ),
          TextFormField(
            controller: _link,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: _patent ? 'Link (optional)' : 'DOI or link (optional)'),
          ),
        ]),
      ),
    );
  }
}
