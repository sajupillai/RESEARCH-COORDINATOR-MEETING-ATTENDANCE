import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

/// Opens the camera full screen (webcam on a laptop), shows a live preview
/// and returns the picture taken, or null.
Future<Uint8List?> captureWithCamera(BuildContext context) =>
    Navigator.push<Uint8List>(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _CameraScreen()));

class _CameraScreen extends StatefulWidget {
  const _CameraScreen();

  @override
  State<_CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<_CameraScreen> {
  List<CameraDescription> _cams = const [];
  int _which = 0;
  CameraController? _c;
  String? _error;
  bool _taking = false;
  Uint8List? _shot;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      _cams = await availableCameras();
      if (_cams.isEmpty) {
        setState(() => _error = 'No camera found on this device.');
        return;
      }
      // Prefer the front camera for a profile photo.
      final front = _cams.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      _which = front >= 0 ? front : 0;
      await _open();
    } catch (e) {
      setState(() => _error = 'Could not open the camera. Allow camera access in the browser or phone settings.\n($e)');
    }
  }

  Future<void> _open() async {
    final old = _c;
    final c = CameraController(_cams[_which], ResolutionPreset.medium, enableAudio: false);
    setState(() => _c = null);
    await old?.dispose();
    try {
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _c = c;
        _error = null;
      });
    } catch (e) {
      await c.dispose();
      if (mounted) {
        setState(() => _error = 'Could not open the camera. Allow camera access in the browser or phone settings.\n($e)');
      }
    }
  }

  Future<void> _take() async {
    final c = _c;
    if (c == null || _taking) return;
    setState(() => _taking = true);
    try {
      final f = await c.takePicture();
      final bytes = await f.readAsBytes();
      if (mounted) setState(() => _shot = bytes);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not take the picture: $e')));
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(_shot == null ? 'Take photo' : 'Use this photo?'),
        actions: [
          if (_shot == null && _cams.length > 1)
            IconButton(
              tooltip: 'Switch camera',
              icon: const Icon(Icons.cameraswitch),
              onPressed: () {
                _which = (_which + 1) % _cams.length;
                _open();
              },
            ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
                    )
                  : _shot != null
                      ? ClipOval(child: SizedBox(width: 280, height: 280, child: Image.memory(_shot!, fit: BoxFit.cover)))
                      : c == null
                          ? const CircularProgressIndicator()
                          : AspectRatio(
                              aspectRatio: c.value.aspectRatio,
                              child: Stack(fit: StackFit.expand, children: [
                                CameraPreview(c),
                                // Circle guide for the face.
                                IgnorePointer(
                                  child: Center(
                                    child: Container(
                                      width: 220,
                                      height: 220,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.white70, width: 2),
                                      ),
                                    ),
                                  ),
                                ),
                              ]),
                            ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: _shot == null
                ? Semantics(
                    button: true,
                    label: 'Take picture',
                    child: GestureDetector(
                      onTap: c == null ? null : _take,
                      child: Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c == null ? Colors.white24 : Colors.white,
                          border: Border.all(color: Colors.white54, width: 5),
                        ),
                        child: _taking ? const Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()) : null,
                      ),
                    ),
                  )
                : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white54)),
                      onPressed: () => setState(() => _shot = null),
                      icon: const Icon(Icons.replay),
                      label: const Text('Retake'),
                    ),
                    const SizedBox(width: 16),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, _shot),
                      icon: const Icon(Icons.check),
                      label: const Text('Use photo'),
                    ),
                  ]),
          ),
        ]),
      ),
    );
  }
}
