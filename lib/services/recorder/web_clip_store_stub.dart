import 'dart:typed_data';

import 'clip_store.dart';

/// not on the web: the clips are files (ClipStore)
ClipStore? webClipStore() => null;

/// not on the web: play the clip's file
Future<String?> webClipUrl(String videoPath) async => null;

void revokeWebClipUrl(String url) {}

/// not on the web: the recorder writes a .jpg beside the clip
Future<Uint8List?> webClipThumbnail(String videoPath) async => null;
