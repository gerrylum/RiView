// the recorded clips on the web (an iPhone PWA): no file system, so they live in IndexedDB
export 'web_clip_store_stub.dart' if (dart.library.js_interop) 'web_clip_store_web.dart';
