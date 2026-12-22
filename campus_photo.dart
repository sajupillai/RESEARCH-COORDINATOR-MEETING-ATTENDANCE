import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

// The college photo shown behind the login page and the home page header.
// The app ships with the KIT campus photo; the admin can upload another one,
// go back to the built-in one, or turn the photo off.
//
//   config/campus   data (JPEG, base64, about 150 KB), off (bool), updatedMs
//   Readable without logging in, because the login page shows it.

const kBuiltInCampusPhoto = 'assets/background/campus.jpg';

class CampusPhoto {
  CampusPhoto._();
  static final CampusPhoto instance = CampusPhoto._();

  /// null = built-in photo; empty = turned off; otherwise the uploaded JPEG.
  final ValueNotifier<Uint8List?> custom = ValueNotifier(null);
  final ValueNotifier<bool> off = ValueNotifier(false);

  DocumentReference<Map<String, dynamic>> get _doc => FirebaseFirestore.instance.collection('config').doc('campus');
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _doc.snapshots().listen((d) {
      final m = d.data() ?? const {};
      off.value = m['off'] == true;
      final data = m['data'] as String?;
      custom.value = (data == null || data.isEmpty) ? null : base64Decode(data);
    }, onError: (Object _) {});
  }

  /// The picture to draw, or null when the admin turned it off.
  ImageProvider? get image {
    if (off.value) return null;
    final c = custom.value;
    return c != null ? MemoryImage(c) : const AssetImage(kBuiltInCampusPhoto);
  }

  Future<void> upload(Uint8List picture) async {
    final jpeg = shrinkCampusPhoto(picture);
    await _doc.set({'data': base64Encode(jpeg), 'off': false, 'updatedMs': DateTime.now().millisecondsSinceEpoch});
  }

  Future<void> useBuiltIn() => _doc.set({'data': '', 'off': false, 'updatedMs': DateTime.now().millisecondsSinceEpoch});

  Future<void> turnOff() => _doc.set({'data': '', 'off': true, 'updatedMs': DateTime.now().millisecondsSinceEpoch});
}

/// Makes the photo at most 1080 px on its longer side, as a JPEG (fits in one
/// Firestore document).
Uint8List shrinkCampusPhoto(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  if (image == null) throw 'That file is not a picture.';
  final longSide = image.width > image.height ? image.width : image.height;
  final small = longSide > 1080
      ? (image.width >= image.height ? img.copyResize(image, width: 1080) : img.copyResize(image, height: 1080))
      : image;
  var q = 80;
  var out = img.encodeJpg(small, quality: q);
  while (out.length > 600 * 1024 && q > 40) {
    q -= 10;
    out = img.encodeJpg(small, quality: q);
  }
  return Uint8List.fromList(out);
}

/// Paints the college photo (or [fallback] colour when it is off), with a
/// dark wash so white text on top stays readable.
class CampusBackground extends StatelessWidget {
  final Widget child;
  final Color fallback;
  final List<Color> wash;
  final List<double>? stops;
  final Alignment alignment;
  const CampusBackground({
    super.key,
    required this.child,
    this.fallback = const Color(0xFF00695C),
    this.wash = const [Color(0xB3002824), Color(0x33002824), Color(0xCC002824)],
    this.stops,
    this.alignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context) {
    final p = CampusPhoto.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([p.custom, p.off]),
      builder: (context, _) {
        final image = p.image;
        if (image == null) return ColoredBox(color: fallback, child: child);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: fallback,
            image: DecorationImage(image: image, fit: BoxFit.cover, alignment: alignment),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: wash, stops: stops),
            ),
            child: child,
          ),
        );
      },
    );
  }
}
