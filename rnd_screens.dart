import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../doi.dart';
import '../research_profile.dart';
import '../rnd.dart';
import '../session.dart';
import 'account_screen.dart';
import 'notifications_screen.dart';
import 'page_banner.dart';
import 'research_profile_screen.dart';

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

// ---------------------------------------------------------------- Attachments

/// Opens an attached file: photos are shown, PDFs go to the phone's viewer
/// (or download in a browser).
Future<void> openAttachment(BuildContext context, Attachment a) async {
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: CircularProgressIndicator()),
  );
  try {
    final bytes = await RndDb.instance.loadFile(a.id);
    nav.pop();
    if (a.isImage && context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.all(12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: InteractiveViewer(maxScale: 5, child: Image.memory(bytes))),
            OverflowBar(children: [
              TextButton.icon(
                onPressed: () => SharePlus.instance
                    .share(ShareParams(files: [XFile.fromData(bytes, mimeType: a.mime, name: a.name)], fileNameOverrides: [a.name])),
                icon: const Icon(Icons.share),
                label: const Text('Share / save'),
              ),
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            ]),
          ]),
        ),
      );
    } else {
      await SharePlus.instance
          .share(ShareParams(files: [XFile.fromData(bytes, mimeType: a.mime, name: a.name)], fileNameOverrides: [a.name]));
    }
  } catch (e) {
    nav.pop();
    messenger.showSnackBar(SnackBar(content: Text('Could not open the file: $e')));
  }
}

/// Keeps track of files added or removed while a form is open, so that
/// cancelling the form leaves nothing behind.
class _FileDraft {
  final List<Attachment> files;
  final Set<String> added = {};
  final List<Attachment> removed = [];
  bool saved = false;
  _FileDraft(List<Attachment> start) : files = [...start];

  List<Attachment> of(String kind) => [for (final a in files) if (a.kind == kind) a];

  /// After Save: really delete the files the user removed.
  void commit() {
    saved = true;
    for (final a in removed) {
      RndDb.instance.deleteFile(a.id).catchError((Object _) {});
    }
  }

  /// Form closed without saving: delete files uploaded in this visit.
  void discard() {
    if (saved) return;
    for (final id in added) {
      RndDb.instance.deleteFile(id).catchError((Object _) {});
    }
  }
}

/// One attachment slot in a form ("Proof of submission", "Front page", …).
class _AttachmentSlot extends StatefulWidget {
  final String label;
  final String help;
  final String kind;
  final _FileDraft draft;
  final Future<String> Function() department;
  final VoidCallback onChanged;
  const _AttachmentSlot({
    required this.label,
    required this.help,
    required this.kind,
    required this.draft,
    required this.department,
    required this.onChanged,
  });

  @override
  State<_AttachmentSlot> createState() => _AttachmentSlotState();
}

class _AttachmentSlotState extends State<_AttachmentSlot> {
  bool _busy = false;

  Future<void> _add() async {
    final how = kIsWeb
        ? 'file'
        : await showModalBottomSheet<String>(
            context: context,
            builder: (ctx) => SafeArea(
              child: Wrap(children: [
                ListTile(
                  leading: const Icon(Icons.photo_camera),
                  title: const Text('Take a photo'),
                  onTap: () => Navigator.pop(ctx, 'camera'),
                ),
                ListTile(
                  leading: const Icon(Icons.attach_file),
                  title: const Text('Choose a PDF or image'),
                  onTap: () => Navigator.pop(ctx, 'file'),
                ),
              ]),
            ),
          );
    if (how == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      List<int>? bytes;
      String name;
      if (how == 'camera') {
        final shot = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2400, imageQuality: 90);
        if (shot == null) return;
        bytes = await shot.readAsBytes();
        name = '${widget.kind}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.jpg';
      } else {
        final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png']);
        if (file == null) return;
        bytes = await file.readAsBytes();
        name = file.name;
      }
      setState(() => _busy = true);
      final a = await RndDb.instance.uploadFile(
        bytes: Uint8List.fromList(bytes),
        name: name,
        kind: widget.kind,
        department: await widget.department(),
      );
      widget.draft.files.add(a);
      widget.draft.added.add(a.id);
      widget.onChanged();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _remove(Attachment a) {
    widget.draft.files.remove(a);
    if (widget.draft.added.remove(a.id)) {
      RndDb.instance.deleteFile(a.id).catchError((Object _) {});
    } else {
      widget.draft.removed.add(a);
    }
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final mine = widget.draft.of(widget.kind);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(widget.help, style: const TextStyle(fontSize: 12, color: Colors.grey)),
              ]),
            ),
            _busy
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : TextButton.icon(onPressed: _add, icon: const Icon(Icons.attach_file), label: const Text('Attach')),
          ]),
          for (final a in mine)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(a.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
              title: Text(a.name, overflow: TextOverflow.ellipsis),
              subtitle: Text(a.sizeText),
              onTap: () => openAttachment(context, a),
              trailing: IconButton(icon: const Icon(Icons.close), tooltip: 'Remove', onPressed: () => _remove(a)),
            ),
        ]),
      ),
    );
  }
}

/// Small paper-clip line under a list item.
String _clips(List<Attachment> files) => files.isEmpty ? '' : '  •  📎 ${files.length}';

/// Attachments shown on a record the viewer cannot edit (HOD, principal…).
Future<void> _showFiles(BuildContext context, String title, List<Attachment> files) => showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
          for (final a in files)
            ListTile(
              leading: Icon(a.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
              title: Text(_kindName(a.kind)),
              subtitle: Text('${a.name} • ${a.sizeText}'),
              onTap: () => openAttachment(context, a),
            ),
        ]),
      ),
    );

String _kindName(String k) => switch (k) {
      'frontpage' => 'Front page of the paper',
      'uc' => 'Utilisation certificate',
      _ => 'Proof of submission',
    };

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
        ['Faculty', 'Code', 'Department', 'Title', 'Agency', 'Scheme', 'Role', 'Amount (lakh)', 'Status', 'Start', 'End', 'Notes', 'Submission proof', 'Utilisation certificate'],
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
            p.attachments.any((a) => a.kind == 'proof') ? 'Yes' : 'No',
            p.attachments.any((a) => a.kind == 'uc') ? 'Yes' : 'No',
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
          appBar: colouredAppBar(
            title: 'Projects & grants',
            colors: PageColors.projects,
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
                      PageBanner(
                        icon: Icons.account_balance,
                        colors: PageColors.projects,
                        text: 'Research proposals and sanctioned projects, with proof of submission and utilisation certificates. ${_scopeLine()}.',
                        figures: [
                          ('${list.length}', 'projects'),
                          ('${list.where((p) => p.status == 'Submitted').length}', 'submitted'),
                          ('${sanctioned.length}', 'sanctioned'),
                          ('₹${_lakh.format(amount)} L', 'sanctioned amount'),
                        ],
                      ),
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
                          leading: colouredIcon(_statusIcon(p.status), _statusColor(p.status)),
                          title: Text(p.title),
                          subtitle: Text([
                            [p.agency, if (p.scheme.isNotEmpty) p.scheme].where((x) => x.isNotEmpty).join(' • '),
                            '${p.status}${p.amountLakh > 0 ? '  •  ₹${_lakh.format(p.amountLakh)} lakh' : ''}'
                                '${p.start == null ? '' : '  •  ${_d.format(p.start!)}${p.end == null ? '' : '–${_d.format(p.end!)}'}'}',
                            '${p.ownerName} (${p.role})${p.department.isEmpty ? '' : ' • ${p.department}'}${_clips(p.attachments)}',
                          ].where((x) => x.isNotEmpty).join('\n')),
                          isThreeLine: true,
                          onTap: _canChange(p.ownerUid)
                              ? () => _edit(p)
                              : p.attachments.isEmpty
                                  ? null
                                  : () => _showFiles(context, p.title, p.attachments),
                        ),
                    ]),
        );
      },
    );
  }

  Color _statusColor(String s) => switch (s) {
        'Sanctioned' => const Color(0xFF2E7D32),
        'Ongoing' => const Color(0xFF1565C0),
        'Completed' => const Color(0xFF6A1B9A),
        'Not sanctioned' => const Color(0xFFC62828),
        _ => const Color(0xFFEF6C00),
      };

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
  late final _files = _FileDraft(widget.existing?.attachments ?? const []);
  String? _dept;

  Future<String> _department() async => _dept ??= widget.existing?.department ?? await _myDept();

  @override
  void dispose() {
    _files.discard();
    super.dispose();
  }

  bool get _sanctioned => _status == 'Sanctioned' || _status == 'Ongoing' || _status == 'Completed';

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
    final dept = await _department();
    if (!mounted) return;
    _files.commit();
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
        attachments: _files.files,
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
    await RndDb.instance.deleteProject(widget.existing!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: colouredAppBar(refresh: false, 
        title: widget.existing == null ? 'Add project' : 'Edit project',
        colors: PageColors.projects,
        actions: [
          if (widget.existing != null) IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline)),
          TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white), onPressed: _save, child: const Text('Save')),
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
          _AttachmentSlot(
            label: 'Proof of submission',
            help: 'Acknowledgement email, portal screenshot or submitted proposal (PDF or photo, up to 5 MB)',
            kind: 'proof',
            draft: _files,
            department: _department,
            onChanged: () => setState(() {}),
          ),
          if (_sanctioned || _files.of('uc').isNotEmpty)
            _AttachmentSlot(
              label: 'Utilisation certificate',
              help: 'UC / statement of expenditure (PDF or photo, up to 5 MB)',
              kind: 'uc',
              draft: _files,
              department: _department,
              onChanged: () => setState(() {}),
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
        ['Faculty', 'Code', 'Department', 'Type', 'Title', 'Authors', 'Journal / conference / patent office', 'Year', 'Indexing', 'Impact factor', 'Number', 'Link', 'Front page / proof attached', 'Author college and ORCID'],
        for (final p in list)
          [
            p.ownerName, p.ownerCode, p.department, p.type, p.title, p.authors, p.venue, p.year, p.indexing,
            p.impactFactor ?? '', p.number, p.link, p.attachments.isEmpty ? 'No' : 'Yes',
            [
              for (final a in p.authorDetails)
                if (a.affiliation.isNotEmpty || a.orcid.isNotEmpty)
                  '${a.name}: ${[a.affiliation, if (a.orcid.isNotEmpty) 'ORCID ${a.orcid}'].where((x) => x.isNotEmpty).join(', ')}',
            ].join(' | '),
          ],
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
        final ifSum = list.fold<double>(0, (a, p) => a + (p.impactFactor ?? 0));
        return Scaffold(
          appBar: colouredAppBar(
            title: 'Publications & patents',
            colors: PageColors.publications,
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
                      PageBanner(
                        icon: Icons.menu_book,
                        colors: PageColors.publications,
                        text: 'Journal and conference papers, books and patents, with impact factor and front-page proof. ${_scopeLine()}.',
                        figures: [
                          ('${list.length}', 'total'),
                          ('$journals', 'journal papers'),
                          ('$indexed', 'indexed'),
                          ('$patents', 'patents'),
                          if (ifSum > 0) (ifSum.toStringAsFixed(2), 'total impact factor'),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyPapersScreen())),
                          icon: const Icon(Icons.library_add),
                          label: const Text('Get my papers from ORCID'),
                        ),
                      ),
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
                          leading: colouredIcon(
                              p.isPatent ? Icons.lightbulb_outline : (p.type == 'Journal paper' ? Icons.article_outlined : Icons.co_present_outlined),
                              p.isPatent ? const Color(0xFFF9A825) : (p.type == 'Journal paper' ? const Color(0xFF0277BD) : const Color(0xFF00838F))),
                          title: Text(p.title),
                          subtitle: Text([
                            [
                              p.type,
                              '${p.year}',
                              if (!p.isPatent && p.indexing != 'Not indexed') p.indexing,
                              if (p.impactFactor != null) 'IF ${p.impactFactor!.toStringAsFixed(3)}',
                            ].join(' • '),
                            [p.venue, if (p.number.isNotEmpty) p.number].where((x) => x.isNotEmpty).join(' • '),
                            '${p.ownerName}${p.department.isEmpty ? '' : ' • ${p.department}'}${_clips(p.attachments)}',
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
                          onTap: _canChange(p.ownerUid)
                              ? () => _edit(p)
                              : p.attachments.isEmpty
                                  ? null
                                  : () => _showFiles(context, p.title, p.attachments),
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
  late final _if = TextEditingController(text: widget.existing?.impactFactor?.toString() ?? '');
  late final _files = _FileDraft(widget.existing?.attachments ?? const []);
  late final _doi = TextEditingController(text: normalizeDoi(widget.existing?.link ?? '') ?? '');
  bool _looking = false;
  late List<DoiAuthor> _details = widget.existing?.authorDetails ?? const [];
  List<Faculty> _faculty = const []; // to point out our own faculty among the authors
  Publication? _duplicate; // the same DOI, already recorded
  String? _dept;

  Future<String> _department() async => _dept ??= widget.existing?.department ?? await _myDept();

  @override
  void dispose() {
    _files.discard();
    super.dispose();
  }

  bool get _patent => _type.startsWith('Patent');

  @override
  void initState() {
    super.initState();
    if (_details.isNotEmpty) _loadFaculty();
  }

  /// Only hosts may read the faculty list; everyone else is matched with themselves.
  Future<void> _loadFaculty() async {
    final me = Session.instance.current;
    if (me == null || !me.canHost || _faculty.isNotEmpty) return;
    try {
      final list = await AppDb.instance.allFaculty();
      if (mounted) setState(() => _faculty = list);
    } catch (_) {
      // The form works without the list.
    }
  }

  Future<Publication?> _findDuplicate(String doi) async {
    try {
      return await RndDb.instance.findByDoi(doi, exceptId: widget.existing?.id).timeout(const Duration(seconds: 6));
    } catch (_) {
      return null; // No internet: never stop someone from saving.
    }
  }

  /// "Possibly you" / "Possibly S. Saju (KIT123)", or empty for outside authors.
  String _facultyMatch(DoiAuthor a) {
    final me = Session.instance.current;
    if (me != null && maybeSamePerson(a.name, me.name)) return 'Possibly you';
    final found = [for (final f in _faculty) if (maybeSamePerson(a.name, f.name)) f];
    if (found.isEmpty) return '';
    if (found.length > 1) return 'Possibly one of ${found.length} faculty';
    return 'Possibly ${found.first.name} (${found.first.code})';
  }

  Widget _authorCard() => Card(
        margin: const EdgeInsets.only(top: 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Author details from the DOI', style: Theme.of(context).textTheme.titleSmall),
            for (var i = 0; i < _details.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${i + 1}. ${_details[i].name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(_details[i].affiliation.isEmpty ? 'College not given by the publisher' : _details[i].affiliation),
                  if (_details[i].orcid.isNotEmpty) Text('ORCID ${_details[i].orcid}'),
                  if (_facultyMatch(_details[i]).isNotEmpty)
                    Text(_facultyMatch(_details[i]),
                        style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600)),
                ]),
              ),
          ]),
        ),
      );

  /// Fills the form from the DOI (CrossRef). Fields already typed are replaced.
  Future<void> _fillFromDoi() async {
    FocusScope.of(context).unfocus();
    setState(() => _looking = true);
    try {
      final d = await lookupDoi(_doi.text);
      final duplicate = await _findDuplicate(d.doi);
      if (!mounted) return;
      _loadFaculty();
      setState(() {
        _duplicate = duplicate;
        _details = d.authorList;
        _type = d.type;
        if (d.title.isNotEmpty) _title.text = d.title;
        if (d.authors.isNotEmpty) _authors.text = d.authors;
        if (d.venue.isNotEmpty) _venue.text = d.venue;
        if (d.year != null) _year.text = '${d.year}';
        if (d.number.isNotEmpty) _number.text = d.number;
        _link.text = d.link;
        _doi.text = d.doi;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Filled from the DOI. Please check the details, then choose the indexing and impact factor.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _looking = false);
    }
  }

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    final e = widget.existing;
    final me = Session.instance.current!;
    final dept = await _department();
    final link = _link.text;
    // Only when the paper is new or its DOI was changed.
    final duplicate = _patent || (e != null && sameDoi(e.link, link)) ? null : await _findDuplicate(link);
    if (!mounted) return;
    if (duplicate != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('This paper is already recorded'),
          content: Text('“${duplicate.title}” was added by ${duplicate.ownerName}. Saving it again may count it twice in NAAC / NBA reports.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Go back')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save anyway')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _files.commit();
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
        impactFactor: _type == 'Journal paper' ? double.tryParse(_if.text.trim()) : null,
        // Authors removed from the list by hand are not kept here either.
        authorDetails: _patent ? const [] : [for (final a in _details) if (_authors.text.contains(a.name)) a],
        attachments: _files.files,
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
    await RndDb.instance.deletePub(widget.existing!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: colouredAppBar(refresh: false, 
        title: widget.existing == null ? 'Add publication / patent' : 'Edit',
        colors: PageColors.publications,
        actions: [
          if (widget.existing != null) IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline)),
          TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white), onPressed: _save, child: const Text('Save')),
        ],
      ),
      body: Form(
        key: _key,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 48), children: [
          if (!_patent)
            Card(
              margin: const EdgeInsets.only(top: 8, bottom: 8),
              color: PageColors.publications[1].withValues(alpha: 0.10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 8, 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: TextField(
                      controller: _doi,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'DOI (fills the form for you)',
                        hintText: 'e.g. 10.1016/j.matpr.2024.01.123',
                      ),
                      onSubmitted: (_) => _fillFromDoi(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _looking ? null : _fillFromDoi,
                    icon: _looking
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_fix_high),
                    label: const Text('Fill'),
                  ),
                ]),
              ),
            ),
          if (!_patent && _duplicate != null)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.content_copy),
                title: const Text('This paper is already recorded'),
                subtitle: Text('Added by ${_duplicate!.ownerName}, ${_duplicate!.year}'),
              ),
            ),
          DropdownButtonFormField<String>(
            key: ValueKey('type-$_type'),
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
          if (!_patent && _details.isNotEmpty) _authorCard(),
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
          if (_type == 'Journal paper')
            TextFormField(
              controller: _if,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Journal impact factor (optional)', hintText: 'e.g. 4.632'),
              validator: (v) => (v == null || v.trim().isEmpty || double.tryParse(v.trim()) != null) ? null : 'Enter a number',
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
          _AttachmentSlot(
            label: _patent ? 'Patent filing proof / certificate' : 'Front page of the paper',
            help: 'PDF or photo of the first page, up to 5 MB',
            kind: _patent ? 'proof' : 'frontpage',
            draft: _files,
            department: _department,
            onChanged: () => setState(() {}),
          ),
        ]),
      ),
    );
  }
}

/// Opens the "Add publication / patent" form and saves what is entered.
Future<void> addPublication(BuildContext context) async {
  final saved = await Navigator.push<Publication>(
    context,
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _PubForm()),
  );
  if (saved == null) return;
  try {
    await RndDb.instance.savePub(saved);
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Publication saved.')));
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
  }
}

// ---------------------------------------------------------------- Get my papers

/// Finds the signed-in person's papers from their ORCID iD, shows which ones
/// are not in CoordiNet yet, and adds the ticked ones together.
class MyPapersScreen extends StatefulWidget {
  const MyPapersScreen({super.key});

  @override
  State<MyPapersScreen> createState() => _MyPapersScreenState();
}

class _MyPapersScreenState extends State<MyPapersScreen> {
  ResearchProfile? _profile;
  String _orcid = '';
  List<FoundPaper> _new = const [];
  final _ticked = <FoundPaper>{};
  int _already = 0;
  String _note = '';
  String? _error;
  bool _loading = true;
  String _adding = ''; // "Adding 2 of 5"; empty when nothing is being saved

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final profile = await ResearchDb.instance.load(Session.instance.current!.uid);
      final orcid = normalizeOrcid(profile?.orcid ?? '') ?? '';
      var found = const <FoundPaper>[];
      var note = '';
      var mine = const <Publication>[];
      if (orcid.isNotEmpty) {
        (found, note) = await findPapers(orcid, openAlexKey: await ResearchDb.instance.openAlexKey());
        mine = await RndDb.instance.myPubs();
      }
      final fresh = [
        for (final p in found)
          if (!mine.any((m) => samePaper(doiA: m.link, titleA: m.title, doiB: p.doi, titleB: p.title))) p
      ];
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _orcid = orcid;
        _note = note;
        _new = fresh;
        _already = found.length - fresh.length;
        _ticked
          ..clear()
          ..addAll(fresh.where((p) => p.onOrcid && _canAdd(p)));
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Without a DOI and a year there is not enough to record.
  bool _canAdd(FoundPaper p) => p.doi.isNotEmpty || p.year != null;

  Future<void> _openProfile() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ResearchProfileEditor(existing: _profile)));
    if (mounted) _search();
  }

  Future<void> _add() async {
    final messenger = ScaffoldMessenger.of(context);
    final me = Session.instance.current!;
    final list = [for (final p in _new) if (_ticked.contains(p)) p];
    setState(() => _adding = 'Adding 1 of ${list.length}');
    final dept = await AppDb.instance.myDepartment();
    var added = 0, noAuthors = 0;
    String? problem;
    for (var i = 0; i < list.length; i++) {
      final p = list[i];
      if (mounted) setState(() => _adding = 'Adding ${i + 1} of ${list.length}');
      try {
        // The DOI gives the authors, volume and pages. Without it, what was found is used.
        DoiInfo? d;
        if (p.doi.isNotEmpty) {
          try {
            d = await lookupDoi(p.doi);
          } catch (_) {}
        }
        final year = d?.year ?? p.year;
        if (year == null) throw 'the year is not given; add it by hand';
        await RndDb.instance
            .savePub(Publication(
              ownerUid: me.uid,
              ownerName: me.name,
              ownerCode: me.facultyCode,
              department: dept,
              type: d?.type ?? p.type,
              title: d != null && d.title.isNotEmpty ? d.title : p.title,
              authors: d?.authors ?? '',
              authorDetails: d?.authorList ?? const [],
              venue: d != null && d.venue.isNotEmpty ? d.venue : p.venue,
              year: year,
              number: d?.number ?? '',
              link: p.doi.isEmpty ? '' : 'https://doi.org/${p.doi}',
            ))
            .timeout(const Duration(seconds: 15), onTimeout: () {}); // offline: sent when the connection returns
        added++;
        if ((d?.authors ?? '').isEmpty) noAuthors++;
        if (mounted) {
          setState(() {
            _new = [for (final x in _new) if (!identical(x, p)) x];
            _ticked.remove(p);
            _already++;
          });
        }
      } catch (e) {
        problem ??= '“${p.title}”: $e';
      }
    }
    if (mounted) setState(() => _adding = '');
    messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 6),
      content: Text([
        problem == null ? '$added added.' : '$added added, ${list.length - added} not added. $problem',
        if (noAuthors > 0) '$noAuthors without authors: please type them.',
        if (added > 0) 'Open each one to fill in the indexing and impact factor and upload the front page.',
      ].join(' ')),
    ));
  }

  Widget _paperTile(FoundPaper p) => CheckboxListTile(
        controlAffinity: ListTileControlAffinity.leading,
        value: _ticked.contains(p),
        onChanged: _adding.isNotEmpty || !_canAdd(p)
            ? null
            : (v) => setState(() => v == true ? _ticked.add(p) : _ticked.remove(p)),
        title: Text(p.title),
        subtitle: Text([
          [p.type, if (p.year != null) '${p.year}', if (p.venue.isNotEmpty) p.venue].join(' • '),
          if (!p.onOrcid) 'Not on your ORCID page. Tick it only if it is yours.',
          if (p.doi.isEmpty) _canAdd(p) ? 'No DOI: you will need to type the authors.' : 'No DOI or year: add it by hand.',
        ].join('\n')),
      );

  @override
  Widget build(BuildContext context) {
    final busy = _adding.isNotEmpty;
    return PopScope(
      canPop: !busy, // finish saving first
      child: Scaffold(
        appBar: colouredAppBar(refresh: false, title: 'Get my papers', colors: PageColors.publications),
        bottomNavigationBar: _new.isEmpty || _loading
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton(
                    onPressed: busy || _ticked.isEmpty ? null : _add,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(busy ? _adding : 'Add ${_ticked.length} ${_ticked.length == 1 ? 'paper' : 'papers'}'),
                    ),
                  ),
                ),
              ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: _search, child: const Text('Try again')),
                      TextButton(onPressed: _openProfile, child: const Text('Open my research profile')),
                    ]),
                  )
                else if (_orcid.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(children: [
                      const Text('Add your ORCID iD to your research profile first. CoordiNet uses it to find your papers.',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: _openProfile, child: const Text('Open my research profile')),
                    ]),
                  )
                else ...[
                  ListTile(
                    title: const Text('Your ORCID'),
                    subtitle: Text(_orcid),
                    trailing: TextButton(onPressed: busy ? null : _search, child: const Text('Search again')),
                  ),
                  Card(
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: ListTile(
                      title: Text(_new.isEmpty ? 'No new papers' : '${_new.length} new'),
                      subtitle: Text(_new.isEmpty && _already == 0
                          ? 'Nothing was found. Add your papers to your ORCID page and make them public, then search again.'
                          : '$_already already in CoordiNet${_note.isEmpty ? '' : '\n$_note'}'),
                    ),
                  ),
                  for (final p in _new) _paperTile(p),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text('Papers, books and chapters are shown. Add patents by hand. '
                        'Tick only your own work. To search, the app sends your ORCID iD to orcid.org '
                        '(and OpenAlex, if the admin has set it up).'),
                  ),
                ],
              ]),
      ),
    );
  }
}
