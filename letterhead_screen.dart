import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';

import '../db.dart';
import 'page_banner.dart';

const _colors = [Color(0xFF5D4037), Color(0xFF8D6E63)];

/// Makes an uploaded letterhead image small enough to store (under ~900 KB).
Uint8List prepareLetterheadImage(Uint8List raw) {
  var image = img.decodeImage(raw);
  if (image == null) throw Exception('This file is not an image.');
  image = img.bakeOrientation(image);
  if (image.width > 2000) image = img.copyResize(image, width: 2000, interpolation: img.Interpolation.average);
  var out = Uint8List.fromList(img.encodePng(image, level: 6));
  if (out.length > 900 * 1024) out = Uint8List.fromList(img.encodeJpg(image, quality: 85));
  if (out.length > 900 * 1024) {
    out = Uint8List.fromList(img.encodeJpg(img.copyResize(image, width: 1600), quality: 80));
  }
  return out;
}

/// Pulls the header and footer pictures out of a Word letterhead (.docx).
(Uint8List?, Uint8List?) imagesFromDocx(Uint8List docx) {
  final zip = ZipDecoder().decodeBytes(docx);
  ArchiveFile? find(String name) {
    for (final f in zip.files) {
      if (f.name == name) return f;
    }
    return null;
  }

  Uint8List? imageFor(String part) {
    // word/_rels/header1.xml.rels -> Target="media/image1.png"
    for (final f in zip.files) {
      if (f.name.startsWith('word/_rels/$part') && f.name.endsWith('.xml.rels')) {
        final xml = String.fromCharCodes(f.content);
        final m = RegExp(r'Target="(media/[^"]+)"').firstMatch(xml);
        if (m != null) {
          final img = find('word/${m.group(1)}');
          if (img != null) return Uint8List.fromList(img.content);
        }
      }
    }
    return null;
  }

  var header = imageFor('header');
  var footer = imageFor('footer');
  if (header == null) {
    // No pictures in the header part: take the largest picture in the file.
    final media = [for (final f in zip.files) if (f.name.startsWith('word/media/')) f]
      ..sort((a, b) => b.size.compareTo(a.size));
    if (media.isNotEmpty) header = Uint8List.fromList(media.first.content);
    if (media.length > 1 && footer == null) footer = Uint8List.fromList(media[1].content);
  }
  return (header, footer);
}

/// Admin: upload a new letterhead. New letters use it; letters already
/// issued keep the letterhead they were made with.
class LetterheadScreen extends StatefulWidget {
  const LetterheadScreen({super.key});

  @override
  State<LetterheadScreen> createState() => _LetterheadScreenState();
}

class _LetterheadScreenState extends State<LetterheadScreen> {
  int _current = 0;
  List<Letterhead> _history = const [];
  (Uint8List?, Uint8List?) _shown = (null, null);
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cur = await AppDb.instance.currentLetterheadVersion();
    final hist = await AppDb.instance.letterheadHistory().catchError((Object _) => <Letterhead>[]);
    final imgs = await AppDb.instance.letterheadImages(cur).catchError((Object _) => (null, null));
    if (!mounted) return;
    setState(() {
      _current = cur;
      _history = hist;
      _shown = imgs;
      _loading = false;
    });
  }

  Future<void> _upload(String from) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      Uint8List? header, footer;
      String name;
      if (from == 'docx') {
        final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['docx']);
        if (f == null) return;
        name = f.name;
        (header, footer) = imagesFromDocx(await f.readAsBytes());
        if (header == null) throw Exception('No letterhead picture found in this Word file.');
      } else {
        final h = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['png', 'jpg', 'jpeg']);
        if (h == null) return;
        name = h.name;
        header = await h.readAsBytes();
        if (!mounted) return;
        final wantFooter = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Footer picture?'),
            content: const Text('Add a picture for the bottom of the page (address strip)?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No footer')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Choose footer')),
            ],
          ),
        );
        if (wantFooter == true) {
          final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['png', 'jpg', 'jpeg']);
          if (f != null) footer = await f.readAsBytes();
        }
      }
      setState(() => _busy = true);
      final h = await compute(prepareLetterheadImage, header);
      final f = footer == null ? null : await compute(prepareLetterheadImage, footer);
      setState(() => _busy = false);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Use this letterhead?'),
          content: SizedBox(
            width: 520,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Top of page'),
              Container(color: Colors.white, child: Image.memory(h)),
              const SizedBox(height: 12),
              Text(f == null ? 'No footer' : 'Bottom of page'),
              if (f != null) Container(color: Colors.white, child: Image.memory(f)),
              const SizedBox(height: 12),
              const Text('New letters will use it. Letters already issued keep their letterhead.',
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      );
      if (ok != true) return;
      setState(() => _busy = true);
      final v = await AppDb.instance.saveLetterhead(header: h, footer: f, name: name);
      messenger.showSnackBar(SnackBar(content: Text('Letterhead version $v saved and in use.')));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _preview(Uint8List? bytes, String asset) => Container(
        color: Colors.white,
        padding: const EdgeInsets.all(6),
        child: bytes != null ? Image.memory(bytes) : Image.asset(asset),
      );

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('d MMM yyyy, h:mm a');
    return Scaffold(
      appBar: colouredAppBar(refresh: false, title: 'Letterhead', colors: _colors),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 40), children: [
              PageBanner(
                icon: Icons.article,
                colors: _colors,
                text: 'The letterhead printed on minutes letters and reports. Upload the Word letterhead (.docx) '
                    'or pictures of the header and footer. Letters already issued keep the letterhead they were made with.',
                figures: [('v$_current', 'in use'), ('${_history.length}', 'uploaded')],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(_current == 0 ? 'In use: built-in KIT letterhead' : 'In use: version $_current',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(children: [
                  _preview(_shown.$1, 'assets/letterhead/header.png'),
                  const SizedBox(height: 4),
                  const Text('…  letter text  …', style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 4),
                  if (_shown.$2 != null || _current == 0) _preview(_shown.$2, 'assets/letterhead/footer.png'),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: _busy
                    ? const Center(child: CircularProgressIndicator())
                    : Wrap(spacing: 8, runSpacing: 8, children: [
                        FilledButton.icon(
                          onPressed: () => _upload('docx'),
                          icon: const Icon(Icons.description),
                          label: const Text('Upload Word letterhead (.docx)'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _upload('images'),
                          icon: const Icon(Icons.image),
                          label: const Text('Upload header / footer pictures'),
                        ),
                      ]),
              ),
              const Divider(),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text('History', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
              for (final l in _history)
                ListTile(
                  leading: colouredIcon(Icons.article, _colors.first),
                  title: Text('Version ${l.version}${l.name.isEmpty ? '' : ' • ${l.name}'}'),
                  subtitle: Text(fmt.format(l.created)),
                  trailing: l.version == _current
                      ? const Chip(label: Text('In use'))
                      : TextButton(
                          onPressed: () async {
                            await AppDb.instance.useLetterhead(l.version);
                            await _load();
                          },
                          child: const Text('Use this'),
                        ),
                ),
              ListTile(
                leading: colouredIcon(Icons.article_outlined, _colors.last),
                title: const Text('Built-in KIT letterhead'),
                trailing: _current == 0
                    ? const Chip(label: Text('In use'))
                    : TextButton(
                        onPressed: () async {
                          await AppDb.instance.useLetterhead(0);
                          await _load();
                        },
                        child: const Text('Use this'),
                      ),
              ),
            ]),
    );
  }
}
