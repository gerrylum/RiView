// the phone's safe area on the web: Flutter reports none when it draws into an element of the
// page (web/index.html), so the page measures it
export 'web_insets_stub.dart' if (dart.library.js_interop) 'web_insets_web.dart';
