/// Turns the raw text from a faculty ID card barcode or QR code into a faculty code.
/// (A plain barcode usually holds just the code, e.g. "FAC1023" or "1023".)
///
/// College ID QR codes come in different formats. This handles the common ones:
///   1. Plain code ............ "FAC1023"
///   2. A URL ................. "https://college.edu/verify?code=FAC1023"
///                              "https://college.edu/staff/FAC1023"
///   3. Labelled multi-line ... "Name: Dr. A. Kumar\nEmp Code: FAC1023\nDept: CSE"
///   4. Separated fields ...... "FAC1023|Dr. A. Kumar|CSE"   (first field is used)
///
/// If your card uses another format, scan it once: the scan screen shows the
/// raw text, and you can change this function to match.
String extractFacultyCode(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return '';

  // 2. URL
  final uri = Uri.tryParse(s);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
    const keys = [
      'code', 'facultycode', 'faculty_code', 'empcode', 'emp_code',
      'empid', 'emp_id', 'staffid', 'staff_id', 'id',
    ];
    final lowerParams = {
      for (final e in uri.queryParameters.entries) e.key.toLowerCase(): e.value
    };
    for (final k in keys) {
      final v = lowerParams[k];
      if (v != null && v.trim().isNotEmpty) return _clean(v);
    }
    final segs = uri.pathSegments.where((e) => e.trim().isNotEmpty).toList();
    if (segs.isNotEmpty) return _clean(segs.last);
    return _clean(s);
  }

  // 3. Labelled fields like "Faculty Code: FAC1023" or "Emp ID - 1023"
  final labelled = RegExp(
    r'(?:faculty\s*code|faculty\s*id|emp(?:loyee)?\s*(?:code|id|no\.?)|staff\s*(?:code|id|no\.?)|code|id)\s*[:=\-]\s*([A-Za-z0-9/_\-]+)',
    caseSensitive: false,
  ).firstMatch(s);
  if (labelled != null) return _clean(labelled.group(1)!);

  // 4. Separated fields -> first field
  final parts = s.split(RegExp(r'[\n\r,|;\t]+')).where((e) => e.trim().isNotEmpty);
  if (parts.isNotEmpty) return _clean(parts.first);

  return _clean(s);
}

/// Codes are stored trimmed and in UPPER CASE so "fac1023" == "FAC1023".
String normalizeCode(String code) => code.trim().toUpperCase();

String _clean(String v) {
  try {
    return normalizeCode(Uri.decodeComponent(v));
  } catch (_) {
    return normalizeCode(v); // not URL-encoded
  }
}
