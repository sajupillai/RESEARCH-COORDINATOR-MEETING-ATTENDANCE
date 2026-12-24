// The institution that uses this copy of CoordiNet: its name, short name and
// address. The admin sets them once (Admin tools → Institution). They are used
// on letters, reports and screens, so the same app can serve another college
// with its own Firebase project and settings.
//
//   config/institution   name, short, address, city

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

class Institution {
  final String name; // KIT - Kalaignarkarunanidhi Institute of Technology
  final String short; // KIT
  final String address; // street, area
  final String city; // Coimbatore - 641402

  const Institution({
    this.name = 'KIT - Kalaignarkarunanidhi Institute of Technology',
    this.short = 'KIT',
    this.address = '',
    this.city = 'Coimbatore',
  });

  /// The built-in letterhead images belong to KIT only.
  bool get usesBuiltInLetterhead => short.trim().toUpperCase() == 'KIT';

  /// "KIT letterhead", "ABC letterhead"…
  String get letterheadLabel => '${short.isEmpty ? 'institution' : short} letterhead';

  String get fullAddress => [address, city].where((x) => x.trim().isNotEmpty).join(', ');

  Map<String, Object?> toMap() => {'name': name, 'short': short, 'address': address, 'city': city};

  factory Institution.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const Institution();
    String s(String k, String d) {
      final v = (m[k] as String?)?.trim() ?? '';
      return v.isEmpty ? d : v;
    }

    const d = Institution();
    return Institution(
      name: s('name', d.name),
      short: s('short', d.short),
      address: (m['address'] as String?)?.trim() ?? '',
      city: (m['city'] as String?)?.trim() ?? '',
    );
  }
}

class InstitutionDb {
  InstitutionDb._();
  static final InstitutionDb instance = InstitutionDb._();

  /// The current settings, kept up to date after [start].
  final ValueNotifier<Institution> current = ValueNotifier(const Institution());

  DocumentReference<Map<String, dynamic>> get _doc =>
      FirebaseFirestore.instance.collection('config').doc('institution');

  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _doc.snapshots().listen((d) => current.value = Institution.fromMap(d.data()), onError: (_) {});
  }

  Future<Institution> load() async {
    try {
      final d = await _doc.get();
      current.value = Institution.fromMap(d.data());
    } catch (_) {}
    return current.value;
  }

  Future<void> save(Institution i) async {
    current.value = i;
    await _doc.set(i.toMap()).timeout(const Duration(seconds: 8), onTimeout: () {});
  }
}
