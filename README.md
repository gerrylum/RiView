<p align="center">
  <img src="assets/logo.png" width="128" alt="opview">
</p>

# opview

**English** | [繁體中文](README_zh-TW.md)

A clone of [openpilot](https://github.com/commaai/openpilot)'s stock onroad UI, built in Flutter for iOS and Android.
No 3D library needed. All projection is pure 3x3 matrix math in Dart.

<p align="center">
  <a href="https://youtube.com/shorts/r0O_RzXd_0k">
    <img src="https://img.youtube.com/vi/r0O_RzXd_0k/maxresdefault.jpg" width="600" alt="opview demo">
  </a>
</p>

## Usage

1. Connect your phone to the **same WiFi network** as your comma device
2. Install and open opview
3. Once the device is onroad, you'll see the live road camera with the full openpilot HUD overlay

**Requirements:**
- [openpilot](https://github.com/commaai/openpilot) with webrtcd enabled (see below), or [dragonpilot](https://github.com/dragonpilot-community/dragonpilot) 0.10.3+
- Phone and comma device on the same local network
- The comma device's `webrtcd` service must be reachable on port 5001 (default on stock openpilot)

**Enabling webrtcd on stock openpilot:**

In `selfdrive/manager/process_config.py`, find the `webrtcd` and `stream_encoderd` entries and change their condition from `notcar` to `or_(notcar, only_onroad)`:
```python
PythonProcess("webrtcd", "system.webrtc.webrtcd", or_(notcar, only_onroad)),
NativeProcess("stream_encoderd", "system/loggerd", ["./encoderd", "--stream"], or_(notcar, only_onroad)),
```

**Fixing audio device error (ALSA "Device unavailable"):**

If you see a `500` error when connecting with a traceback mentioning `pa_linux_alsa.c` and `OSError: [Errno -9985] Device unavailable`, webrtcd is failing to open an audio input device. To fix this, in `system/webrtc/webrtcd.py`, wrap the audio stream initialization in a try/except:
```python
# around line 144, change:
builder.add_audio_stream(AudioInputStreamTrack() if not debug_mode else AudioStreamTrack())

# to:
try:
    builder.add_audio_stream(AudioInputStreamTrack() if not debug_mode else AudioStreamTrack())
except OSError:
    pass
```

## Architecture

```
├── assets/
│   ├── logo.svg                           # the icon as a vector (scripts/make_logo.py)
│   └── logo.png                           # Source icon (generates all app icons)
├── scripts/
│   ├── build.sh                           # Build script (Android/iOS/web)
│   ├── serve_web.py                       # On-device server for the web build + /stream proxy
│   ├── release.sh                         # Bump version, tag, push (CI publishes)
│   └── generate_icons.py                  # Icon generator from logo.png
├── web/                                   # PWA shell (index.html, manifest, icons)
├── lib/
│   ├── main.dart                          # Entry point, landscape lock, immersive
│   ├── app.dart                           # MaterialApp shell, lifecycle (pause/resume)
│   ├── common/
│   │   └── transformations.dart           # DEVICE_CAMERAS, rotFromEuler, matmul3x3
│   ├── selfdrive/ui/
│   │   ├── ui_state.dart                  # UIState ChangeNotifier, data-driven refresh
│   │   └── onroad/
│   │       ├── augmented_road_view.dart   # Main screen, layer stack, border, calibration
│   │       ├── model_renderer.dart        # Path, lanes, road edges, lead indicators
│   │       ├── hud_renderer.dart          # Speed display, MAX cruise box, header gradient
│   │       └── alert_renderer.dart        # Severity-colored alert banners
│   ├── system/webrtc/
│   │   ├── webrtc_client.dart             # PeerConnection, H264 SDP preference
│   │   └── webrtcd_api.dart               # POST /stream SDP exchange
│   ├── services/
│   │   ├── discovery.dart                 # Abstract discovery interface
│   │   ├── transport.dart                 # Abstract transport interface
│   │   ├── adapter.dart                   # Abstract telemetry adapter interface
│   │   ├── connection_manager.dart        # Discovery → Transport → Adapter → UIState
│   │   ├── wake_lock_service.dart         # Screen wake lock toggle (platform channel)
│   │   └── impl/
│   │       ├── mdns_discovery.dart        # mDNS/NSD auto-discovery (Bonjour)
│   │       ├── webrtc_transport.dart      # WebRTC video + data channel
│   │       └── cereal_adapter.dart        # }{ split, NaN sanitize, JSON decode
│   └── data/
│       └── models.dart                    # StreamRequest
└── test/
    ├── transformations_test.dart          # Matrix math, camera configs
    ├── telemetry_parser_test.dart         # (stub)
    ├── ui_state_test.dart                 # All apply methods, derived values
    ├── sdp_test.dart                      # H264 SDP rewriting
    └── models_test.dart                   # Data model serialization
```

## Build

Requires Flutter 3.x.

```bash
# Quick build
scripts/build.sh           # Android (default)
scripts/build.sh ios       # iOS (requires macOS + Xcode)
scripts/build.sh web       # Web / PWA → out/opview-web

# Or manually
flutter build apk --release
flutter build ios --release
flutter build web --release --no-web-resources-cdn --dart-define=WEBRTC_USE_HTML_ELEMENT_VIEW=true
```

## Release

```bash
scripts/release.sh              # bump patch (0.1.0 → 0.1.1)
scripts/release.sh minor        # bump minor (0.1.0 → 0.2.0)
scripts/release.sh major        # bump major (0.1.0 → 1.0.0)
scripts/release.sh 0.3.0        # set explicit version
```

This bumps `pubspec.yaml`, commits, tags, and pushes. GitHub Actions CI then builds the APK and creates a GitHub Release automatically.

## Platform Notes

- **Android phones/tablets** — works out of the box
- **Android headunits** — works, `minSdk 21` covers most aftermarket units
- **iOS** — not yet test built, Bonjour entitlements pre-configured in Info.plist
- **iPhone (PWA)** — see below
- **Android Auto / Apple CarPlay** — not supported. Both platforms restrict apps to navigation, media, messaging, or EV charging categories and enforce template-based UIs with no custom rendering surfaces

### iPhone (PWA)

Browsers can't do mDNS or call webrtcd on another origin, so the web build is served from the comma device itself, with `/stream` proxied to webrtcd.

1. `scripts/build.sh web` (or download the `opview-web` artifact from CI)
2. Copy `out/opview-web` to the device, e.g. `scp -r out/opview-web comma@<device-ip>:/data/`
3. Each drive, over SSH (e.g. Termius on the iPhone): `nohup python3 /data/opview-web/serve_web.py --port 5050 > /tmp/serve_web.log 2>&1 &` (standard library only; stops when the device powers off)
4. On the iPhone (same network, e.g. its Personal Hotspot), open `http://<device-name>.local:5050` in Safari → Share → **Add to Home Screen**. The `.local` name works on any network; the IP works too.

The device must run webrtcd onroad (see Usage; some forks have an "opview streaming" toggle under Developer settings). Limits vs. the native apps: the address is entered once in Safari instead of discovered; recording, the Gallery and the in-app updater need the native app; keep-screen-on is unavailable (browsers only allow it over HTTPS), so set Auto-Lock to Never while driving.

## Branches

| Branch | Description |
|--------|-------------|
| `main` | Stable release |
| `perf-optimizations` | Experimental performance improvements |

## Ported From

| Source | What |
|--------|------|
| `openpilot/selfdrive/ui/` | UIState, augmented_road_view, model_renderer, hud_renderer, alert_renderer |
| `openpilot/common/transformations/` | Camera intrinsics, rotFromEuler, view_frame_from_device_frame |
| `openpilot/system/webrtc/webrtcd.py` | POST /stream API, data channel format |
| `dashy` | Video-scale-aware calibration, H264 SDP rewriting, NaN handling, }{ splitting, NSD discovery |

## License

See [LICENSE](LICENSE).
