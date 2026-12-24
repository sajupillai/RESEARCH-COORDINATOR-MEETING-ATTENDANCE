import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../db.dart';
import '../qr_parser.dart';
import '../session.dart';
import 'photo_widgets.dart';
import 'faculty_tab.dart';

/// Continuous scanner: keep showing ID cards one after another.
///
/// Camera fix (black screen): the camera is started once, and is never started
/// again while a start is still running (that happened when returning from the
/// camera permission pop-up and left the preview black). It is stopped
/// properly before the screen closes, so it opens cleanly the next time.
class ScanScreen extends StatefulWidget {
  final Meeting meeting;
  const ScanScreen({super.key, required this.meeting});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    autoStart: false,
    detectionSpeed: DetectionSpeed.normal,
    // ID cards: QR codes and the usual 1-D barcodes (Code 128, Code 39, EAN...).
    formats: const [
      BarcodeFormat.qrCode,
      BarcodeFormat.code128,
      BarcodeFormat.code39,
      BarcodeFormat.code93,
      BarcodeFormat.codabar,
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.itf,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
      BarcodeFormat.dataMatrix,
      BarcodeFormat.pdf417,
    ],
  );
  StreamSubscription<BarcodeCapture>? _sub;
  StreamSubscription<List<AttendanceEntry>>? _countSub;

  bool _busy = false;
  bool _closing = false;
  String? _lastRaw;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  MarkResult? _result;
  String _rawText = '';
  int _count = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = _controller.barcodes.listen(_onDetect);
    unawaited(_startCamera());
    // Live count, including cards scanned on other coordinators' phones.
    _countSub = AppDb.instance.attendanceStream(widget.meeting.id!).listen((l) {
      if (mounted) setState(() => _count = l.length);
    }, onError: (Object _) {});
  }

  Future<void> _startCamera() async {
    final v = _controller.value;
    if (_closing || v.isStarting || v.isRunning) return;
    try {
      await _controller.start();
    } on MobileScannerException catch (e) {
      // A start is already in progress: nothing to do.
      if (e.errorCode != MobileScannerErrorCode.controllerInitializing) {
        debugPrint('Camera start failed: $e');
      }
    } catch (e) {
      debugPrint('Camera start failed: $e');
    }
  }

  Future<void> _restartCamera() async {
    try {
      await _controller.stop();
    } catch (_) {}
    await _startCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closing || !_controller.value.hasCameraPermission) return;
    switch (state) {
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        return;
      case AppLifecycleState.resumed:
        unawaited(_startCamera());
      case AppLifecycleState.inactive:
        // Leave a start that is still running alone, otherwise the camera
        // stays off (black) when the app comes straight back.
        if (!_controller.value.isStarting) unawaited(_controller.stop());
    }
  }

  /// Stop the camera completely before leaving, so the next scan opens cleanly.
  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    try {
      await _controller.stop().timeout(const Duration(seconds: 2));
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_sub?.cancel());
    unawaited(_countSub?.cancel());
    _sub = null;
    unawaited(_controller.dispose());
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy || capture.barcodes.isEmpty) return;
    final raw = capture.barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;

    // Ignore the same card being held in front of the camera (3 s cooldown).
    final now = DateTime.now();
    if (raw == _lastRaw && now.difference(_lastAt) < const Duration(seconds: 3)) return;
    _lastRaw = raw;
    _lastAt = now;

    _busy = true;
    try {
      final code = extractFacultyCode(raw);
      var r = await AppDb.instance.markAttendance(widget.meeting, code);

      if (r.outcome == MarkOutcome.unknown && mounted) {
        HapticFeedback.heavyImpact();
        setState(() {
          _result = r;
          _rawText = raw;
        });
        final add = (Session.instance.current?.isAdmin ?? false) ? await _askAddUnknown(code) : false;
        if (add == true && mounted) {
          final f = await showFacultyForm(context, presetCode: code);
          if (f != null) {
            await AppDb.instance.saveFaculty(f);
            r = await AppDb.instance.markAttendance(widget.meeting, f.code);
          }
        }
      }

      if (!mounted) return;
      if (r.outcome == MarkOutcome.present || r.outcome == MarkOutcome.late) {
        HapticFeedback.mediumImpact();
        SystemSound.play(SystemSoundType.click);
      } else if (r.outcome == MarkOutcome.duplicate) {
        HapticFeedback.lightImpact();
      }
      setState(() {
        _result = r;
        _rawText = raw;
      });
      _lastAt = DateTime.now(); // restart cooldown after dialogs
    } finally {
      _busy = false;
    }
  }

  Future<bool?> _askAddUnknown(String code) => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Not registered'),
          content: Text('Faculty code “$code” is not in the faculty list.\n\nAdd this faculty now and mark attendance?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Skip')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add & mark')),
          ],
        ),
      );

  Widget _cameraError(BuildContext context, MobileScannerException error) {
    final msg = switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied =>
        'Camera permission is off.\nOpen Settings → Apps → CoordiNet → Permissions → Camera → Allow.',
      MobileScannerErrorCode.unsupported => 'This phone does not support camera scanning.',
      _ => 'Camera could not start.\nClose other apps using the camera, then tap Retry.',
    };
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.no_photography, color: Colors.white, size: 48),
          const SizedBox(height: 12),
          Text(msg, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
          const SizedBox(height: 8),
          Text('(${error.errorCode.name}${error.errorDetails?.message != null ? ': ${error.errorDetails!.message}' : ''})',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _restartCamera,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _close),
        title: Text('Scanning • $_count marked'),
        actions: [
          IconButton(
            icon: const Icon(Icons.flash_on),
            tooltip: 'Torch',
            onPressed: () => _controller.toggleTorch(),
          ),
          IconButton(
            icon: const Icon(Icons.cameraswitch),
            tooltip: 'Switch camera',
            onPressed: () => _controller.switchCamera(),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          flex: 3,
          child: Stack(fit: StackFit.expand, children: [
            MobileScanner(controller: _controller, errorBuilder: _cameraError),
            IgnorePointer(
              child: Center(
                child: Container(
                  width: 300,
                  height: 200,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white, width: 3),
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
            const Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: IgnorePointer(
                child: Text('Hold the ID card barcode or QR inside the box',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 16, shadows: [Shadow(blurRadius: 4)])),
              ),
            ),
          ]),
        ),
        Expanded(flex: 2, child: _ResultPanel(result: _result, raw: _rawText)),
      ]),
      ),
    );
  }
}

class _ResultPanel extends StatelessWidget {
  final MarkResult? result;
  final String raw;
  const _ResultPanel({required this.result, required this.raw});

  @override
  Widget build(BuildContext context) {
    final r = result;
    if (r == null) {
      return const Center(child: Text('Waiting for first scan…', style: TextStyle(fontSize: 18)));
    }
    final (Color color, IconData icon, String title) = switch (r.outcome) {
      MarkOutcome.present => (Colors.green, Icons.check_circle, 'PRESENT'),
      MarkOutcome.late => (Colors.orange, Icons.schedule, 'LATE'),
      MarkOutcome.duplicate => (Colors.blueGrey, Icons.info, 'ALREADY MARKED'),
      MarkOutcome.unknown => (Colors.red, Icons.error, 'NOT REGISTERED'),
    };
    final t = r.time == null ? '' : DateFormat('h:mm:ss a').format(r.time!);
    return Container(
      width: double.infinity,
      color: color.withValues(alpha: 0.12),
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: color, size: 36),
            const SizedBox(width: 10),
            Text(title, style: TextStyle(color: color, fontSize: 24, fontWeight: FontWeight.bold)),
          ]),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Photo, so the coordinator can check it is the right person.
            if (r.faculty != null) ...[
              FacultyAvatar(key: ValueKey(r.code), code: r.code, name: r.faculty!.name, radius: 36),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (r.faculty != null)
                  Text(r.faculty!.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                Text('Code: ${r.code}'
                    '${r.faculty != null && r.faculty!.department.isNotEmpty ? '   •   ${r.faculty!.department}' : ''}'),
                if (t.isNotEmpty) Text(r.outcome == MarkOutcome.duplicate ? 'First scanned at $t' : 'Time: $t'),
              ]),
            ),
          ]),
          const SizedBox(height: 6),
          Text('Code read: $raw',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.grey)),
        ]),
      ),
    );
  }
}
