import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:xml/xml.dart';

import '../db.dart';
import 'page_banner.dart';

// ---------------------------------------------------------------------------
// Import funding calls from an Excel (.xlsx) or CSV file.
//
// Expected columns (any order, names are matched loosely):
//   Agency | Scheme | Deadline | Link | Amount | Notes
// Deadline can be a real Excel date, a typed date (31-12-2026, 31.12.2026,
// 31/12/2026, 22 December 2026, Jan. 20, 2027, 31st Jan 2027), a range
// ("20.04.2027 to 23-09-2027" -> the last date), or text such as
// "Throughout the year" / "Open" / "Rolling" for calls with no fixed date.
// ---------------------------------------------------------------------------

/// Opens the file picker, reads the file and shows the preview screen.
Future<void> importFundingCalls(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final PlatformFile? file;
  try {
    file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['xlsx', 'csv']);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Could not open the file picker: $e')));
    return;
  }
  if (file == null || !context.mounted) return;

  final List<List<String>> table;
  try {
    final bytes = await file.readAsBytes();
    table = file.name.toLowerCase().endsWith('.csv') ? readCsvTable(bytes) : readXlsxTable(bytes);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Could not read "${file.name}": $e')));
    return;
  }

  final parsed = parseFundingTable(table);
  if (parsed.error != null) {
    messenger.showSnackBar(SnackBar(content: Text(parsed.error!), duration: const Duration(seconds: 6)));
    return;
  }
  if (!context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => _ImportPreview(fileName: file!.name, rows: parsed.rows)),
  );
}

// ---------------- reading files ----------------

/// Reads the first worksheet of an .xlsx file into rows of text.
/// Dates stored as Excel serial numbers come back as "#serial:<number>".
List<List<String>> readXlsxTable(Uint8List bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? text(String name) {
    final f = zip.findFile(name);
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  // Shared strings (most text cells point into this list).
  final shared = <String>[];
  final ss = text('xl/sharedStrings.xml');
  if (ss != null) {
    for (final si in XmlDocument.parse(ss).findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }

  // Which cell styles are dates? (number formats 14-22, 45-47 or custom with d/m/y)
  final dateStyles = <int>{};
  final st = text('xl/styles.xml');
  if (st != null) {
    final doc = XmlDocument.parse(st);
    final custom = <int, String>{
      for (final n in doc.findAllElements('numFmt'))
        int.tryParse(n.getAttribute('numFmtId') ?? '') ?? -1: (n.getAttribute('formatCode') ?? '').toLowerCase(),
    };
    final xfs = doc.findAllElements('cellXfs').expand((e) => e.findElements('xf')).toList();
    for (var i = 0; i < xfs.length; i++) {
      final id = int.tryParse(xfs[i].getAttribute('numFmtId') ?? '') ?? 0;
      final code = custom[id] ?? '';
      final isDate = (id >= 14 && id <= 22) ||
          (id >= 45 && id <= 47) ||
          (code.isNotEmpty && RegExp(r'[dy]').hasMatch(code.replaceAll(RegExp(r'"[^"]*"|\[[^\]]*\]'), '')));
      if (isDate) dateStyles.add(i);
    }
  }

  // First sheet.
  final sheetName = zip.files
      .map((f) => f.name)
      .where((n) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(n))
      .toList()
    ..sort((a, b) => int.parse(RegExp(r'\d+').allMatches(a).last[0]!)
        .compareTo(int.parse(RegExp(r'\d+').allMatches(b).last[0]!)));
  if (sheetName.isEmpty) throw 'No worksheet found';
  final sheet = XmlDocument.parse(text(sheetName.first)!);

  final rows = <List<String>>[];
  for (final row in sheet.findAllElements('row')) {
    final cells = <int, String>{};
    for (final c in row.findElements('c')) {
      final ref = c.getAttribute('r') ?? '';
      final col = _colIndex(ref);
      final type = c.getAttribute('t');
      final v = c.getElement('v')?.innerText ?? '';
      String value;
      if (type == 's') {
        final i = int.tryParse(v);
        value = (i != null && i < shared.length) ? shared[i] : '';
      } else if (type == 'inlineStr') {
        value = c.findAllElements('t').map((t) => t.innerText).join();
      } else if (type == 'str' || type == 'b' || type == 'e') {
        value = v;
      } else {
        final style = int.tryParse(c.getAttribute('s') ?? '') ?? 0;
        value = (dateStyles.contains(style) && v.isNotEmpty) ? '#serial:$v' : v;
      }
      cells[col < 0 ? cells.length : col] = value;
    }
    if (cells.isEmpty) continue;
    final maxCol = cells.keys.reduce((a, b) => a > b ? a : b);
    rows.add([for (var i = 0; i <= maxCol; i++) cells[i] ?? '']);
  }
  return rows;
}

int _colIndex(String ref) {
  final letters = RegExp(r'^[A-Z]+').firstMatch(ref)?[0];
  if (letters == null) return -1;
  var n = 0;
  for (final ch in letters.codeUnits) {
    n = n * 26 + (ch - 64);
  }
  return n - 1;
}

/// Reads a CSV (comma, semicolon or tab separated; quoted fields allowed).
List<List<String>> readCsvTable(Uint8List bytes) {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('﻿')) text = text.substring(1);
  final firstLine = text.split('\n').first;
  final sep = firstLine.contains('\t') ? '\t' : (firstLine.split(';').length > firstLine.split(',').length ? ';' : ',');
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == sep) {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  row.add(cell.toString());
  if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
  return rows;
}

// ---------------- understanding the table ----------------

class ImportRow {
  final int line; // row number in the file
  final FundingCall? call;
  final String problem; // why it cannot be imported ('' = fine)
  final String rawDeadline;
  ImportRow(this.line, this.call, this.problem, this.rawDeadline);
}

class ParsedTable {
  final List<ImportRow> rows;
  final String? error;
  ParsedTable(this.rows, [this.error]);
}

String _clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Finds the heading row and the columns, then turns each row into a call.
ParsedTable parseFundingTable(List<List<String>> table) {
  int? headerAt;
  final cols = <String, int>{};
  for (var r = 0; r < table.length && r < 10; r++) {
    final found = <String, int>{};
    for (var c = 0; c < table[r].length; c++) {
      final h = table[r][c].toLowerCase();
      if (h.isEmpty) continue;
      String? key;
      if (RegExp(r'deadline|last date|due date|closing|end date|last day').hasMatch(h)) {
        key = 'deadline';
      } else if (RegExp(r'link|url|website|reference').hasMatch(h)) {
        key = 'link';
      } else if (RegExp(r'amount|budget|grant size|quantum|funding support').hasMatch(h)) {
        key = 'amount';
      } else if (RegExp(r'agency|ministry|organi[sz]ation|funder|funding body|department').hasMatch(h)) {
        key = 'agency';
      } else if (RegExp(r'scheme|title|call|programme|program|name|proposal').hasMatch(h)) {
        key = 'title';
      } else if (RegExp(r'note|remark|eligib|detail|description|comment').hasMatch(h)) {
        key = 'notes';
      }
      if (key != null && !found.containsKey(key)) found[key] = c;
    }
    if (found.containsKey('title') && found.containsKey('deadline')) {
      headerAt = r;
      cols.addAll(found);
      break;
    }
  }
  if (headerAt == null) {
    return ParsedTable(const [],
        'Could not find the headings. The first rows need columns named like "Scheme" and "Deadline" '
        '(also "Agency", "Link", "Notes").');
  }

  String at(List<String> row, String key) {
    final i = cols[key];
    return (i == null || i >= row.length) ? '' : row[i];
  }

  final out = <ImportRow>[];
  for (var r = headerAt + 1; r < table.length; r++) {
    final row = table[r];
    if (row.every((c) => c.trim().isEmpty)) continue;
    final title = _clean(at(row, 'title'));
    final rawDeadline = _clean(at(row, 'deadline'));
    if (title.isEmpty) {
      out.add(ImportRow(r + 1, null, 'No scheme name', rawDeadline));
      continue;
    }
    final d = parseDeadline(rawDeadline);
    if (d.unreadable) {
      out.add(ImportRow(r + 1, null, 'Could not read the deadline "$rawDeadline"', rawDeadline));
      continue;
    }
    var link = _clean(at(row, 'link')).replaceAll(' ', '');
    link = link.replaceFirst(RegExp(r'^chrome-extension://[a-z]+/'), '');
    if (link.isNotEmpty && !link.startsWith('http')) link = '';
    final notes = [d.note, _clean(at(row, 'notes'))].where((x) => x.isNotEmpty).join('; ');
    out.add(ImportRow(
      r + 1,
      FundingCall(
        agency: _clean(at(row, 'agency')),
        title: title,
        deadline: d.date,
        deadlineNote: d.date == null ? d.note : '',
        link: link,
        amount: _clean(at(row, 'amount')),
        notes: d.date == null ? _clean(at(row, 'notes')) : notes,
      ),
      '',
      rawDeadline,
    ));
  }
  return ParsedTable(out);
}

class ParsedDeadline {
  final DateTime? date; // null = always open
  final String note;
  final bool unreadable;
  const ParsedDeadline(this.date, {this.note = '', this.unreadable = false});
}

const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

/// Deadlines are taken as the end of that day (11:59 PM).
DateTime _endOfDay(int y, int m, int d) => DateTime(y, m, d, 23, 59);

/// One date in any of the common Indian formats, or null.
DateTime? parseOneDate(String input) {
  var t = input.trim();
  if (t.startsWith('#serial:')) {
    final n = double.tryParse(t.substring(8));
    if (n == null) return null;
    final d = DateTime(1899, 12, 30).add(Duration(days: n.floor()));
    return _endOfDay(d.year, d.month, d.day);
  }
  t = t.replaceAll(RegExp(r'[.\s]+$'), '');
  // 31-12-2026, 31.12.2026, 31/12/2026 (day first, as used in India)
  var m = RegExp(r'^(\d{1,2})[./-](\d{1,2})[./-](\d{4})$').firstMatch(t);
  if (m != null) {
    final d = int.parse(m[1]!), mo = int.parse(m[2]!), y = int.parse(m[3]!);
    if (mo >= 1 && mo <= 12 && d >= 1 && d <= 31) return _endOfDay(y, mo, d);
    return null;
  }
  // 2026-12-31 (ISO)
  m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(t);
  if (m != null) return _endOfDay(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  // 22 December 2026, 31st Jan 2027, 4 March, 2027
  m = RegExp(r'^(\d{1,2})(?:st|nd|rd|th)?[\s-]+([A-Za-z]+)\.?,?[\s-]+(\d{4})$').firstMatch(t);
  if (m != null) {
    final mo = _months.indexOf(m[2]!.substring(0, m[2]!.length < 3 ? m[2]!.length : 3).toLowerCase()) + 1;
    if (mo > 0) return _endOfDay(int.parse(m[3]!), mo, int.parse(m[1]!));
  }
  // Jan. 20, 2027 / December 22 2026
  m = RegExp(r'^([A-Za-z]+)\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})$').firstMatch(t);
  if (m != null) {
    final mo = _months.indexOf(m[1]!.substring(0, m[1]!.length < 3 ? m[1]!.length : 3).toLowerCase()) + 1;
    if (mo > 0) return _endOfDay(int.parse(m[3]!), mo, int.parse(m[2]!));
  }
  return null;
}

/// A deadline cell: a date, a range ("A to B" -> B), or "always open" text.
ParsedDeadline parseDeadline(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return const ParsedDeadline(null, note: 'Not specified');
  final one = parseOneDate(t);
  if (one != null) return ParsedDeadline(one);
  final range = RegExp(r'^(.+?)\s+(?:to|till|until|-|–)\s+(.+)$', caseSensitive: false).firstMatch(t);
  if (range != null) {
    final end = parseOneDate(range[2]!);
    if (end != null) return ParsedDeadline(end, note: 'Opens ${range[1]}');
  }
  if (RegExp(r'throughout|always|rolling|^open\b|open\s*/|not specified|every year|till \d{4}|ongoing|continuous|anytime|any time',
          caseSensitive: false)
      .hasMatch(t)) {
    final plain = RegExp(r'^(open\s*(/\s*rolling)?|always open|open (for )?throughout the year|throughout the year|rolling)$',
            caseSensitive: false)
        .hasMatch(t);
    return ParsedDeadline(null, note: plain ? '' : t);
  }
  return const ParsedDeadline(null, unreadable: true);
}

// ---------------- preview screen ----------------

class _ImportPreview extends StatefulWidget {
  final String fileName;
  final List<ImportRow> rows;
  const _ImportPreview({required this.fileName, required this.rows});

  @override
  State<_ImportPreview> createState() => _ImportPreviewState();
}

class _ImportPreviewState extends State<_ImportPreview> {
  bool _includeClosed = false;
  bool _busy = false;
  Set<String>? _existing;

  @override
  void initState() {
    super.initState();
    AppDb.instance.fundingCallsStream().first.then((list) {
      if (mounted) setState(() => _existing = {for (final c in list) c.matchKey});
    }).catchError((Object _) {
      if (mounted) setState(() => _existing = {});
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_existing == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    // Sort every row into one group.
    final toAdd = <FundingCall>[];
    final already = <ImportRow>[];
    final dupInFile = <ImportRow>[];
    final closed = <ImportRow>[];
    final problems = <ImportRow>[];
    final seen = <String>{};
    for (final r in widget.rows) {
      final c = r.call;
      if (c == null) {
        problems.add(r);
      } else if (_existing!.contains(c.matchKey)) {
        already.add(r);
      } else if (!seen.add(c.matchKey)) {
        dupInFile.add(r);
      } else if (!c.isOpen && !_includeClosed) {
        closed.add(r);
      } else {
        toAdd.add(c);
      }
    }
    final dated = toAdd.where((c) => !c.alwaysOpen).length;
    final fmt = DateFormat('d MMM yyyy');

    return Scaffold(
      appBar: AppBar(title: const LogoTitle('Import funding calls')),
      body: ListView(padding: const EdgeInsets.only(bottom: 100), children: [
        ListTile(
          leading: const Icon(Icons.description),
          title: Text(widget.fileName),
          subtitle: Text('${widget.rows.length} rows read'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            _Count('To add', toAdd.length, Colors.green),
            _Count('With deadline', dated, Colors.blue),
            _Count('Always open', toAdd.length - dated, Colors.indigo),
            if (already.isNotEmpty) _Count('Already in app', already.length, Colors.grey),
            if (dupInFile.isNotEmpty) _Count('Repeated rows', dupInFile.length, Colors.grey),
            if (closed.isNotEmpty) _Count('Deadline passed', closed.length, Colors.orange),
            if (problems.isNotEmpty) _Count('Problems', problems.length, Colors.red),
          ]),
        ),
        SwitchListTile(
          title: const Text('Also add calls whose deadline has passed'),
          subtitle: const Text('They go straight to "Closed"'),
          value: _includeClosed,
          onChanged: (v) => setState(() => _includeClosed = v),
        ),
        if (problems.isNotEmpty) ...[
          const _Header('Cannot import (fix in the file and import again)', Colors.red),
          for (final r in problems)
            ListTile(dense: true, leading: Text('Row ${r.line}'), title: Text(r.problem)),
        ],
        const _Header('Will be added', Colors.green),
        if (toAdd.isEmpty) const ListTile(title: Text('Nothing new to add.')),
        for (final c in toAdd)
          ListTile(
            dense: true,
            leading: Icon(c.alwaysOpen ? Icons.all_inclusive : Icons.event, color: c.alwaysOpen ? Colors.indigo : Colors.blue),
            title: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text([
              if (c.agency.isNotEmpty) c.agency,
              c.deadline == null
                  ? (c.deadlineNote.isEmpty ? 'Always open' : c.deadlineNote)
                  : fmt.format(c.deadline!),
            ].join('  •  ')),
          ),
        if (already.isNotEmpty || dupInFile.isNotEmpty || closed.isNotEmpty) ...[
          const _Header('Skipped', Colors.grey),
          for (final r in [...already, ...dupInFile, ...closed])
            ListTile(
              dense: true,
              title: Text(r.call!.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(already.contains(r)
                  ? 'Already in the app'
                  : dupInFile.contains(r)
                      ? 'Same call repeated in the file (row ${r.line})'
                      : 'Deadline passed (${r.call!.deadline == null ? r.rawDeadline : fmt.format(r.call!.deadline!)})'),
            ),
        ],
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: (_busy || toAdd.isEmpty)
                ? null
                : () async {
                    setState(() => _busy = true);
                    final messenger = ScaffoldMessenger.of(context);
                    final nav = Navigator.of(context);
                    try {
                      final n = await AppDb.instance.importFundingCalls(toAdd);
                      messenger.showSnackBar(SnackBar(content: Text('Added $n funding calls.')));
                      nav.pop();
                    } catch (e) {
                      messenger.showSnackBar(SnackBar(content: Text('Import failed: $e')));
                      if (mounted) setState(() => _busy = false);
                    }
                  },
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.playlist_add),
            label: Text('Add ${toAdd.length} calls'),
          ),
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  final String label;
  final int n;
  final Color color;
  const _Count(this.label, this.n, this.color);

  @override
  Widget build(BuildContext context) => Chip(
        label: Text('$label: $n'),
        backgroundColor: color.withValues(alpha: 0.10),
        side: BorderSide(color: color.withValues(alpha: 0.4)),
      );
}

class _Header extends StatelessWidget {
  final String text;
  final Color color;
  const _Header(this.text, this.color);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.bold, color: color)),
      );
}
