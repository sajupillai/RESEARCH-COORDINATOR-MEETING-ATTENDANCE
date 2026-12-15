import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../db.dart';

/// Round faculty photo; shows the first letter of the name when there is no photo.
class FacultyAvatar extends StatefulWidget {
  final String code;
  final String name;
  final double radius;

  const FacultyAvatar({super.key, required this.code, required this.name, this.radius = 20});

  @override
  State<FacultyAvatar> createState() => _FacultyAvatarState();
}

class _FacultyAvatarState extends State<FacultyAvatar> {
  Uint8List? _photo;

  @override
  void initState() {
    super.initState();
    AppDb.instance.photoVersion.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    AppDb.instance.photoVersion.removeListener(_load);
    super.dispose();
  }

  @override
  void didUpdateWidget(FacultyAvatar old) {
    super.didUpdateWidget(old);
    if (old.code != widget.code) _load();
  }

  Future<void> _load() async {
    final code = widget.code;
    final p = await AppDb.instance.getPhoto(code);
    if (mounted && code == widget.code) setState(() => _photo = p);
  }

  @override
  Widget build(BuildContext context) {
    final letter = widget.name.trim().isEmpty ? '?' : widget.name.trim()[0].toUpperCase();
    return CircleAvatar(
      radius: widget.radius,
      foregroundImage: _photo == null ? null : MemoryImage(_photo!),
      child: Text(letter, style: TextStyle(fontSize: widget.radius * 0.8)),
    );
  }
}

/// Lets the user take or choose a photo for a faculty code, then saves it
/// (small and compressed). Returns true when the photo changed.
Future<bool> pickFacultyPhoto(BuildContext context, String code, {bool hasPhoto = false}) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const ListTile(
          title: Text('Faculty photo'),
          subtitle: Text('Tip: take a close-up photo of the photo on the ID card.'),
        ),
        ListTile(
          leading: const Icon(Icons.photo_camera),
          title: const Text('Take photo'),
          onTap: () => Navigator.pop(ctx, 'camera'),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library),
          title: const Text('Choose from gallery'),
          onTap: () => Navigator.pop(ctx, 'gallery'),
        ),
        if (hasPhoto)
          ListTile(
            leading: const Icon(Icons.delete_outline, color: Colors.red),
            title: const Text('Remove photo'),
            onTap: () => Navigator.pop(ctx, 'remove'),
          ),
      ]),
    ),
  );
  if (choice == null) return false;
  try {
    if (choice == 'remove') {
      await AppDb.instance.deletePhoto(code);
      return true;
    }
    final file = await ImagePicker().pickImage(
      source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 320,
      maxHeight: 320,
      imageQuality: 70,
      requestFullMetadata: false,
    );
    if (file == null) return false;
    final bytes = await file.readAsBytes();
    if (bytes.length > 700 * 1024) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('That photo is too large. Try another one.')));
      }
      return false;
    }
    await AppDb.instance.savePhoto(code, bytes);
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save the photo: $e')));
    }
    return false;
  }
}
