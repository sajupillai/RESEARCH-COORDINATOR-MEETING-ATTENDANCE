import 'package:flutter/material.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../qr_parser.dart';
import 'account_screen.dart';
import 'notifications_screen.dart';
import 'dept_filter.dart';
import 'photo_widgets.dart';
import 'history_screen.dart';
import 'id_widgets.dart';
import 'page_banner.dart';

class FacultyTab extends StatefulWidget {
  const FacultyTab({super.key});

  @override
  State<FacultyTab> createState() => FacultyTabState();
}

class FacultyTabState extends State<FacultyTab> {
  // Live list: changes made on any coordinator's phone appear here at once.
  late final Stream<List<Faculty>> _stream = AppDb.instance.facultyStream();
  String _search = '';
  String _dept = 'All';

  Future<void> _addOrEdit([Faculty? f]) async {
    final res = await showFacultyForm(context, existing: f);
    if (res == null) return;
    await AppDb.instance.saveFaculty(res);
  }

  Future<void> _delete(Faculty f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete faculty?'),
        content: Text('Delete ${f.name} (${f.code}) from the list?\nPast attendance records are kept.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await AppDb.instance.deleteFaculty(f.code);
  }

  Future<void> _import() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import faculty list'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Paste rows from Excel / Google Sheets / CSV.\nColumns: Faculty Code, Name, Department, Phone'),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              maxLines: 10,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'FAC1001,Dr. Anita Rao,CSE,9876543210\nFAC1002,Dr. Ravi Kumar,ECE,',
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Import')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;
    final list = parseFacultyCsv(text);
    final n = await AppDb.instance.importFaculty(list);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Imported $n faculty')));
  }

  Future<void> _export() async {
    final all = await AppDb.instance.allFaculty();
    await shareCsv('Faculty_List.csv', [
      ['Faculty Code', 'Name', 'Department', 'Phone'],
      for (final f in all) [f.code, f.name, f.department, f.phone],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Faculty>>(
      stream: _stream,
      builder: (context, snap) {
        final all = snap.data ?? const <Faculty>[];
        final depts = departmentsOf(all);
        if (!depts.contains(_dept)) _dept = 'All';
        final list = all.where((f) => f.matches(_search) && inDept(f.department, _dept)).toList();
        return Scaffold(
          appBar: colouredAppBar(
            title: 'Faculty (${all.length})',
            colors: PageColors.faculty,
            actions: [
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'import' => _import(),
                  'depts' => Navigator.push(context, MaterialPageRoute(builder: (_) => const DepartmentsScreen())),
                  _ => _export(),
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'import', child: Text('Import list (paste CSV)')),
                  PopupMenuItem(value: 'export', child: Text('Export list')),
                  PopupMenuItem(value: 'depts', child: Text('Departments')),
                ],
              ),
              const NotificationBell(),
          const AccountButton(),
              const SizedBox(width: 8),
            ],
          ),
          floatingActionButton: FloatingActionButton(
            onPressed: () => _addOrEdit(),
            tooltip: 'Add faculty',
            child: const Icon(Icons.person_add),
          ),
          body: Column(children: [
            PageBanner(
              icon: Icons.badge,
              colors: PageColors.faculty,
              text: 'The faculty list used for ID-card scanning and invitations. Add, edit or import faculty, and set photos.',
              figures: [
                ('${all.length}', 'faculty'),
                ('${depts.where((d) => d != 'All').length}', 'departments'),
                ('${all.where((f) => f.phone.isNotEmpty).length}', 'with phone'),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search code, name or department',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            DeptFilter(departments: depts, selected: _dept, onChanged: (d) => setState(() => _dept = d)),
            Expanded(
              child: snap.hasError
                  ? Center(child: Text('Could not load faculty: ${snap.error}'))
                  : !snap.hasData
                      ? const Center(child: CircularProgressIndicator())
                      : list.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Text(
                                    all.isEmpty
                                        ? 'No faculty yet.\nTap + to add one, or ⋮ → Import list to paste many at once.'
                                        : 'No match for "$_search".',
                                    textAlign: TextAlign.center),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 80),
                              itemCount: list.length,
                              itemBuilder: (_, i) {
                                final f = list[i];
                                return ListTile(
                                  leading: FacultyAvatar(code: f.code, name: f.name),
                                  title: Text(f.name),
                                  subtitle:
                                      Text([f.code, if (f.department.isNotEmpty) f.department].join('  •  ')),
                                  onTap: () => _addOrEdit(f),
                                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                                    IconButton(
                                      icon: const Icon(Icons.history),
                                      tooltip: 'Attendance history',
                                      onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (_) => HistoryScreen(facultyCode: f.code))),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline),
                                      tooltip: 'Delete',
                                      onPressed: () => _delete(f),
                                    ),
                                  ]),
                                );
                              },
                            ),
            ),
          ]),
        );
      },
    );
  }
}

/// Add / edit faculty. [presetCode] pre-fills the code (used after scanning an unknown card).
Future<Faculty?> showFacultyForm(BuildContext context, {Faculty? existing, String? presetCode}) {
  return showDialog<Faculty>(
    context: context,
    builder: (_) => _FacultyForm(existing: existing, presetCode: presetCode),
  );
}

class _FacultyForm extends StatefulWidget {
  final Faculty? existing;
  final String? presetCode;
  const _FacultyForm({this.existing, this.presetCode});

  @override
  State<_FacultyForm> createState() => _FacultyFormState();
}

class _FacultyFormState extends State<_FacultyForm> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController _code, _name, _dept, _phone, _barcode;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _code = TextEditingController(text: e?.code ?? widget.presetCode ?? '');
    _name = TextEditingController(text: e?.name ?? '');
    _dept = TextEditingController(text: e?.department ?? '');
    _phone = TextEditingController(text: e?.phone ?? '');
    _barcode = TextEditingController(text: e?.barcode ?? '');
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _dept.dispose();
    _phone.dispose();
    _barcode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return AlertDialog(
      title: Text(editing ? 'Edit faculty' : 'Add faculty'),
      content: Form(
        key: _key,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (editing)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  FacultyAvatar(code: widget.existing!.code, name: widget.existing!.name, radius: 32),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final has = await AppDb.instance.getPhoto(widget.existing!.code) != null;
                        if (context.mounted) await pickFacultyPhoto(context, widget.existing!.code, hasPhoto: has);
                      },
                      icon: const Icon(Icons.add_a_photo),
                      label: const Text('Photo'),
                    ),
                  ),
                ]),
              ),
            TextFormField(
              controller: _code,
              enabled: !editing, // code is the key; delete & re-add to change it
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Faculty code (as on ID card barcode)'),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            DepartmentField(
              value: _dept.text,
              allowNew: true,
              required: false,
              onChanged: (v) => setState(() => _dept.text = v),
            ),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone (optional)'),
            ),
            TextFormField(
              controller: _barcode,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'ID card barcode (if not the code)',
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
                  final v = _barcode.text.trim().isNotEmpty ? _barcode.text.trim() : normalizeCode(_code.text);
                  if (v.isEmpty) return;
                  showBarcodeSheet(context, name: _name.text.trim().isEmpty ? v : _name.text.trim(), value: v);
                },
              ),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (!_key.currentState!.validate()) return;
            Navigator.pop(
              context,
              Faculty(
                code: normalizeCode(_code.text),
                name: _name.text.trim(),
                department: _dept.text.trim(),
                phone: _phone.text.trim(),
                barcode: _barcode.text.trim(),
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}


/// Admin: the list of departments. New ones appear at once in sign-up,
/// the faculty form and the user editor.
class DepartmentsScreen extends StatelessWidget {
  const DepartmentsScreen({super.key});

  Future<String?> _ask(BuildContext context, String title, [String initial = '']) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.characters),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: colouredAppBar(title: 'Departments', colors: PageColors.faculty),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('Add department'),
        onPressed: () async {
          final n = await _ask(context, 'New department');
          if (n != null && n.isNotEmpty) await AppDb.instance.addDepartment(n);
        },
      ),
      body: StreamBuilder<List<Faculty>>(
        stream: AppDb.instance.facultyStream(),
        builder: (context, fs) => StreamBuilder<List<String>>(
          stream: AppDb.instance.departmentsStream(),
          builder: (context, snap) {
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final names = snap.data!;
            final count = <String, int>{};
            for (final f in fs.data ?? const <Faculty>[]) {
              count[f.department.trim()] = (count[f.department.trim()] ?? 0) + 1;
            }
            return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
              PageBanner(
                icon: Icons.apartment,
                colors: PageColors.faculty,
                text: 'Departments offered when creating accounts and adding faculty. A new department can be used straight away.',
                figures: [('${names.length}', 'departments'), ('${fs.data?.length ?? 0}', 'faculty')],
              ),
              for (final n in names)
                ListTile(
                  leading: colouredIcon(Icons.apartment, PageColors.faculty.first),
                  title: Text(n),
                  subtitle: Text('${count[n] ?? 0} faculty'),
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) async {
                      final messenger = ScaffoldMessenger.of(context);
                      if (v == 'rename') {
                        final to = await _ask(context, 'Rename $n', n);
                        if (to == null || to.isEmpty || to == n) return;
                        final moved = await AppDb.instance.renameDepartment(n, to);
                        messenger.showSnackBar(SnackBar(content: Text('Renamed. $moved faculty moved to $to.')));
                      } else {
                        if ((count[n] ?? 0) > 0) {
                          messenger.showSnackBar(SnackBar(content: Text('$n still has ${count[n]} faculty. Move them first.')));
                          return;
                        }
                        await AppDb.instance.removeDepartment(n);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(value: 'remove', child: Text('Remove')),
                    ],
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}
