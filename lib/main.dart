// opview — openpilot onroad UI
// entry point: landscape (phones may turn), immersive, go

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/selfdrive/ui/shell/app_shell.dart' show isPhoneScreen;
import 'app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // head units, the EVPlay and tablets stay landscape, like the real thing; a phone turns either way
  final display = WidgetsBinding.instance.platformDispatcher.displays.first;
  SystemChrome.setPreferredOrientations(isPhoneScreen(display.size / display.devicePixelRatio)
      ? DeviceOrientation.values
      : [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);

  // immersive fullscreen — no status bar, no nav bar
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  // keep screen on: handled via FLAG_KEEP_SCREEN_ON in MainActivity.kt

  runApp(const OpviewApp());
}
