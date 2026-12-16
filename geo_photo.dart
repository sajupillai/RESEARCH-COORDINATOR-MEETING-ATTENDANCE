import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db.dart';
import '../session.dart';

/// Takes a photo at the meeting, gets the GPS position and address, stamps
/// them on the picture (like a "GPS map camera") and saves it to the meeting.
Future<void> takeGeoPhoto(BuildContext context, Meeting meeting) async {
  final messenger = ScaffoldMessenger.of(context);

  // 1. Start finding the location while the camera is open.
  final positionFuture = _currentPosition(context);

  // 2. Take the photo.
  final XFile? shot;
  try {
    shot = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
      requestFullMetadata: false,
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Camera error: $e')));
    return;
  }
  if (shot == null) return;
  if (!context.mounted) return;

  // 3. Wait for the location and address, showing progress.
  final closeProgress = _showProgress(context, 'Adding location…');
  try {
    final pos = await positionFuture;
    var address = '';
    if (pos != null) {
      try {
        final marks = await Geocoding()
            .placemarkFromCoordinates(pos.latitude, pos.longitude)
            .timeout(const Duration(seconds: 8));
        if (marks.isNotEmpty) address = _addressOf(marks.first);
      } catch (_) {
        // Address lookup needs internet; the GPS position is still saved.
      }
    }

    final taken = DateTime.now();
    final lines = <String>[
      meeting.title,
      if (address.isNotEmpty) address,
      if (pos != null)
        'Lat ${pos.latitude.toStringAsFixed(6)}  Long ${pos.longitude.toStringAsFixed(6)}  (±${pos.accuracy.round()} m)'
      else
        'Location not available',
      DateFormat('dd/MM/yyyy  hh:mm:ss a').format(taken),
    ];

    // 4. Stamp and compress (in the background, so the app does not freeze).
    final raw = await shot.readAsBytes();
    final jpeg = await compute(stampPhoto, StampRequest(raw, lines));
    if (jpeg == null) throw 'Could not read the photo.';

    await AppDb.instance.addMeetingPhoto(MeetingPhoto(
      meetingId: meeting.id!,
      jpeg: jpeg,
      lat: pos?.latitude,
      lng: pos?.longitude,
      accuracy: pos?.accuracy,
      address: address,
      taken: taken,
      byName: Session.instance.current?.name ?? '',
    ));
    closeProgress();
    messenger.showSnackBar(SnackBar(
        content: Text(pos == null ? 'Photo saved (without location).' : 'Geotagged photo saved.')));
  } catch (e) {
    closeProgress();
    messenger.showSnackBar(SnackBar(content: Text('Could not save the photo: $e')));
  }
}

String _addressOf(Placemark p) {
  final parts = <String>[];
  for (final v in [p.name, p.subLocality, p.locality, p.administrativeArea, p.postalCode]) {
    final t = (v ?? '').trim();
    if (t.isNotEmpty && !parts.contains(t)) parts.add(t);
  }
  return parts.join(', ');
}

/// Asks for location permission if needed and returns the position, or null.
Future<Position?> _currentPosition(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    if (!await Geolocator.isLocationServiceEnabled()) {
      messenger.showSnackBar(SnackBar(
        content: const Text('Turn on Location (GPS) to geotag photos.'),
        action: SnackBarAction(label: 'Settings', onPressed: Geolocator.openLocationSettings),
      ));
      return null;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      messenger.showSnackBar(SnackBar(
        content: const Text('Location permission is off, so the photo will have no location.'),
        action: perm == LocationPermission.deniedForever
            ? SnackBarAction(label: 'Settings', onPressed: Geolocator.openAppSettings)
            : null,
      ));
      return null;
    }
    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    ).timeout(const Duration(seconds: 25));
  } catch (_) {
    try {
      return await Geolocator.getLastKnownPosition();
    } catch (_) {
      return null;
    }
  }
}

VoidCallback _showProgress(BuildContext context, String text) {
  final nav = Navigator.of(context, rootNavigator: true);
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 20),
          Expanded(child: Text(text)),
        ]),
      ),
    ),
  ).then((_) => open = false);
  return () {
    if (open) {
      open = false;
      nav.pop();
    }
  };
}

class StampRequest {
  final Uint8List bytes;
  final List<String> lines;
  const StampRequest(this.bytes, this.lines);
}

/// Resizes the photo and draws a dark band with the text lines at the bottom.
/// Runs in a background isolate. Returns a JPEG under about 600 KB.
Uint8List? stampPhoto(StampRequest r) {
  var image = img.decodeImage(r.bytes);
  if (image == null) return null;
  image = img.bakeOrientation(image);
  if (image.width > 1024) image = img.copyResize(image, width: 1024, interpolation: img.Interpolation.average);

  final font = image.width >= 900 ? img.arial24 : img.arial14;
  final lineH = font.lineHeight + 6;
  final band = lineH * r.lines.length + 16;
  final top = image.height - band;
  img.fillRect(image,
      x1: 0, y1: top, x2: image.width, y2: image.height, color: img.ColorRgba8(0, 0, 0, 150));
  for (var i = 0; i < r.lines.length; i++) {
    final line = _ascii(r.lines[i]);
    img.drawString(image, line,
        font: font,
        x: 12,
        y: top + 8 + i * lineH,
        color: i == 0 ? img.ColorRgb8(255, 214, 0) : img.ColorRgb8(255, 255, 255));
  }

  var jpeg = img.encodeJpg(image, quality: 75);
  if (jpeg.length > 600 * 1024) {
    image = img.copyResize(image, width: 800, interpolation: img.Interpolation.average);
    jpeg = img.encodeJpg(image, quality: 60);
  }
  return Uint8List.fromList(jpeg);
}

/// The built-in photo font has only plain English letters; replace the rest.
String _ascii(String s) => s
    .replaceAll('±', '+/-')
    .replaceAll('•', '-')
    .replaceAll('–', '-')
    .replaceAll('—', '-')
    .replaceAll(RegExp(r'[^\x20-\x7E]'), '?');

/// "Meeting photos" card on the meeting screen: thumbnails, and a button for
/// coordinators to take a new geotagged photo.
class MeetingPhotosCard extends StatelessWidget {
  final Meeting meeting;
  final bool canEdit;
  const MeetingPhotosCard({super.key, required this.meeting, required this.canEdit});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<MeetingPhoto>>(
      stream: AppDb.instance.meetingPhotosStream(meeting.id!),
      builder: (context, snap) {
        final photos = snap.data ?? const <MeetingPhoto>[];
        if (photos.isEmpty && !canEdit) return const SizedBox.shrink();
        return Card(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.location_on_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Meeting photos (${photos.length})',
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                if (canEdit)
                  FilledButton.tonalIcon(
                    onPressed: () => takeGeoPhoto(context, meeting),
                    icon: const Icon(Icons.add_a_photo, size: 18),
                    label: const Text('Geotag photo'),
                  ),
              ]),
              if (photos.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('Take a photo during the meeting. The date, time, address and GPS position are '
                      'stamped on it as proof.'),
                )
              else ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 96,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: photos.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) => GestureDetector(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => GeoPhotoViewer(photo: photos[i], canDelete: canEdit)),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(photos[i].jpeg, width: 128, height: 96, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        );
      },
    );
  }
}

/// Full-screen photo with pinch-zoom, details, Open in Maps, Share, Delete.
class GeoPhotoViewer extends StatelessWidget {
  final MeetingPhoto photo;
  final bool canDelete;
  const GeoPhotoViewer({super.key, required this.photo, required this.canDelete});

  Future<void> _openMaps(BuildContext context) async {
    final ok = await launchUrl(photo.mapsUrl!, mode: LaunchMode.externalApplication).catchError((Object _) => false);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Could not open Maps on this phone.')));
    }
  }

  Future<void> _share() async {
    final name = 'Meeting_photo_${DateFormat('yyyyMMdd_HHmmss').format(photo.taken)}.jpg';
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(photo.jpeg, mimeType: 'image/jpeg', name: name)],
      fileNameOverrides: [name],
      text: [
        if (photo.address.isNotEmpty) photo.address,
        if (photo.hasLocation) photo.mapsUrl.toString(),
      ].join('\n'),
    ));
  }

  Future<void> _delete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this photo?'),
        content: const Text('It will be removed for everyone. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    Navigator.pop(context);
    await AppDb.instance.deleteMeetingPhoto(photo.id!);
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('EEE d MMM yyyy, h:mm:ss a');
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Meeting photo'),
        actions: [
          IconButton(onPressed: _share, icon: const Icon(Icons.share), tooltip: 'Share'),
          if (canDelete)
            IconButton(onPressed: () => _delete(context), icon: const Icon(Icons.delete_outline), tooltip: 'Delete'),
        ],
      ),
      body: Column(children: [
        Expanded(child: InteractiveViewer(maxScale: 5, child: Center(child: Image.memory(photo.jpeg)))),
        Container(
          width: double.infinity,
          color: Colors.grey.shade900,
          padding: const EdgeInsets.all(16),
          child: SafeArea(
            top: false,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(fmt.format(photo.taken), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              if (photo.address.isNotEmpty)
                Text(photo.address, style: const TextStyle(color: Colors.white70)),
              Text(
                photo.hasLocation
                    ? '${photo.coordinates}  (±${photo.accuracy?.round() ?? '?'} m)'
                    : 'No location recorded',
                style: const TextStyle(color: Colors.white70),
              ),
              if (photo.byName.isNotEmpty)
                Text('Taken by ${photo.byName}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
              if (photo.hasLocation) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => _openMaps(context),
                  icon: const Icon(Icons.map),
                  label: const Text('Open in Google Maps'),
                ),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}
