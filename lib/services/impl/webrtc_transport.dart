// WebRTC transport implementation
// Connects to webrtcd for video + data channel

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:opview/services/transport.dart';
import 'package:opview/system/webrtc/webrtc_client.dart';

class WebRTCTransport implements Transport {
  final WebRTCClient _client = WebRTCClient();
  final _stateController = StreamController<TransportState>.broadcast();

  StreamSubscription? _clientStateSub;

  @override
  Stream<String> get dataStream => _client.dataStream;

  @override
  Stream<TransportState> get stateStream => _stateController.stream;

  @override
  dynamic get videoRenderer => _client.videoRenderer;

  /// the camera's video track id while there is one
  ValueListenable<String?> get videoTrackId => _client.videoTrackId;

  /// the video watchdog's view: frames decoded this session (null: unknown), a picture on the
  /// renderer, and putting the stream on the renderer again
  Future<int?> videoFramesDecoded() => _client.videoFramesDecoded();
  bool get videoShowing => _client.videoShowing;
  void rebindVideo() => _client.rebindVideo();

  @override
  Future<void> connect(String host, {String camera = 'road'}) async {
    // Listen to WebRTC connection state and translate to TransportState
    _clientStateSub?.cancel();
    _clientStateSub = _client.stateStream.listen((state) {
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnecting:
          _stateController.add(TransportState.connecting);
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          _stateController.add(TransportState.connected);
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          _stateController.add(TransportState.failed);
        default:
          break;
      }
    });

    await _client.connect(host, camera: camera);
  }

  @override
  Future<bool> send(String message) => _client.send(message);

  @override
  Future<void> close() async {
    _clientStateSub?.cancel();
    _clientStateSub = null;
    await _client.close();
  }

  @override
  Future<void> dispose() async {
    _clientStateSub?.cancel();
    await _client.dispose();
    await _stateController.close();
  }
}
