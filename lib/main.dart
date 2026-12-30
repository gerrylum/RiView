// opview — openpilot onroad UI
// entry point: landscape (phones may turn), immersive, go

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // the app's pictures decoded behind the loading screen: drawn first time, the menu's logo popped in a moment after
  // the rest of the app. At most a second, so a picture that fails never holds up the start
  await precacheIcons().timeout(const Duration(seconds: 1), onTimeout: () {});

  applyOrientations();

  // immersive fullscreen — no status bar, no nav bar
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  // keep screen on: handled via FLAG_KEEP_SCREEN_ON in MainActivity.kt

  runApp(const OpviewApp());
}

/// every picture under assets/icons/ into the image cache, where Image.asset finds it already decoded
Future<void> precacheIcons() async {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  await Future.wait([
    for (final name in manifest.listAssets().where((a) => a.startsWith('assets/icons/') && a.endsWith('.png')))
      () {
        final done = Completer<void>();
        final stream = AssetImage(name).resolve(ImageConfiguration.empty);
        late final ImageStreamListener listener;
        listener = ImageStreamListener((_, __) {
          stream.removeListener(listener);
          if (!done.isCompleted) done.complete();
        }, onError: (_, __) {
          if (!done.isCompleted) done.complete();
        });
        stream.addListener(listener);
        return done.future;
      }(),
  ]);
}
