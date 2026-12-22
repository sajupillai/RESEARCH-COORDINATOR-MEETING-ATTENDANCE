import 'package:flutter/material.dart';

import '../db.dart';
import '../institution.dart';
import 'letterhead_screen.dart';
import 'page_banner.dart';

/// Admin: the institution's name, short name and address, used on letters,
/// reports and screens. Another college sets its own here.
class InstitutionScreen extends StatefulWidget {
  const InstitutionScreen({super.key});

  @override
  State<InstitutionScreen> createState() => _InstitutionScreenState();
}

class _InstitutionScreenState extends State<InstitutionScreen> {
  final _key = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _short = TextEditingController();
  final _address = TextEditingController();
  final _city = TextEditingController();
  bool _usePrefix = true;
  bool _loading = true;
  bool _saving = false;
  String _prefix = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final i = await InstitutionDb.instance.load();
    MinutesCodes? codes;
    try {
      codes = await AppDb.instance.minutesCodes();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _name.text = i.name;
      _short.text = i.short;
      _address.text = i.address;
      _city.text = i.city;
      _prefix = codes?.prefix ?? '';
      _usePrefix = codes == null || codes.prefix == i.short;
      _loading = false;
    });
  }

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      final short = _short.text.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');
      await InstitutionDb.instance.save(Institution(
        name: _name.text.trim(),
        short: short,
        address: _address.text.trim(),
        city: _city.text.trim(),
      ));
      if (_usePrefix && short.isNotEmpty) {
        final c = await AppDb.instance.minutesCodes();
        if (c.prefix != short) await AppDb.instance.saveMinutesCodes(MinutesCodes(prefix: short, tags: c.tags));
      }
      messenger.showSnackBar(const SnackBar(content: Text('Institution details saved.')));
      nav.pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not save: $e')));
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const colors = PageColors.institution;
    return Scaffold(
      appBar: colouredAppBar(refresh: false, title: 'Institution', colors: colors, actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: Colors.white),
          onPressed: _loading || _saving ? null : _save,
          child: const Text('Save'),
        ),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _key,
              child: ListView(padding: const EdgeInsets.fromLTRB(0, 0, 0, 40), children: [
                const PageBanner(
                  icon: Icons.account_balance,
                  colors: colors,
                  text: 'The institution using this app. Its name and short name appear on minutes, letters, '
                      'reports and reference numbers. For another college, set its own details here.',
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(children: [
                    TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Full name of the institution'),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    TextFormField(
                      controller: _short,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(labelText: 'Short name', hintText: 'e.g. KIT'),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    TextFormField(
                      controller: _address,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Address (optional)'),
                    ),
                    TextFormField(
                      controller: _city,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'City and PIN (optional)'),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _usePrefix,
                      onChanged: (v) => setState(() => _usePrefix = v),
                      title: const Text('Use the short name in reference numbers'),
                      subtitle: Text('e.g. ${_short.text.trim().isEmpty ? 'KIT' : _short.text.trim().toUpperCase()}/HOD-F/001'
                          '${_prefix.isEmpty ? '' : '  (now: $_prefix)'}'),
                    ),
                    const Divider(),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: colouredIcon(Icons.description, colors.first),
                      title: const Text('Letterhead'),
                      subtitle: const Text('Upload the institution letterhead used for minutes and reports'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LetterheadScreen())),
                    ),
                  ]),
                ),
              ]),
            ),
    );
  }
}
