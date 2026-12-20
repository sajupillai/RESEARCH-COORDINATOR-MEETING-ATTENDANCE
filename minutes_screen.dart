import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../db.dart';
import '../session.dart';
import 'page_banner.dart';

final _dt = DateFormat('EEEE, d MMMM yyyy, h:mm a');
final _d = DateFormat('d MMM yyyy');

/// Attendance of a meeting, split for the minutes.
class MinutesAttendance {
  final List<AttendanceEntry> present; // on time
  final List<AttendanceEntry> late;
  final List<Faculty> absent;
  const MinutesAttendance(this.present, this.late, this.absent);

  /// Present and late from the attendance; absent = invited but not marked.
  static Future<MinutesAttendance> load(Meeting m) async {
    final faculty = await AppDb.instance.allFaculty();
    final byCode = {for (final f in faculty) f.code: f};
    final att = [for (final e in await AppDb.instance.attendanceFor(m.id!)) e.withFaculty(byCode[e.code])];
    final marked = {for (final e in att) e.code};
    int byName(AttendanceEntry a, AttendanceEntry b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
    final expected = m.invitees.isEmpty
        ? faculty
        : [for (final c in m.invitees) byCode[c] ?? Faculty(code: c, name: c)];
    return MinutesAttendance(
      att.where((e) => e.status != 'Late').toList()..sort(byName),
      att.where((e) => e.status == 'Late').toList()..sort(byName),
      expected.where((f) => !marked.contains(f.code)).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    );
  }
}

/// A first draft: one section per agenda item.
MeetingMinutes draftMinutes(Meeting m) {
  final items = agendaItems(m.agenda);
  return MeetingMinutes(
    chair: '',
    items: items.isEmpty ? [const MinutesItem(title: 'General discussion')] : [for (final t in items) MinutesItem(title: t)],
    preparedBy: Session.instance.current?.name ?? '',
  );
}

String _names(Iterable<String> names) => names.isEmpty ? '—' : names.join(', ');

/// Plain-text minutes (saved on the meeting, and shared on WhatsApp).
String minutesText(Meeting m, MeetingMinutes mm, MinutesAttendance a) {
  final b = StringBuffer()
    ..writeln('MINUTES OF THE MEETING')
    ..writeln(m.title)
    ..writeln(_dt.format(m.start))
    ..write(m.venue.isEmpty ? '' : 'Venue: ${m.venue}\n')
    ..write(m.isOnline ? 'Mode: ${m.mode == 'hybrid' ? 'In person and online' : 'Online'}\n' : '')
    ..write(m.hostName.isEmpty ? '' : 'Convened by: ${m.hostName}\n');
  if (mm.chair.isNotEmpty) b.writeln('Chairperson: ${mm.chair}');
  final total = a.present.length + a.late.length + a.absent.length;
  b
    ..writeln()
    ..writeln('Attendance: ${a.present.length + a.late.length} of $total present')
    ..writeln('Present (${a.present.length}): ${_names(a.present.map((e) => e.name))}')
    ..writeln('Late (${a.late.length}): ${_names(a.late.map((e) => e.name))}')
    ..writeln('Absent (${a.absent.length}): ${_names(a.absent.map((f) => f.name))}')
    ..writeln();
  for (var i = 0; i < mm.items.length; i++) {
    final it = mm.items[i];
    b.writeln('${i + 1}. ${it.title}');
    if (it.discussion.isNotEmpty) b.writeln('   Discussion: ${it.discussion}');
    if (it.decision.isNotEmpty) b.writeln('   Decision: ${it.decision}');
    if (it.hasAction) b.writeln('   Action: ${it.actionName}${it.due == null ? '' : ', by ${_d.format(it.due!)}'}');
    b.writeln();
  }
  if (mm.otherMatters.isNotEmpty) {
    b
      ..writeln('Any other matters: ${mm.otherMatters}')
      ..writeln();
  }
  b.writeln('Prepared by ${mm.preparedBy.isEmpty ? '—' : mm.preparedBy}'
      '${mm.preparedAt == null ? '' : ' on ${_d.format(mm.preparedAt!)}'}');
  return b.toString().trimRight();
}

/// The built-in PDF font has only Western letters; replace the rest.
String _safe(String s) => s
    .replaceAll('–', '-')
    .replaceAll('—', '-')
    .replaceAll('’', "'")
    .replaceAll('‘', "'")
    .replaceAll('“', '"')
    .replaceAll('”', '"')
    .replaceAll('•', '-')
    .replaceAll(RegExp(r'[^\x09\x0A\x0D\x20-\x7E\xA0-\xFF]'), '?');

Future<List<int>> minutesPdf(Meeting m, MeetingMinutes mm, MinutesAttendance a) async {
  final doc = pw.Document(title: _safe('Minutes - ${m.title}'));
  const blue = PdfColor.fromInt(0xFF1E5AA8);
  const grey = PdfColor.fromInt(0xFF4A5568);
  pw.Widget label(String t) =>
      pw.Text(_safe(t), style: pw.TextStyle(fontSize: 9, color: grey, fontWeight: pw.FontWeight.bold));
  pw.Widget para(String t) => pw.Text(_safe(t), style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 2));
  final total = a.present.length + a.late.length + a.absent.length;

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(48, 44, 48, 44),
    footer: (ctx) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text('CoordiNet - Minutes of meeting', style: const pw.TextStyle(fontSize: 8, color: grey)),
      pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: grey)),
    ]),
    build: (ctx) => [
      pw.Text('MINUTES OF THE MEETING', style: pw.TextStyle(fontSize: 10, color: blue, fontWeight: pw.FontWeight.bold, letterSpacing: 1.5)),
      pw.SizedBox(height: 4),
      pw.Text(_safe(m.title), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 10),
      pw.Table(
        columnWidths: const {0: pw.FixedColumnWidth(90), 1: pw.FlexColumnWidth()},
        children: [
          for (final r in [
            ('Date and time', _dt.format(m.start)),
            if (m.venue.isNotEmpty) ('Venue', m.venue),
            if (m.isOnline) ('Mode', m.mode == 'hybrid' ? 'In person and online' : 'Online'),
            if (m.hostName.isNotEmpty) ('Convened by', m.hostName),
            if (mm.chair.isNotEmpty) ('Chairperson', mm.chair),
            ('Attendance', '${a.present.length + a.late.length} of $total present (${a.late.length} late, ${a.absent.length} absent)'),
          ])
            pw.TableRow(children: [
              pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 2), child: label(r.$1)),
              pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 2), child: para(r.$2)),
            ]),
        ],
      ),
      pw.Divider(color: PdfColors.grey400),
      label('PRESENT (${a.present.length})'),
      para(_names(a.present.map((e) => e.name))),
      pw.SizedBox(height: 6),
      label('LATE (${a.late.length})'),
      para(_names(a.late.map((e) => e.name))),
      pw.SizedBox(height: 6),
      label('ABSENT (${a.absent.length})'),
      para(_names(a.absent.map((f) => f.name))),
      pw.Divider(color: PdfColors.grey400),
      for (var i = 0; i < mm.items.length; i++)
        pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 10),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(_safe('${i + 1}. ${mm.items[i].title}'), style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: blue)),
            pw.SizedBox(height: 3),
            if (mm.items[i].discussion.isNotEmpty) ...[label('DISCUSSION'), para(mm.items[i].discussion), pw.SizedBox(height: 3)],
            if (mm.items[i].decision.isNotEmpty) ...[label('DECISION'), para(mm.items[i].decision), pw.SizedBox(height: 3)],
            if (mm.items[i].hasAction) ...[
              label('ACTION'),
              para('${mm.items[i].actionName}${mm.items[i].due == null ? '' : ' - by ${_d.format(mm.items[i].due!)}'}'),
            ],
            if (mm.items[i].discussion.isEmpty && mm.items[i].decision.isEmpty && !mm.items[i].hasAction) para('-'),
          ]),
        ),
      if (mm.otherMatters.isNotEmpty) ...[label('ANY OTHER MATTERS'), para(mm.otherMatters), pw.SizedBox(height: 10)],
      pw.SizedBox(height: 36),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        for (final who in ['Prepared by${mm.preparedBy.isEmpty ? '' : ': ${mm.preparedBy}'}', 'Chairperson${mm.chair.isEmpty ? '' : ': ${mm.chair}'}'])
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Container(width: 180, height: 0.8, color: PdfColors.grey600),
            pw.SizedBox(height: 4),
            pw.Text(_safe(who), style: const pw.TextStyle(fontSize: 9, color: grey)),
          ]),
      ]),
    ],
  ));
  return doc.save();
}

String _fileName(Meeting m) =>
    'Minutes_${DateFormat('yyyy-MM-dd').format(m.start)}_${m.title.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.pdf';

Future<void> shareMinutesPdf(Meeting m, MeetingMinutes mm, MinutesAttendance a) async {
  final bytes = await minutesPdf(m, mm, a);
  final name = _fileName(m);
  await SharePlus.instance.share(ShareParams(
    files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: 'application/pdf', name: name)],
    fileNameOverrides: [name],
    subject: 'Minutes - ${m.title}',
  ));
}

/// Coordinator: prepare, edit and share the minutes of one meeting.
class MinutesScreen extends StatefulWidget {
  final Meeting meeting;
  const MinutesScreen({super.key, required this.meeting});

  @override
  State<MinutesScreen> createState() => _MinutesScreenState();
}

class _MinutesScreenState extends State<MinutesScreen> {
  late MeetingMinutes _mm = widget.meeting.minutesDoc ?? draftMinutes(widget.meeting);
  MinutesAttendance? _att;
  List<Faculty> _faculty = const [];
  final _chair = TextEditingController();
  final _other = TextEditingController();
  final List<(TextEditingController, TextEditingController, TextEditingController)> _ctl = [];
  bool _busy = false;
  bool _fromAgenda = false;

  @override
  void initState() {
    super.initState();
    _fromAgenda = widget.meeting.minutesDoc == null;
    _chair.text = _mm.chair;
    _other.text = _mm.otherMatters;
    _syncControllers();
    MinutesAttendance.load(widget.meeting).then((a) {
      if (mounted) setState(() => _att = a);
    });
    AppDb.instance.allFaculty().then((f) {
      if (mounted) setState(() => _faculty = f);
    });
  }

  void _syncControllers() {
    for (final c in _ctl) {
      c.$1.dispose();
      c.$2.dispose();
      c.$3.dispose();
    }
    _ctl
      ..clear()
      ..addAll([
        for (final it in _mm.items)
          (
            TextEditingController(text: it.title),
            TextEditingController(text: it.discussion),
            TextEditingController(text: it.decision),
          ),
      ]);
  }

  @override
  void dispose() {
    _chair.dispose();
    _other.dispose();
    for (final c in _ctl) {
      c.$1.dispose();
      c.$2.dispose();
      c.$3.dispose();
    }
    super.dispose();
  }

  /// Current screen contents as minutes.
  MeetingMinutes _collect() => MeetingMinutes(
        chair: _chair.text.trim(),
        otherMatters: _other.text.trim(),
        preparedBy: Session.instance.current?.name ?? _mm.preparedBy,
        preparedAt: DateTime.now(),
        items: [
          for (var i = 0; i < _mm.items.length; i++)
            _mm.items[i].copyWith(
              title: _ctl[i].$1.text.trim(),
              discussion: _ctl[i].$2.text.trim(),
              decision: _ctl[i].$3.text.trim(),
            ),
        ].where((it) => it.title.isNotEmpty).toList(),
      );

  Future<void> _save({bool quiet = false}) async {
    final a = _att;
    if (a == null) return;
    setState(() => _busy = true);
    final mm = _collect();
    try {
      await AppDb.instance.saveMinutes(widget.meeting.id!, mm, minutesText(widget.meeting, mm, a));
      _mm = mm;
      if (mounted && !quiet) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Minutes saved. Everyone can see them on the meeting.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAction(int i) async {
    final it = _mm.items[i];
    String? code = it.actionCode;
    var name = it.actionName;
    DateTime? due = it.due;
    final other = TextEditingController(text: it.actionCode.isEmpty ? it.actionName : '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Action by'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: (code != null && _faculty.any((f) => f.code == code)) ? code : '',
                decoration: const InputDecoration(labelText: 'Faculty responsible'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('— none / other —')),
                  for (final f in _faculty) DropdownMenuItem(value: f.code, child: Text('${f.name} (${f.code})', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => set(() {
                  code = v ?? '';
                  final f = _faculty.where((x) => x.code == code);
                  name = f.isEmpty ? '' : f.first.name;
                }),
              ),
              if ((code ?? '').isEmpty)
                TextField(controller: other, decoration: const InputDecoration(labelText: 'Or type a name / committee')),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text(due == null ? 'No due date' : 'Due ${_d.format(due!)}'),
                trailing: due == null ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () => set(() => due = null)),
                onTap: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: due ?? DateTime.now().add(const Duration(days: 7)),
                    firstDate: DateTime.now().subtract(const Duration(days: 365)),
                    lastDate: DateTime.now().add(const Duration(days: 730)),
                  );
                  if (d != null) set(() => due = DateTime(d.year, d.month, d.day, 17));
                },
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final typed = other.text.trim();
    setState(() {
      _mm = MeetingMinutes(
        chair: _mm.chair,
        otherMatters: _mm.otherMatters,
        preparedBy: _mm.preparedBy,
        preparedAt: _mm.preparedAt,
        items: [
          for (var j = 0; j < _mm.items.length; j++)
            j == i
                ? _mm.items[j].copyWith(
                    actionCode: code ?? '',
                    actionName: (code ?? '').isEmpty ? typed : name,
                    due: due,
                    clearDue: due == null,
                  )
                : _mm.items[j],
        ],
      );
    });
  }

  void _addItem() {
    final cur = _collect();
    setState(() {
      _mm = MeetingMinutes(
        chair: cur.chair,
        otherMatters: cur.otherMatters,
        preparedBy: cur.preparedBy,
        items: [...cur.items, const MinutesItem(title: 'New item')],
      );
      _syncControllers();
    });
  }

  void _removeItem(int i) {
    final cur = _collect();
    final items = [...cur.items]..removeAt(i.clamp(0, cur.items.length - 1).toInt());
    setState(() {
      _mm = MeetingMinutes(chair: cur.chair, otherMatters: cur.otherMatters, preparedBy: cur.preparedBy, items: items);
      _syncControllers();
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.meeting;
    final a = _att;
    return Scaffold(
      appBar: colouredAppBar(
        title: 'Minutes of meeting',
        colors: const [Color(0xFF5D4037), Color(0xFF8D6E63)],
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Share',
            icon: const Icon(Icons.share),
            enabled: a != null && !_busy,
            onSelected: (v) async {
              await _save(quiet: true);
              final mm = _mm;
              if (v == 'pdf') {
                await shareMinutesPdf(m, mm, a!);
              } else {
                await SharePlus.instance.share(ShareParams(text: minutesText(m, mm, a!), subject: 'Minutes - ${m.title}'));
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'pdf', child: ListTile(leading: Icon(Icons.picture_as_pdf), title: Text('Share as PDF'))),
              PopupMenuItem(value: 'text', child: ListTile(leading: Icon(Icons.chat), title: Text('Share as text (WhatsApp)'))),
            ],
          ),
          TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white), onPressed: (a == null || _busy) ? null : _save, child: const Text('Save')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 80), children: [
        Text(m.title, style: Theme.of(context).textTheme.titleLarge),
        Text([_dt.format(m.start), if (m.venue.isNotEmpty) m.venue].join('  •  ')),
        if (_fromAgenda)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
            child: Text(m.agenda.trim().isEmpty
                ? 'This meeting has no agenda, so the draft has one "General discussion" item. Add items below.'
                : 'Draft made from the agenda: ${_mm.items.length} item${_mm.items.length == 1 ? '' : 's'}. Fill in what was discussed and decided, then Save.'),
          ),
        const SizedBox(height: 8),
        TextField(controller: _chair, decoration: const InputDecoration(labelText: 'Chairperson')),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: a == null
                ? const Row(children: [SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 12), Text('Loading attendance…')])
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Attendance (filled in automatically)', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text('Present: ${a.present.length}   Late: ${a.late.length}   Absent: ${a.absent.length}'),
                    if (a.absent.isNotEmpty)
                      Text('Absent: ${_names(a.absent.map((f) => f.name))}', style: const TextStyle(color: Colors.grey, fontSize: 13)),
                  ]),
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < _mm.items.length && i < _ctl.length; i++)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  CircleAvatar(radius: 14, child: Text('${i + 1}', style: const TextStyle(fontSize: 13))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _ctl[i].$1,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                      decoration: const InputDecoration(border: InputBorder.none, hintText: 'Agenda item'),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Remove item', onPressed: () => _removeItem(i)),
                ]),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Column(children: [
                    TextField(
                      controller: _ctl[i].$2,
                      minLines: 1,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(labelText: 'Discussion'),
                    ),
                    TextField(
                      controller: _ctl[i].$3,
                      minLines: 1,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(labelText: 'Decision'),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: const Icon(Icons.assignment_ind_outlined),
                      title: Text(_mm.items[i].hasAction ? 'Action by ${_mm.items[i].actionName}' : 'Add action (who and by when)'),
                      subtitle: _mm.items[i].due == null ? null : Text('Due ${_d.format(_mm.items[i].due!)}'),
                      trailing: const Icon(Icons.edit, size: 18),
                      onTap: () => _pickAction(i),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        OutlinedButton.icon(onPressed: _addItem, icon: const Icon(Icons.add), label: const Text('Add item')),
        const SizedBox(height: 12),
        TextField(
          controller: _other,
          minLines: 2,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Any other matters (optional)'),
        ),
        const SizedBox(height: 8),
        const Text('Faculty named in an action get a reminder in their 🔔 bell.', style: TextStyle(color: Colors.grey, fontSize: 12)),
      ]),
    );
  }
}
