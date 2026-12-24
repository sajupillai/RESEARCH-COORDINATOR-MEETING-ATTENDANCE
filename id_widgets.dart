// Department picker, ID-card barcode scanner and barcode display, used in
// sign-up, the faculty form and the admin's user editor.

import 'package:barcode/barcode.dart' as bc;
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../db.dart';

/// Dropdown of all departments (the admin's list plus any already used in
/// the faculty list). With [allowNew], a "+ New department" option lets the
/// admin add one on the spot; it is saved to the list straight away.
class DepartmentField extends StatefulWidget {
  final String value;
  final ValueChanged<String> onChanged;
  final bool allowNew;
  final bool required;
  const DepartmentField({
    super.key,
    required this.value,
    required this.onChanged,
    this.allowNew = false,
    this.required = true,
  });

  @override
  State<DepartmentField> createState() => _DepartmentFieldState();
}

class _DepartmentFieldState extends State<DepartmentField> {
  static const _newKey = '__new__';
  late final Stream<List<String>> _stream = AppDb.instance.departmentsStream();

  Future<void> _addNew() async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New department'),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Department name', hintText: 'e.g. AI&DS'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Add')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await AppDb.instance.addDepartment(name);
    } catch (_) {
      // Saved with the faculty record anyway.
    }
    widget.onChanged(name);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<String>>(
      stream: _stream,
      builder: (context, snap) {
        final names = [...?snap.data];
        if (widget.value.isNotEmpty && !names.contains(widget.value)) names.add(widget.value);
        if (names.isEmpty && !widget.allowNew) {
          // No list yet (new installation): type it.
          return TextFormField(
            initialValue: widget.value,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Department', prefixIcon: Icon(Icons.apartment)),
            onChanged: widget.onChanged,
            validator: (v) => widget.required && (v == null || v.trim().isEmpty) ? 'Required' : null,
          );
        }
        return DropdownButtonFormField<String>(
          initialValue: widget.value.isEmpty ? null : widget.value,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Department',
            prefixIcon: const Icon(Icons.apartment),
            helperText: snap.hasData ? null : 'Loading departments…',
          ),
          items: [
            for (final n in names) DropdownMenuItem(value: n, child: Text(n)),
            if (widget.allowNew)
              const DropdownMenuItem(
                value: _newKey,
                child: Row(children: [Icon(Icons.add, size: 18), SizedBox(width: 6), Text('New department…')]),
              ),
          ],
          onChanged: (v) {
            if (v == _newKey) {
              _addNew();
            } else if (v != null) {
              widget.onChanged(v);
            }
          },
          validator: (v) => widget.required && (v == null || v.isEmpty || v == _newKey) ? 'Choose a department' : null,
        );
      },
    );
  }
}

/// Opens the camera and returns the first barcode / QR value read.
Future<String?> scanOneBarcode(BuildContext context) =>
    Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const _ScanOnePage()));

class _ScanOnePage extends StatefulWidget {
  const _ScanOnePage();

  @override
  State<_ScanOnePage> createState() => _ScanOnePageState();
}

class _ScanOnePageState extends State<_ScanOnePage> {
  final _ctl = MobileScannerController();
  bool _done = false;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan your ID card')),
      body: Stack(children: [
        MobileScanner(
          controller: _ctl,
          onDetect: (cap) async {
            final v = cap.barcodes.map((b) => b.rawValue ?? '').firstWhere((x) => x.isNotEmpty, orElse: () => '');
            if (v.isEmpty || _done) return;
            _done = true;
            await _ctl.stop();
            if (context.mounted) Navigator.pop(context, v.trim());
          },
        ),
        const Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('Hold the barcode on your ID card inside the camera view',
                style: TextStyle(color: Colors.white, fontSize: 15, shadows: [Shadow(blurRadius: 4)])),
          ),
        ),
      ]),
    );
  }
}

/// Draws a Code 128 barcode (with the value printed under it).
class BarcodeView extends StatelessWidget {
  final String value;
  final double height;
  const BarcodeView(this.value, {super.key, this.height = 110});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth.isFinite ? box.maxWidth.clamp(160.0, 420.0) : 320.0;
          return Container(
            color: Colors.white,
            padding: const EdgeInsets.all(12),
            child: CustomPaint(size: Size(w, height), painter: _BarcodePainter(value)),
          );
        },
      );
}

class _BarcodePainter extends CustomPainter {
  final String value;
  _BarcodePainter(this.value);

  @override
  void paint(Canvas canvas, Size size) {
    final black = Paint()..color = Colors.black;
    try {
      for (final e in bc.Barcode.code128().make(value, width: size.width, height: size.height, drawText: true, fontHeight: 16)) {
        if (e is bc.BarcodeBar && e.black) {
          canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), black);
        } else if (e is bc.BarcodeText) {
          final tp = TextPainter(
            text: TextSpan(text: e.text, style: const TextStyle(color: Colors.black, fontSize: 15, letterSpacing: 1.5)),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(canvas, Offset(e.left + (e.width - tp.width) / 2, e.top));
        }
      }
    } catch (_) {
      final tp = TextPainter(
        text: TextSpan(text: 'Cannot draw "$value" as a barcode', style: const TextStyle(color: Colors.red)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      tp.paint(canvas, Offset.zero);
    }
  }

  @override
  bool shouldRepaint(_BarcodePainter old) => old.value != value;
}

/// Bottom sheet with a person's barcode, for scanning from the phone screen
/// when the ID card is not at hand (or for printing on a new card).
Future<void> showBarcodeSheet(BuildContext context, {required String name, required String value}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('Show this to the scanner at a meeting', style: TextStyle(color: Colors.grey)),
            const SizedBox(height: 16),
            BarcodeView(value),
            const SizedBox(height: 8),
            const Text('Tip: turn the screen brightness up.', style: TextStyle(fontSize: 12, color: Colors.grey)),
          ]),
        ),
      ),
    );
