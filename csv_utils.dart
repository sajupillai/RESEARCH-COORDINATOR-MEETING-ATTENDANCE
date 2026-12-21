import 'dart:convert';
import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

import 'db.dart';
import 'download.dart';

String _esc(Object? v) {
  final s = (v ?? '').toString();
  if (s.contains(',') || s.contains('"') || s.contains('\n')) {
    return '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

String toCsv(List<List<Object?>> rows) =>
    rows.map((r) => r.map(_esc).join(',')).join('\r\n');

/// Writes a CSV (opens in Excel / Google Sheets) and opens the Android share sheet.
Future<void> shareCsv(String fileName, List<List<Object?>> rows,
    {String? message}) async {
  final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9 _.\-]'), '_');
  // BOM so Excel shows non-English names correctly.
  final bytes = Uint8List.fromList(utf8.encode('\uFEFF${toCsv(rows)}'));
  // Web version (laptop): download the file. Phone: share it.
  if (downloadBytes(bytes, safe, 'text/csv')) return;
  await SharePlus.instance.share(ShareParams(
    files: [XFile.fromData(bytes, mimeType: 'text/csv', name: safe)],
    fileNameOverrides: [safe],
    text: message,
  ));
}

/// Splits one CSV line, supporting quoted fields. Tabs also work
/// (when rows are copy-pasted straight from Excel).
List<String> _splitLine(String line) {
  if (line.contains('\t') && !line.contains(',')) {
    return line.split('\t');
  }
  final out = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        buf.write('"');
        i++;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (c == ',' && !inQuotes) {
      out.add(buf.toString());
      buf.clear();
    } else {
      buf.write(c);
    }
  }
  out.add(buf.toString());
  return out;
}

/// Parses pasted text in the form:  code,name,department,phone
/// A header row (containing "code" and "name") is skipped automatically.
List<Faculty> parseFacultyCsv(String text) {
  final result = <Faculty>[];
  final lines = text
      .replaceAll('﻿', '')
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  for (var i = 0; i < lines.length; i++) {
    final cols = _splitLine(lines[i]).map((c) => c.trim()).toList();
    if (i == 0) {
      final lower = cols.map((c) => c.toLowerCase()).join(' ');
      if (lower.contains('code') && lower.contains('name')) continue;
    }
    if (cols.length < 2 || cols[0].isEmpty || cols[1].isEmpty) continue;
    result.add(Faculty(
      code: cols[0],
      name: cols[1],
      department: cols.length > 2 ? cols[2] : '',
      phone: cols.length > 3 ? cols[3] : '',
    ));
  }
  return result;
}
