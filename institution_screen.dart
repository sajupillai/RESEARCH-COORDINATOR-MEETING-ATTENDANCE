import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../campus_photo.dart';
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
                    const Divider(),
                    const CampusPhotoCard(),
                  ]),
                ),
              ]),
            ),
    );
  }
}

/// Admin: the college photo behind the login page and home page.
class CampusPhotoCard extends StatefulWidget {
  const CampusPhotoCard({super.key});

  @override
  State<CampusPhotoCard> createState() => _CampusPhotoCardState();
}

class _CampusPhotoCardState extends State<CampusPhotoCard> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() job, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await job().timeout(const Duration(seconds: 20));
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not change the photo: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    await _run(() async {
      final jpeg = await compute(shrinkCampusPhoto, bytes);
      await CampusPhoto.instance.upload(jpeg);
    }, 'College photo updated for everyone');
  }

  @override
  Widget build(BuildContext context) {
    final p = CampusPhoto.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([p.custom, p.off]),
      builder: (context, _) {
        final image = p.image;
        final status = p.off.value
            ? 'Turned off: plain colour'
            : p.custom.value != null
                ? 'Your uploaded photo'
                : 'Built-in KIT campus photo';
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 8),
          Text('College photo (background)', style: Theme.of(context).textTheme.titleMedium),
          Text('Shown behind the login page and the home page for everyone. Now: $status.',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 160,
              width: double.infinity,
              child: image == null
                  ? const ColoredBox(color: Color(0xFF00695C), child: Center(child: Text('No photo', style: TextStyle(color: Colors.white))))
                  : Image(image: image, fit: BoxFit.cover, alignment: const Alignment(0, -0.4)),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.photo_library, size: 18),
              label: const Text('Change photo'),
            ),
            OutlinedButton(
              onPressed: _busy || (p.custom.value == null && !p.off.value)
                  ? null
                  : () => _run(p.useBuiltIn, 'Using the built-in KIT photo'),
              child: const Text('Use built-in photo'),
            ),
            OutlinedButton(
              onPressed: _busy || p.off.value ? null : () => _run(p.turnOff, 'College photo turned off'),
              child: const Text('Turn off'),
            ),
          ]),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        ]);
      },
    );
  }
}
