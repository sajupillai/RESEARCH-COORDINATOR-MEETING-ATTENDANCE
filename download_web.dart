import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Starts a browser download of [bytes] named [name].
bool downloadBytes(Uint8List bytes, String name, String mime) {
  try {
    final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime));
    final url = web.URL.createObjectURL(blob);
    final a = web.HTMLAnchorElement()
      ..href = url
      ..download = name;
    web.document.body?.appendChild(a);
    a.click();
    a.remove();
    Future<void>.delayed(const Duration(seconds: 5), () => web.URL.revokeObjectURL(url));
    return true;
  } catch (_) {
    return false;
  }
}
