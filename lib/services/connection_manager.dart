// connection manager — the orchestrator
// discover → connect → parse → apply to UIState
//
// one class ties it all together:
//   1. discover comma device via mDNS
//   2. connect WebRTC (video + data channel)
//   3. parse incoming telemetry via adapter
//   4. dispatch to UIState
//   5. reconnect on failure

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart' show CameraMode;
import 'package:opview/services/discovery.dart';
import 'package:opview/services/transport.dart';
import 'package:opview/services/adapter.dart';
import 'package:opview/services/data_watchdog.dart';
import 'package:opview/services/video_watchdog.dart';
import 'package:opview/services/impl/mdns_discovery.dart';
import 'package:opview/services/impl/webrtc_transport.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/services/wake_lock_service.dart' as wake_lock;
import 'package:opview/system/webrtc/webrtcd_api.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

// retry config
const _retryDelay = Duration(seconds: 2);

// delay before re-discovery after all retries exhausted
const _rediscoverDelay = Duration(seconds: 15);

// SharedPreferences key for cached host
const _cachedHostKey = 'last_known_host';

// SharedPreferences key for a host the user typed in (skips discovery)
const _manualHostKey = 'manual_host';

// camera switching thresholds (augmented_road_view.py:29-30)
const wideCamMaxSpeed = 10.0;  // m/s — switch to wide below this
const roadCamMinSpeed = 15.0;  // m/s — switch to road above this

class ConnectionManager {
  final UIState _uiState;
  final Discovery _discovery;
  final Transport _transport;
  final TelemetryAdapter _adapter;

  dynamic get videoRenderer => _transport.videoRenderer;

  /// the camera's video track id while connected (only with the WebRTC transport)
  ValueListenable<String?>? get videoTrackId {
    final t = _transport;
    return t is WebRTCTransport ? t.videoTrackId : null;
  }

  /// each chunk from the data channel as it arrives, before it is read (Record keeps them)
  void Function(String chunk)? onChunk;

  ConnectionManager(
    this._uiState, {
    Discovery? discovery,
    Transport? transport,
    TelemetryAdapter? adapter,
  })  : _discovery = discovery ?? MdnsDiscovery(),
        _transport = transport ?? WebRTCTransport(),
        _adapter = adapter ?? CerealAdapter();

  String? _host;

  /// address of the comma in use or being tried, if any
  String? get host => _host;
  StreamSubscription? _deviceSub;
  StreamSubscription? _dataSub;
  StreamSubscription? _stateSub;
  Timer? _retryTimer;
  final _connectivity = Connectivity();
  StreamSubscription? _connectivitySub;
  bool _hadWifi = false;
  bool _connecting = false;
  bool _paused = false;
  bool _discovering = false;   // guard against duplicate _startDiscovery() (start() + connectivity race)
  bool _reconnecting = false;  // guard against re-entrant _scheduleReconnect
  int _connectEpoch = 0;       // invalidate stale in-flight connects
  int _retryCount = 0;
  static const _maxRetries = 3;

  // telemetry that stops while the video keeps playing: flag it, then rebuild
  final _watchdog = DataWatchdog();
  Timer? _watchdogTimer;
  String _streamType = 'road';

  // the video that stays black while the data keeps coming: put it back on screen, or rebuild
  final _videoWatchdog = VideoWatchdog();
  Timer? _videoTimer;
  bool _videoChecking = false;

  /// update status line shown on the connecting overlay
  void _setStatus(String msg) {
    final now = DateTime.now();
    final ts = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    debugPrint('[opview] $msg');
    _uiState.addConnectionStatus('[$ts] $msg');
    if (!_uiState.isConnected) _uiState.notifyNow();
  }

  /// start discovery + auto-connect + network monitoring
  /// tries cached host first for fast reconnect, mDNS in parallel as fallback
  void start() async {
    _listenConnectivity();

    final manualHost = await loadManualHost();
    if (manualHost != null) {
      _setStatus('using manual host $manualHost');
      _host = manualHost;
      _connect();
      return;
    }

    final cachedHost = await _loadCachedHost();
    if (cachedHost != null && await _isOnSameSubnet(cachedHost)) {
      _setStatus('trying cached host $cachedHost');
      _host = cachedHost;
      _startDiscovery(); // mDNS in parallel as fallback
      _connect();
    } else {
      if (cachedHost != null) {
        _setStatus('cached host $cachedHost on different subnet, skipping');
      }
      _setStatus('searching for comma device…');
      _startDiscovery();
    }
  }

  /// monitor WiFi state — restart discovery when WiFi connects
  void _listenConnectivity() {
    _connectivitySub?.cancel();
    _connectivitySub = _connectivity.onConnectivityChanged.listen((result) {
      final hasWifi = result.contains(ConnectivityResult.wifi);
      if (hasWifi && !_hadWifi) {
        _setStatus('WiFi connected, searching…');
        _hadWifi = true;
        if (_host == null && !_paused) {
          _startDiscovery();
        }
      } else if (!hasWifi && _hadWifi) {
        _hadWifi = false;
      }
    });
  }

  Future<void> _startDiscovery() async {
    if (_discovering) return; // already searching — avoid duplicate mDNS sessions
    _discovering = true;
    _deviceSub?.cancel();
    _deviceSub = _discovery.devices.listen(_onDeviceFound);
    await _discovery.start();
  }

  void _stopDiscovery() {
    if (!_discovering) return;
    _discovering = false;
    _discovery.stop();
  }

  /// first device found → connect (or update host if cached attempt is still in-flight)
  void _onDeviceFound(DiscoveredDevice device) {
    if (_uiState.isConnected) return; // already connected via cached host
    _host = device.host;
    _setStatus('found ${device.displayName} at ${device.host}');
    _stopDiscovery();
    if (!_connecting) _connect();
  }

  Future<void> _connect() async {
    if (_connecting || _host == null || _paused) return;
    _connecting = true;
    _reconnecting = false;
    final epoch = ++_connectEpoch;

    // cancel stale listeners before attempting new connection
    _stateSub?.cancel();
    _stateSub = null;

    try {
      _setStatus('connecting to $_host (camera: $_streamType)');
      await _transport.connect(_host!, camera: _streamType);
      if (epoch != _connectEpoch) return; // superseded by newer connect
      _retryCount = 0;
      _listenData();
      _listenState();
      _startWatchdog();
      _setConnected(true);
      _stopDiscovery(); // connected — stop any parallel mDNS
      _saveCachedHost(_host!);
      _setStatus('connected');
    } catch (e) {
      if (epoch != _connectEpoch) return; // superseded, don't reconnect
      _setStatus('connection failed: $e');
      _scheduleReconnect();
    } finally {
      if (epoch == _connectEpoch) _connecting = false;
    }
  }

  /// listen to data channel → adapter → UIState
  void _listenData() {
    _dataSub?.cancel();
    _dataSub = _transport.dataStream.listen((chunk) {
      final reason = parseDisconnect(chunk);
      if (reason != null) {
        _onServerDisconnect(reason);
        return;
      }
      if (_watchdog.onData()) _setDataStale(false);
      onChunk?.call(chunk);
      _adapter.apply(_uiState, chunk);
      _switchStreamIfNeeded();
    });
  }

  void _startWatchdog() {
    _watchdog.connected();
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _checkData());
    _videoWatchdog.connected();
    _videoTimer?.cancel();
    if (_transport is WebRTCTransport) {
      _videoTimer = Timer.periodic(const Duration(seconds: 1), (_) => _checkVideo());
    }
  }

  Future<void> _checkVideo() async {
    final t = _transport;
    if (t is! WebRTCTransport || _videoChecking) return;
    if (_paused || _connecting || !_uiState.isConnected) return;
    _videoChecking = true;
    final epoch = _connectEpoch;
    try {
      final frames = await t.videoFramesDecoded();
      // the session changed while WebRTC was asked
      if (epoch != _connectEpoch || _paused || _connecting || !_uiState.isConnected) return;
      switch (_videoWatchdog.check(framesDecoded: frames, showing: t.videoShowing)) {
        case VideoAction.none:
          return;
        case VideoAction.rebind:
          _setStatus('video decoded but not on screen, attaching it again');
          t.rebindVideo();
        case VideoAction.restart:
          // the same as reopening the app: a fresh session, which starts with a full frame
          _setStatus('no video, rebuilding the session (${_videoWatchdog.restarts})');
          _teardown();
          _retryCount = 0;
          _connect();
      }
    } finally {
      _videoChecking = false;
    }
  }

  void _checkData() {
    if (_paused || _connecting || !_uiState.isConnected) return;
    switch (_watchdog.check()) {
      case WatchdogAction.none:
        return;
      case WatchdogAction.stale:
        _setStatus('no data for ${DataWatchdog.staleAfter.inMilliseconds} ms, video still up');
        _setDataStale(true);
      case WatchdogAction.restart:
        // the same as reopening the app: a fresh session with the same camera
        _setStatus('no data, rebuilding the session (${_watchdog.restarts})');
        _setDataStale(true);
        _teardown();
        _retryCount = 0;
        _connect();
    }
  }

  void _setDataStale(bool stale) {
    if (_uiState.dataStale == stale) return;
    _uiState.dataStale = stale;
    _uiState.notifyNow();
  }

  /// webrtcd ended the session: reconnect at once after a timeout (it shuts
  /// down 5 s after the last session ends), but do not fight another viewer
  void _onServerDisconnect(String reason) {
    if (isTakeover(reason)) {
      _setStatus('another viewer took over, reopen opview to reconnect');
      _setConnected(false);
      pause();
      return;
    }
    _setStatus('device ended session ($reason), reconnecting');
    _teardown();
    _retryCount = 0;
    _connect();
  }

  /// which camera to stream (Settings > Comma); a change takes effect with the next message
  CameraMode cameraMode = CameraMode.auto;

  void _switchStreamIfNeeded() {
    final target = cameraTarget(cameraMode,
        longitudinalControl: _uiState.longitudinalControl, vEgo: _uiState.vEgo, current: _streamType);
    if (target == _streamType) return;
    _streamType = target;
    _uiState.streamType = target;
    _setStatus('camera switch → $_streamType');
    // immediate reconnect — no retry counting
    _teardown();
    _retryCount = 0;
    _connect();
  }

  /// listen for connection state → reconnect on failure
  void _listenState() {
    _stateSub?.cancel();
    _stateSub = _transport.stateStream.listen((state) {
      if (state == TransportState.failed) {
        _setStatus('connection lost');
        _scheduleReconnect();
      }
    });
  }

  /// update connection state + toggle screen wake lock
  void _setConnected(bool connected) {
    if (_uiState.isConnected == connected) return;
    _uiState.isConnected = connected;
    _uiState.notifyNow();
    wake_lock.setKeepScreenOn(connected && _keepScreenOn);
  }

  bool _keepScreenOn = true;

  /// Settings > Display: keep the head unit's screen on while connected
  set keepScreenOn(bool value) {
    if (value == _keepScreenOn) return;
    _keepScreenOn = value;
    wake_lock.setKeepScreenOn(_uiState.isConnected && value);
  }

  /// cancel all timers and subscriptions (but keep _host and _deviceSub)
  void _teardown() {
    _connectEpoch++;  // invalidate any in-flight _transport.connect()
    _retryTimer?.cancel();
    _watchdogTimer?.cancel();
    _videoTimer?.cancel();
    _dataSub?.cancel();
    _stateSub?.cancel();
    _stateSub = null;
    _adapter.reset();
    _connecting = false;
    _reconnecting = false;
    _transport.close();  // close current connection immediately
  }

  /// exponential backoff reconnect, fall back to re-discovery after max retries
  void _scheduleReconnect() {
    // prevent re-entrant calls (state listener + catch block firing together)
    if (_reconnecting || _paused) return;
    _reconnecting = true;

    _retryTimer?.cancel();
    _watchdogTimer?.cancel();
    _videoTimer?.cancel();
    _dataSub?.cancel();
    _stateSub?.cancel();
    _stateSub = null;
    _adapter.reset();
    _transport.close();  // free server-side session
    _setDataStale(false);
    _setConnected(false);

    _retryCount++;

    if (_retryCount > _maxRetries) {
      // give up on this host, wait then re-discover
      _setStatus('$_maxRetries retries failed, re-discovering in ${_rediscoverDelay.inSeconds}s');
      _host = null;
      _retryCount = 0;
      _retryTimer = Timer(_rediscoverDelay, () {
        if (_paused) return;
        _reconnecting = false;
        _startDiscovery();
      });
      return;
    }

    _setStatus('retry $_retryCount/$_maxRetries in ${_retryDelay.inSeconds}s');
    _retryTimer = Timer(_retryDelay, () {
      _reconnecting = false;
      _connect();
    });
  }

  /// stop all activity — call when app goes to background
  void pause() {
    if (_paused) return;
    _paused = true;
    _setStatus('paused');
    _teardown();
  }

  /// tear down current connection and re-discover
  /// tries cached host first, mDNS in parallel (handles IP changes)
  void reconnect() {
    _paused = false;
    _setStatus('reconnecting…');
    _teardown();
    _retryCount = 0;
    _host = null;
    start();
  }

  /// host the user typed in, or null to use discovery
  Future<String?> loadManualHost() async {
    final prefs = await SharedPreferences.getInstance();
    final host = prefs.getString(_manualHostKey)?.trim();
    return (host == null || host.isEmpty) ? null : host;
  }

  /// set (or clear with null/empty) the manual host, then reconnect
  /// route the comma to [lat], [lon] (navd plans it), or clear the destination with null.
  /// webrtcd answers with navDestinationResult (UIState.navDestinationError)
  Future<bool> sendNavDestination((double, double)? dest) {
    _uiState.navDestinationError = null;
    final data = dest == null ? null : {'latitude': dest.$1, 'longitude': dest.$2};
    return _transport.send(jsonEncode({'type': 'navDestination', 'data': data}));
  }

  Future<void> setManualHost(String? host) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = host?.trim() ?? '';
    if (trimmed.isEmpty) {
      await prefs.remove(_manualHostKey);
    } else {
      await prefs.setString(_manualHostKey, trimmed);
    }
    _stopDiscovery();
    reconnect();
  }

  Future<String?> _loadCachedHost() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_cachedHostKey);
  }

  void _saveCachedHost(String host) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cachedHostKey, host);
  }

  /// check if a host IP is on the same /24 subnet as any local interface
  /// catches network switches (e.g. home wifi → hotspot, even within 192.168.x.x)
  Future<bool> _isOnSameSubnet(String host) async {
    try {
      final hostAddr = InternetAddress.tryParse(host);
      if (hostAddr == null) return true; // hostname, not IP — let it try

      final hostBytes = hostAddr.rawAddress;
      if (hostBytes.length != 4) return true; // IPv6 — skip check

      final interfaces = await NetworkInterface.list();
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type != InternetAddressType.IPv4) continue;
          final localBytes = addr.rawAddress;
          // /24 match: same first three octets
          if (localBytes[0] == hostBytes[0] &&
              localBytes[1] == hostBytes[1] &&
              localBytes[2] == hostBytes[2]) {
            return true;
          }
        }
      }
      return false;
    } catch (e) {
      debugPrint('[opview] subnet check failed: $e');
      return true; // fail open — let it try
    }
  }

  Future<void> dispose() async {
    _retryTimer?.cancel();
    _connectivitySub?.cancel();
    _teardown();
    _deviceSub?.cancel();
    _discovery.dispose();
    await _transport.dispose();
  }
}

/// the camera stream to show. Auto: the wide camera at low speed under openpilot
/// longitudinal control, with speed hysteresis (augmented_road_view.py:122-136); Road and
/// Wide never switch
String cameraTarget(CameraMode mode, {required bool longitudinalControl, required double vEgo, required String current}) {
  switch (mode) {
    case CameraMode.road:
      return 'road';
    case CameraMode.wide:
      return 'wideRoad';
    case CameraMode.auto:
      if (!longitudinalControl) return 'road';
      if (vEgo < wideCamMaxSpeed) return 'wideRoad';
      if (vEgo > roadCamMinSpeed) return 'road';
      return current;  // in between: keep what is showing
  }
}
