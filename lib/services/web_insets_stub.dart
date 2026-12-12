import 'package:flutter/widgets.dart';

/// not on the web: use screen size instead
bool isPhoneUserAgent() => false;

/// not on the web: Flutter's own safe area stands
EdgeInsets? webSafeArea() => null;

/// not on the web: never changes
final Listenable webSafeAreaChanged = ValueNotifier(0);
