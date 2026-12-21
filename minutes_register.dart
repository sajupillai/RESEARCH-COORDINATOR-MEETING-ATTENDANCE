import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../db.dart';
import '../institution.dart';
import '../session.dart';
import '../csv_utils.dart';
import 'letterhead_screen.dart';
import 'meeting_detail_screen.dart';
import 'minutes_screen.dart';
import 'page_banner.dart';

const _maroon = Color(0xFF7B1E3A);
const _registerColors = [Color(0xFF5D4037), Color(0xFF8D6E63)];

/// All minutes this user can see, searchable by meeting type, reference
/// number and date. Tap one to open the letterhead PDF.
class MinutesRegisterScreen extends StatefulWidget {
  const MinutesRegisterScreen({super.key});

  @override
  State<MinutesRegisterScreen> createState() => _MinutesRegisterScreenState();
}

class _MinutesRegisterScreenState extends State<MinutesRegisterScreen> {
  late final Stream<List<Meeting>> _stream = AppDb.instance.meetingsStream();
  String _type = 'all';
  String _search = '';
  DateTimeRange? _range;
  String _year = 'All'; // academic year, June–May
  List<Meeting> _shown = const [];

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _range,
    );
    if (r != null) setState(() => _range = r);
  }

  Future<void> _open(Meeting m) async {
    final messenger = ScaffoldMessenger.of(context);
    final mm = m.minutesDoc;
    if (mm == null) {
      // Older minutes typed as plain text: show them on the meeting screen.
      await Navigator.push(context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: m.id!)));
      return;
    }
    try {
      final a = await MinutesAttendance.load(m);
      await shareMinutesPdf(m, mm, a);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not open the minutes: $e')));
    }
  }

  /// Excel (CSV) register for NBA / NAAC files.
  Future<void> _exportCsv(List<Meeting> list) async {
    final f = DateFormat('dd.MM.yyyy');
    final t = DateFormat('h:mm a');
    await shareCsv('Minutes_register_${_year == 'All' ? 'all' : _year}.csv', [
      ['S.No', 'Reference No.', 'Academic year', 'Date', 'Time', 'Meeting type', 'Title', 'Venue / mode', 'Convened by',
          'Chairperson', 'Invited', 'Present', 'Attendance %', 'Agenda items', 'Action items', 'Actions completed', 'Handwritten pages'],
      for (var i = 0; i < list.length; i++)
        () {
          final m = list[i];
          final items = m.minutesDoc?.items ?? const <MinutesItem>[];
          final actions = items.where((x) => x.hasAction);
          return [
            i + 1,
            m.minutesRef,
            academicYear(m.start),
            f.format(m.start),
            '${t.format(m.start)} - ${t.format(m.end)}',
            meetingType(m.type).label,
            m.title,
            [if (m.venue.isNotEmpty) m.venue, if (m.isOnline) 'Online'].join(' / '),
            m.hostName,
            m.minutesDoc?.chair ?? '',
            m.invitees.length,
            m.presentCount,
            m.invitees.isEmpty ? '' : (m.presentCount * 100 / m.invitees.length).toStringAsFixed(0),
            items.length,
            actions.length,
            actions.where((x) => x.done).length,
            m.minutesFiles.length,
          ];
        }(),
    ]);
  }

  /// Action Taken Report on the letterhead: every action from the minutes
  /// shown, with responsible person, due date and status.
  Future<void> _atr(List<Meeting> list) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final (header, footer) = await currentLetterhead();
      final f = DateFormat('dd.MM.yyyy');
      final rows = <(Meeting, MinutesItem)>[
        for (final m in list.reversed)
          for (final it in m.minutesDoc?.items ?? const <MinutesItem>[])
            if (it.hasAction) (m, it),
      ];
      final done = rows.where((r) => r.$2.done).length;
      const shade = PdfColor.fromInt(0xFFF1F3F6);
      pw.Widget cell(String t, {bool bold = false}) => pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: pw.Text(t.replaceAll(RegExp(r'[^\x09\x0A\x0D\x20-\x7E\xA0-\xFF]'), '?'),
                style: pw.TextStyle(fontSize: 8.5, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
          );
      final doc = pw.Document(title: 'Action Taken Report');
      doc.addPage(letterheadPages(
        header: header,
        footer: footer,
        build: (ctx) => [
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            pw.Text(_year == 'All' ? 'All academic years' : 'Academic year $_year',
                style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
            pw.Text(f.format(DateTime.now()), style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
          ]),
          pw.SizedBox(height: 10),
          pw.Center(
            child: pw.Text('ACTION TAKEN REPORT',
                style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, decoration: pw.TextDecoration.underline)),
          ),
          pw.SizedBox(height: 4),
          pw.Center(
            child: pw.Text(
                '${_type == 'all' ? 'All meeting types' : meetingType(_type).label}  -  ${rows.length} actions, $done completed, ${rows.length - done} pending',
                style: const pw.TextStyle(fontSize: 10)),
          ),
          pw.SizedBox(height: 10),
          if (rows.isEmpty)
            pw.Text('No action items recorded in these minutes.')
          else
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
              columnWidths: const {
                0: pw.FixedColumnWidth(24),
                1: pw.FixedColumnWidth(78),
                2: pw.FlexColumnWidth(3),
                3: pw.FlexColumnWidth(1.6),
                4: pw.FixedColumnWidth(52),
                5: pw.FlexColumnWidth(1.6),
              },
              children: [
                pw.TableRow(decoration: const pw.BoxDecoration(color: shade), children: [
                  cell('S.No', bold: true),
                  cell('Ref. No. / Date', bold: true),
                  cell('Decision / action', bold: true),
                  cell('Responsible', bold: true),
                  cell('Due', bold: true),
                  cell('Status / action taken', bold: true),
                ]),
                for (var i = 0; i < rows.length; i++)
                  pw.TableRow(children: [
                    cell('${i + 1}'),
                    cell('${rows[i].$1.minutesRef.isEmpty ? '-' : rows[i].$1.minutesRef}\n${f.format(rows[i].$1.start)}'),
                    cell(rows[i].$2.decision.isNotEmpty ? rows[i].$2.decision : rows[i].$2.title),
                    cell(rows[i].$2.actionName),
                    cell(rows[i].$2.due == null ? '-' : f.format(rows[i].$2.due!)),
                    cell(rows[i].$2.done ? 'Completed${rows[i].$2.doneNote.isEmpty ? '' : ': ${rows[i].$2.doneNote}'}' : 'Pending'),
                  ]),
              ],
            ),
          pw.SizedBox(height: 44),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            for (final who in ['Coordinator', 'IQAC Coordinator', 'Principal'])
              pw.Column(children: [
                pw.Container(width: 130, height: 0.8, color: PdfColors.grey700),
                pw.SizedBox(height: 4),
                pw.Text(who, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
              ]),
          ]),
        ],
      ));
      final bytes = Uint8List.fromList(await doc.save());
      await Printing.sharePdf(bytes: bytes, filename: 'Action_Taken_Report_${_year == 'All' ? 'all' : _year}.pdf');
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not make the report: $e')));
    }
  }

  Future<void> _editCodes() async {
    final codes = await AppDb.instance.minutesCodes();
    if (!mounted) return;
    final prefix = TextEditingController(text: codes.prefix);
    final ctl = {for (final t in kMeetingTypes) t.id: TextEditingController(text: codes.tagFor(t.id))};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reference number codes'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Each meeting type has its own series: PREFIX/TAG/001, 002, … '
                  'Changing a tag starts a new series for that tag.', style: TextStyle(fontSize: 13)),
              TextField(controller: prefix, decoration: const InputDecoration(labelText: 'Prefix (e.g. KIT)')),
              for (final t in kMeetingTypes)
                TextField(controller: ctl[t.id], decoration: InputDecoration(labelText: t.label)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    String clean(String v) => v.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');
    try {
      await AppDb.instance.saveMinutesCodes(MinutesCodes(
        prefix: clean(prefix.text).isEmpty ? 'KIT' : clean(prefix.text),
        tags: {for (final e in ctl.entries) e.key: clean(e.value.text).isEmpty ? kDefaultMinutesTags[e.key]! : clean(e.value.text)},
      ));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Codes saved. New minutes will use them.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = Session.instance.current?.isAdmin ?? false;
    final fmt = DateFormat('dd.MM.yyyy');
    return Scaffold(
      appBar: colouredAppBar(
        title: 'Minutes register',
        colors: _registerColors,
        actions: [
          IconButton(onPressed: () => _exportCsv(_shown), icon: const Icon(Icons.table_view), tooltip: 'Export register (Excel)'),
          IconButton(onPressed: () => _atr(_shown), icon: const Icon(Icons.fact_check), tooltip: 'Action Taken Report'),
          if (admin) IconButton(onPressed: _editCodes, icon: const Icon(Icons.tag), tooltip: 'Reference number codes'),
          if (admin)
            IconButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LetterheadScreen())),
              icon: const Icon(Icons.article),
              tooltip: 'Letterhead',
            ),
        ],
      ),
      body: StreamBuilder<List<Meeting>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Could not load: ${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final all = [for (final m in snap.data!) if (m.hasMinutes) m]
            ..sort((a, b) => b.start.compareTo(a.start));
          final q = _search.trim().toLowerCase();
          final list = [
            for (final m in all)
              if ((_type == 'all' || m.type == _type) &&
                  (q.isEmpty ||
                      m.minutesRef.toLowerCase().contains(q) ||
                      m.title.toLowerCase().contains(q) ||
                      m.hostName.toLowerCase().contains(q)) &&
                  (_year == 'All' || academicYear(m.start) == _year) &&
                  (_range == null ||
                      (!m.start.isBefore(_range!.start) && m.start.isBefore(_range!.end.add(const Duration(days: 1))))))
                m
          ];
          _shown = list;
          final years = ['All', ...({for (final m in all) academicYear(m.start)}.toList()..sort((a, b) => b.compareTo(a)))];
          final actionsOpen = list.fold<int>(0, (n, m) => n + (m.minutesDoc?.items.where((i) => i.hasAction && !i.done).length ?? 0));
          final numbered = all.where((m) => m.minutesRef.isNotEmpty).length;
          final thisYear = all.where((m) => m.start.year == DateTime.now().year).length;
          return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            PageBanner(
              icon: Icons.description,
              colors: _registerColors,
              text: 'Minutes of every meeting you can see, on the ${InstitutionDb.instance.current.value.letterheadLabel} with a reference number. '
                  'Search by reference number or title, filter by meeting type and date.',
              figures: [
                ('${all.length}', 'minutes'),
                ('$numbered', 'with reference no.'),
                ('$thisYear', 'this year'),
                ('$actionsOpen', 'actions pending'),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Reference no. (e.g. KIT/HOD-F/004) or title',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            if (years.length > 2)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(children: [
                  for (final y in years)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        avatar: y == 'All' ? null : const Icon(Icons.school, size: 16),
                        label: Text(y == 'All' ? 'All years' : 'AY $y'),
                        selected: _year == y,
                        onSelected: (_) => setState(() => _year = y),
                      ),
                    ),
                ]),
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(children: [
                for (final t in [('all', 'All types'), for (final x in kMeetingTypes) (x.id, x.label)])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: Text(t.$2), selected: _type == t.$1, onSelected: (_) => setState(() => _type = t.$1)),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                OutlinedButton.icon(
                  onPressed: _pickRange,
                  icon: const Icon(Icons.date_range, size: 18),
                  label: Text(_range == null ? 'Any date' : '${fmt.format(_range!.start)} – ${fmt.format(_range!.end)}'),
                ),
                if (_range != null)
                  IconButton(onPressed: () => setState(() => _range = null), icon: const Icon(Icons.close), tooltip: 'Clear dates'),
                const Spacer(),
                Text('${list.length} shown', style: const TextStyle(color: Colors.grey)),
              ]),
            ),
            const Divider(),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('No minutes match. Minutes appear here once the host saves them.', textAlign: TextAlign.center),
              ),
            for (final m in list)
              ListTile(
                leading: colouredIcon(Icons.description, _maroon),
                title: Text(m.minutesRef.isEmpty ? m.title : m.minutesRef,
                    style: TextStyle(fontWeight: FontWeight.w600, color: m.minutesRef.isEmpty ? null : _maroon)),
                subtitle: Text([
                  if (m.minutesRef.isNotEmpty) m.title,
                  '${fmt.format(m.start)}  •  ${meetingType(m.type).label}',
                  if (m.hostName.isNotEmpty) 'Host: ${m.hostName}',
                ].join('\n')),
                isThreeLine: true,
                trailing: IconButton(
                  icon: const Icon(Icons.open_in_new),
                  tooltip: 'Open meeting',
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: m.id!))),
                ),
                onTap: () => _open(m),
              ),
          ]);
        },
      ),
    );
  }
}
