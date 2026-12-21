// Saves a file straight to the computer's Downloads folder in the web
// version. On the phone this does nothing (returns false) and the file is
// shared instead (WhatsApp, Gmail, Drive, Files…).
export 'download_stub.dart' if (dart.library.js_interop) 'download_web.dart';
