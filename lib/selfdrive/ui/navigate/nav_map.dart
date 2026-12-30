// the map for Navigate and the mini map while driving: navd's route, the truck (comma GPS) and the
// destination on Mapbox's map. Heading up while it follows the truck (Gerry 2026-11-05); dragging
// stops following until the recentre button. Between the comma's GPS fixes (about one a second) the
// vector map glides: GpsGlide predicts the truck every frame and the camera follows it, with the
// truck drawn in the middle of the map (2026-12-22).
//
// Two ways to draw it:
//   vector  MapLibre (maplibre_gl) draws Mapbox's vector tiles on the device, on Android, iOS and
//           the web; the labels stay upright as the map turns (Gerry 2026-12-19)
//   raster  flutter_map turns Mapbox's raster tiles, labels and all: in tests, in a frame rendered
//           offscreen (Export, under RasterMapScope: a native map view cannot draw there), and if
//           the Mapbox style cannot be loaded

import 'dart:async' show unawaited;
import 'dart:math' show cos, max, min;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/nav/gps_glide.dart';
import 'package:opview/services/nav/mapbox.dart';
import 'package:opview/services/nav/mapbox_style.dart';
import 'package:opview/services/rivian/rivian_data.dart';

const navRouteColor = Color(0xFF3D8BFF);
const navPinColor = Rv.red;

/// where the map starts before any GPS fix: the middle of the US
const _fallbackCenter = LatLng(39.8, -98.6);

/// how far in the map sits while following, and in the mini map
const navFollowZoom = 16.0;
const navMiniZoom = 15.0;

/// the map's rotation for heading up: the map turns against the truck's heading
double headingUpRotation(double bearingDeg) => -bearingDeg;

/// maps below it draw Mapbox's raster tiles in Flutter instead of MapLibre's native map view: for a
/// frame rendered offscreen (Export), where a native view cannot draw
class RasterMapScope extends InheritedWidget {
  const RasterMapScope({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RasterMapScope>() != null;

  @override
  bool updateShouldNotify(RasterMapScope oldWidget) => false;
}

/// the box around [points] (at least one), for the route overview
ml.LatLngBounds routeBounds(List<LatLng> points) {
  var s = points.first.latitude, n = s, w = points.first.longitude, e = w;
  for (final p in points) {
    s = min(s, p.latitude);
    n = max(n, p.latitude);
    w = min(w, p.longitude);
    e = max(e, p.longitude);
  }
  return ml.LatLngBounds(southwest: ml.LatLng(s, w), northeast: ml.LatLng(n, e));
}

/// [c] as MapLibre's #rrggbb
String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

// MapLibre's sources, layers and images for the route, the truck and the pin
const _routeSource = 'riview-route', _meSource = 'riview-me', _destSource = 'riview-dest';
const _meImage = 'riview-me', _pinImage = 'riview-pin';
// the Rivian's trip (Rivian Navigation Sync): its whole outline dotted, and its stops
const _tripSource = 'riview-trip', _stopsSource = 'riview-stops', _chargerImage = 'riview-charger';
const navChargerColor = Rv.orange;

/// what about the Rivian's trip the map draws, to redraw only when that changes (rivianState comes every second)
String _tripKey(RivianTrip? t) => t == null
    ? ''
    : '${t.stops.length}|${t.nextStopIndex}|${t.outline.length}|${t.stops.first.lat},${t.stops.first.lon}|${t.last.lat},${t.last.lon}';
const _noFeatures = <String, dynamic>{'type': 'FeatureCollection', 'features': <dynamic>[]};

Map<String, dynamic> _point(double lat, double lon, [Map<String, dynamic> props = const {}]) => {
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': props,
          'geometry': {
            'type': 'Point',
            'coordinates': [lon, lat],
          },
        },
      ],
    };

/// [icon] drawn into a PNG for MapLibre, [side] logical pixels square at [scale] pixels each: as [_marker] draws it
Future<Uint8List> _iconPng(IconData icon, Color color, double side, double glyph, double scale,
    {Color? disc, double? discSide, Color? halo, double ring = 0}) async {
  final px = (side * scale).ceil().clamp(12, 600).toInt();
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  final c = Offset(px / 2, px / 2);
  if (halo != null) canvas.drawCircle(c, px / 2, Paint()..color = halo);
  if (disc != null) {
    final r = (discSide ?? side) * scale / 2;
    canvas.drawCircle(c, r, Paint()..color = ring > 0 ? Colors.white : disc);
    canvas.drawCircle(c, r - ring * scale, Paint()..color = disc);
  }
  final tp = TextPainter(
    textDirection: TextDirection.ltr,
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: glyph * scale, color: color, height: 1),
    ),
  )..layout();
  tp.paint(canvas, Offset((px - tp.width) / 2, (px - tp.height) / 2));
  tp.dispose();
  final picture = rec.endRecording();
  final img = await picture.toImage(px, px);
  picture.dispose();
  try {
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    img.dispose();
  }
}

/// a round marker: [icon] on a [disc] of [discSide] with a white [ring], in a [halo] of [side]; as [_iconPng] draws it
Widget _marker(Key key, IconData icon, Color color, double side, double glyph,
        {required Color disc, required double discSide, Color? halo, double ring = 0}) =>
    Container(
      key: key,
      width: side,
      height: side,
      alignment: Alignment.center,
      decoration: halo == null ? null : BoxDecoration(color: halo, shape: BoxShape.circle),
      child: Container(
        width: discSide,
        height: discSide,
        decoration: BoxDecoration(
          color: disc,
          shape: BoxShape.circle,
          border: ring > 0 ? Border.all(color: Colors.white, width: ring) : null,
        ),
        child: Icon(icon, color: color, size: glyph),
      ),
    );

class NavMap extends StatefulWidget {
  final UIState uiState;

  /// the mini map's own size multiplier (turn_banner.dart); the interactive map uses Rv.scale
  final double unit;

  /// drag and zoom, with the zoom and recentre buttons
  final bool interactive;

  /// a destination picked but not yet routed by the comma (shown as the pin until navd's own)
  final (double, double)? destination;

  /// show the whole route instead of following the truck (the route preview)
  final bool overview;

  final double zoom;

  /// Mapbox's Navigation Day map instead of Navigation Night (Settings > Navigation)
  final bool light;

  /// the driver's Mapbox token for the tiles; none (or in tests) draws the map without them
  final String? mapKey;

  /// the Night/Day button above the zoom buttons (Gerry 2026-12-11): switches [light]
  final VoidCallback? onToggleStyle;

  /// the part of the map covered by floating UI (the route card, the search pill): routes are framed and the
  /// "No map" note centred in the rest
  final EdgeInsets obscured;

  const NavMap({
    super.key,
    required this.uiState,
    this.unit = 1,
    this.interactive = true,
    this.destination,
    this.overview = false,
    this.zoom = navFollowZoom,
    this.light = false,
    this.mapKey,
    this.onToggleStyle,
    this.obscured = EdgeInsets.zero,
  });

  bool get tiles => mapKey != null;

  @override
  State<NavMap> createState() => NavMapState();
}

class NavMapState extends State<NavMap> with SingleTickerProviderStateMixin {
  final controller = MapController();

  // one tile provider for the map's life (it holds the HTTP client); the headers must be a map
  // flutter_map can add to
  late final _tileProvider = NetworkTileProvider(headers: {...mapboxHeaders});
  bool _ready = false;
  bool following = true;
  (double, double, double)? _lastGps;
  int _lastRouteLength = -1;
  bool _fitted = false;

  // the vector map (MapLibre): the style for the token and day/night it was loaded for, the
  // controller once the map exists, and whether the route, truck and pin layers are on it
  String? _styleFor;
  MapboxStyle? _style;
  bool _styleFailed = false;
  ml.MapLibreMapController? _ml;
  bool _mlReady = false;
  int _mlRouteLength = -1;
  String? _mlTripKey;  // the trip on the vector map; null: not drawn yet on this style
  String _lastTripKey = '';
  int _styleRuns = 0;
  (double, double, double, double)? _lastTarget;  // the camera's last place: lat, lon, bearing, zoom
  // the zoom while following, kept here: the camera's own is mid-way through any animation
  double? _mlZoom;

  // the truck between GPS fixes (about one a second): predicted on every frame from its speed and
  // heading, so the vector map glides under the truck rather than jumping (2026-12-22)
  final _glide = GpsGlide();
  final _clock = Stopwatch()..start();
  Ticker? _ticker;
  bool _moving = false;  // a camera move is still on its way to the map
  bool _behind = false;  // ... and a newer one waits for it
  // the zoom buttons while following: eased here, frame by frame with the camera
  double? _zoomFrom;
  Duration _zoomAt = Duration.zero;
  static const _zoomTime = Duration(milliseconds: 250);

  UIState get st => widget.uiState;

  /// the markers' size multiplier: Rv.scale, or the mini map's own (small) unit
  double get _k => widget.interactive ? Rv.scale(context) : widget.unit;

  // the truck: a white arrow on a blue dot with a white ring, in a soft blue halo (Rivian's blue dot)
  static const _halo = Color(0x404D9DFF);
  Widget _meMarker(Key key) =>
      _marker(key, Icons.navigation, Colors.white, Rv.circle * _k, Rv.iconSmall * _k, disc: Rv.blue, discSide: Rv.chip * _k, halo: _halo, ring: Rv.s2 * _k);
  /// the route's lines: the Rivian trip, the route and its casing; the mini map keeps its own unit's
  (double, double, double) get _lines {
    if (!widget.interactive) return (6 * widget.unit, 9 * widget.unit, 15 * widget.unit);
    final k = _k;
    return (Rv.s4 * k, (Rv.s4 + Rv.s2) * k, (Rv.s8 + Rv.s2) * k);
  }

  /// the route overview's padding: clear of the floating UI, the buttons down the right and the credit line
  EdgeInsets get _fitPadding {
    final k = _k;
    final buttons = widget.interactive ? Rv.circle + 2 * Rv.s12 : 0;
    return widget.obscured + EdgeInsets.fromLTRB(Rv.s24 * k, Rv.s24 * k, (Rv.s24 + buttons) * k, (Rv.s24 + Rv.s4 + Rv.label.fontSize!) * k);
  }

  Widget _chargerMarker() => _marker(const ValueKey('navChargerStop'), Icons.bolt, Rv.bg, Rv.chip * _k, Rv.iconSmall * _k,
      disc: navChargerColor, discSide: Rv.chip * _k, ring: Rv.s2 * _k);

  /// the vector map's zoom: half a level in from [NavMap.zoom]. MapLibre draws a vector map from
  /// the tiles of the whole zoom at or below the camera's, so at exactly 16 a camera wobbling a hair
  /// under 16 swaps between the z16 tiles and the z15 ones, whose road labels leave out the
  /// streets: the street names flickered, and went while the map was dragged (Gerry 2026-12-20).
  /// Off the whole number it stays on one set
  double get _vectorZoom => widget.zoom + 0.5;

  /// MapLibre draws the map, rather than flutter_map
  bool _vector(BuildContext context) => widget.tiles && !_styleFailed && !RasterMapScope.of(context);

  /// the camera follows the truck (not the route overview, not moved by the driver)
  bool get _follow => following && !widget.overview;

  @override
  void initState() {
    super.initState();
    st.addListener(_changed);
  }

  @override
  void didUpdateWidget(NavMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uiState != st) {
      oldWidget.uiState.removeListener(_changed);
      st.addListener(_changed);
    }
    if (oldWidget.overview != widget.overview) {
      _fitted = false;
      following = !widget.overview;
      _lastTarget = null;  // back to the truck even when it has not moved
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncLayers();  // the truck onto the map, or off it for the one drawn in the middle
        _place();
      });
    }
    if (oldWidget.destination != widget.destination) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncLayers());
    }
  }

  @override
  void dispose() {
    st.removeListener(_changed);
    _ticker?.dispose();
    controller.dispose();
    super.dispose();
  }

  // UIState changes 20 times a second; the map only moves when the GPS or the route does
  void _changed() {
    final gps = st.gpsFix ? (st.gpsLat, st.gpsLon, st.gpsBearing) : null;
    final routeChanged = st.navRoute.length != _lastRouteLength;
    final tripKey = _tripKey(st.rivian?.trip);
    final tripChanged = tripKey != _lastTripKey;
    _lastTripKey = tripKey;
    if (gps == _lastGps && !routeChanged && !tripChanged) return;
    if (gps != _lastGps) {
      if (gps == null) {
        _glide.reset();
      } else {
        _glide.fix(st.gpsLat, st.gpsLon, st.gpsSpeed, st.gpsBearing, _clock.elapsed);
      }
    }
    _lastGps = gps;
    if (routeChanged) {
      _lastRouteLength = st.navRoute.length;
      _fitted = false;
    }
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncLayers();
      _place();
    });
  }

  LatLng? get _me => st.gpsFix ? LatLng(st.gpsLat, st.gpsLon) : null;

  /// move the camera: onto the truck while following, or around the route in the overview
  void _place() {
    if (_ml != null) {
      _placeVector();
      return;
    }
    if (!_ready || !mounted) return;
    try {
      if (widget.overview) {
        if (_fitted) return;
        final pts = [
          for (final (lat, lon) in st.navRoute) LatLng(lat, lon),
          if (_me != null) _me!,
          if (_dest != null) _dest!,
        ];
        if (pts.length >= 2) {
          controller.fitCamera(CameraFit.coordinates(coordinates: pts, padding: _fitPadding, maxZoom: 17));
          controller.rotate(0);
          _fitted = true;
        } else if (pts.length == 1) {
          controller.move(pts.first, widget.zoom);
        }
        return;
      }
      final me = _me;
      if (following && me != null) {
        controller.moveAndRotate(me, controller.camera.zoom < 3 ? widget.zoom : controller.camera.zoom, headingUpRotation(st.gpsBearing));
      }
    } catch (_) {
      // the map is not laid out yet
    }
  }

  LatLng? get _dest {
    final d = widget.destination ?? st.navDestination;
    return d == null ? null : LatLng(d.$1, d.$2);
  }

  void recentre() {
    final z = _ml?.cameraPosition?.zoom;
    if (!following && z != null && z >= 3) _mlZoom = z;  // keep the zoom the driver pinched to
    setState(() => following = true);
    _zoomFrom = null;
    _lastTarget = null;  // straight there, not eased from far away
    _syncLayers();
    _place();
  }

  void zoomBy(double d) {
    final m = _ml;
    if (m != null) {
      if (!_mlReady) return;
      if (_follow) {
        // eased frame by frame along with the truck: a camera animation would be cut off by the
        // next frame's move
        final from = _followZoom;
        _mlZoom = (from + d).clamp(3.0, 19.0).toDouble();
        _zoomFrom = from;
        _zoomAt = _clock.elapsed;
        _moveTo(_clock.elapsed);
        _startTicker();
        return;
      }
      final from = m.cameraPosition?.zoom ?? _mlZoom ?? _vectorZoom;
      final z = (from + d).clamp(3.0, 19.0).toDouble();
      _mlZoom = z;
      unawaited(_quietly(m.animateCamera(ml.CameraUpdate.zoomTo(z), duration: const Duration(milliseconds: 250))));
      return;
    }
    if (!_ready) return;
    final cam = controller.camera;
    controller.move(cam.center, (cam.zoom + d).clamp(3.0, 19.0));
  }

  // --- the vector map (MapLibre) ---

  /// fetch the Mapbox style for this token and day/night, once
  void _loadStyle() {
    final token = widget.mapKey!;
    final key = '${widget.light ? 'day' : 'night'} $token';
    if (_styleFor == key) return;
    _styleFor = key;
    _style = null;  // the new map waits for its own style
    _ml = null;  // the old map goes with its style
    _mlReady = false;
    loadMapboxStyle(token, light: widget.light).then((style) {
      if (!mounted || _styleFor != key) return;
      setState(() => _style = style);
    }, onError: (Object e) {
      if (!mounted || _styleFor != key) return;
      debugPrint('NavMap: no Mapbox style ($e): the raster map instead');
      setState(() => _styleFailed = true);
    });
  }

  Future<void> _styleLoaded() async {
    final m = _ml;
    if (m == null || !mounted) return;
    final k = _k, dpr = MediaQuery.devicePixelRatioOf(context);
    final (tripW, routeW, casingW) = _lines;
    _mlReady = false;
    // a newer style load (another style, another map) takes over from this one
    final run = ++_styleRuns;
    bool stale() => !mounted || run != _styleRuns || !identical(_ml, m);
    // what an earlier, unfinished run left on this style
    for (final l in ['riview-me', 'riview-dest', 'riview-stops', 'riview-route', 'riview-route-casing', 'riview-trip']) {
      try {
        await m.removeLayer(l);
      } catch (_) {
        // not there: a fresh style
      }
    }
    for (final src in [_meSource, _destSource, _stopsSource, _routeSource, _tripSource]) {
      try {
        await m.removeSource(src);
      } catch (_) {
        // not there: a fresh style
      }
    }
    if (stale()) return;
    try {
      // the truck turns with the map (pointing along the heading, so up while heading up); the pin
      // stays upright
      await m.addImage(_meImage,
          await _iconPng(Icons.navigation, Colors.white, Rv.circle * k, Rv.iconSmall * k, dpr, disc: Rv.blue, discSide: Rv.chip * k, halo: _halo, ring: Rv.s2 * k),
          false, dpr);
      await m.addImage(_pinImage, await _iconPng(Icons.location_on, navPinColor, Rv.touch * k, Rv.touch * k, dpr), false, dpr);
      await m.addImage(_chargerImage, await _iconPng(Icons.bolt, Rv.bg, Rv.chip * k, Rv.iconSmall * k, dpr, disc: navChargerColor, ring: Rv.s2 * k), false, dpr);
      await m.addGeoJsonSource(_tripSource, _noFeatures);
      await m.addGeoJsonSource(_stopsSource, _noFeatures);
      await m.addGeoJsonSource(_routeSource, _noFeatures);
      await m.addGeoJsonSource(_destSource, _noFeatures);
      await m.addGeoJsonSource(_meSource, _noFeatures);
      // the route under the street names, as in Mapbox's own navigation
      final below = _style?.firstSymbolLayer;
      // the Rivian's whole trip, dotted, under the comma's route
      await m.addLineLayer(
        _tripSource,
        'riview-trip',
        ml.LineLayerProperties(lineColor: _hex(navRouteColor), lineWidth: tripW, lineOpacity: 0.8, lineCap: 'round', lineDasharray: [0.1, 2.2]),
        belowLayerId: below,
        enableInteraction: false,
      );
      await m.addLineLayer(
        _routeSource,
        'riview-route-casing',
        ml.LineLayerProperties(lineColor: _hex(const Color(0xFF0B3C8C)), lineWidth: casingW, lineJoin: 'round', lineCap: 'round'),
        belowLayerId: below,
        enableInteraction: false,
      );
      await m.addLineLayer(
        _routeSource,
        'riview-route',
        ml.LineLayerProperties(lineColor: _hex(navRouteColor), lineWidth: routeW, lineJoin: 'round', lineCap: 'round'),
        belowLayerId: below,
        enableInteraction: false,
      );
      await m.addSymbolLayer(
        _destSource,
        'riview-dest',
        const ml.SymbolLayerProperties(
          iconImage: _pinImage,
          iconAnchor: 'bottom',
          iconRotationAlignment: 'viewport',
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
        enableInteraction: false,
      );
      await m.addSymbolLayer(
        _stopsSource,
        'riview-stops',
        const ml.SymbolLayerProperties(
          iconImage: ['match', ['get', 'kind'], 'charger', _chargerImage, _pinImage],
          iconAnchor: ['match', ['get', 'kind'], 'charger', 'center', 'bottom'],
          iconRotationAlignment: 'viewport',
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
        enableInteraction: false,
      );
      await m.addSymbolLayer(
        _meSource,
        'riview-me',
        const ml.SymbolLayerProperties(
          iconImage: _meImage,
          iconRotate: ['get', 'bearing'],
          iconRotationAlignment: 'map',
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
        enableInteraction: false,
      );
    } catch (e) {
      if (!stale()) debugPrint('NavMap: MapLibre layers: $e');
      return;
    }
    if (stale()) return;
    _mlReady = true;
    _mlRouteLength = -1;
    _mlTripKey = null;
    _lastTarget = null;
    _syncLayers();
    _place();
  }

  /// the route, the truck and the pin onto the vector map
  void _syncLayers() {
    final m = _ml;
    if (m == null || !_mlReady || !mounted) return;
    final me = _me;
    final dest = _dest;
    // while following, the truck is drawn over the middle of the map instead (see _stack)
    unawaited(_quietly(m.setGeoJsonSource(
      _meSource,
      me != null && !_follow ? _point(me.latitude, me.longitude, {'bearing': st.gpsBearing}) : _noFeatures,
    )));
    final trip = st.rivian?.trip;
    // with a Rivian trip its stops are drawn instead (the comma's destination is its next stop)
    unawaited(_quietly(m.setGeoJsonSource(_destSource, dest == null || trip != null ? _noFeatures : _point(dest.latitude, dest.longitude))));
    final tripKey = _tripKey(trip);
    if (tripKey != _mlTripKey) {
      _mlTripKey = tripKey;
      unawaited(_quietly(m.setGeoJsonSource(
        _tripSource,
        trip == null || trip.outline.length < 2
            ? _noFeatures
            : {
                'type': 'FeatureCollection',
                'features': [
                  {
                    'type': 'Feature',
                    'properties': <String, dynamic>{},
                    'geometry': {
                      'type': 'LineString',
                      'coordinates': [for (final (lat, lon) in trip.outline) [lon, lat]],
                    },
                  },
                ],
              },
      )));
      unawaited(_quietly(m.setGeoJsonSource(
        _stopsSource,
        trip == null
            ? _noFeatures
            : {
                'type': 'FeatureCollection',
                'features': [
                  for (final s in trip.ahead)
                    {
                      'type': 'Feature',
                      'properties': {'kind': s.charger ? 'charger' : 'place'},
                      'geometry': {
                        'type': 'Point',
                        'coordinates': [s.lon, s.lat],
                      },
                    },
                ],
              },
      )));
    }
    if (st.navRoute.length != _mlRouteLength) {
      _mlRouteLength = st.navRoute.length;
      unawaited(_quietly(m.setGeoJsonSource(
        _routeSource,
        st.navRoute.length < 2
            ? _noFeatures
            : {
                'type': 'FeatureCollection',
                'features': [
                  {
                    'type': 'Feature',
                    'properties': <String, dynamic>{},
                    'geometry': {
                      'type': 'LineString',
                      'coordinates': [for (final (lat, lon) in st.navRoute) [lon, lat]],
                    },
                  },
                ],
              },
      )));
    }
  }

  /// a map call whose failure (the map closing under it) needs no more than a note
  Future<void> _quietly(Future<void> f) async {
    try {
      await f;
    } catch (e) {
      debugPrint('NavMap: $e');
    }
  }

  void _placeVector() {
    final m = _ml;
    if (m == null || !_mlReady || !mounted) return;
    if (widget.overview) {
      if (_fitted) return;
      final pts = [
        for (final (lat, lon) in st.navRoute) LatLng(lat, lon),
        if (_me != null) _me!,
        if (_dest != null) _dest!,
      ];
      if (pts.isEmpty) return;
      final b = routeBounds(pts);
      final p = _fitPadding;
      final spread = b.northeast.latitude - b.southwest.latitude + b.northeast.longitude - b.southwest.longitude;
      _fitted = true;
      unawaited(_quietly(() async {
        // north up first: a box is fitted at the map's current bearing
        await m.moveCamera(ml.CameraUpdate.bearingTo(0));
        if (spread < 0.0005) {
          await m.animateCamera(ml.CameraUpdate.newLatLngZoom(ml.LatLng(pts.first.latitude, pts.first.longitude), _vectorZoom));
        } else {
          await m.animateCamera(ml.CameraUpdate.newLatLngBounds(b, left: p.left, top: p.top, right: p.right, bottom: p.bottom));
        }
      }()));
      return;
    }
    if (!following || _me == null) return;
    final now = _clock.elapsed;
    // standing still or creeping: leave the camera be when the fix wanders by less than half a
    // metre and a degree, so MapLibre can settle its labels
    final prev = _lastTarget;
    final settled = _glide.pose(now + GpsGlide.blend);  // where it ends up once eased
    if (settled == null) return;
    if (prev != null && !_glide.moving && _zoomFrom == null) {
      final dy = (settled.lat - prev.$1) * 111320;
      final dx = (settled.lon - prev.$2) * 111320 * cos(settled.lat * 3.141592653589793 / 180);
      final turn = ((settled.bearing - prev.$3 + 540) % 360 - 180).abs();
      if (dx * dx + dy * dy < 0.25 && turn < 1) return;
    }
    _moveTo(now);
    _startTicker();
  }

  /// the zoom while following, part way through a zoom button's easing
  double get _followZoom {
    final to = _mlZoom ?? _vectorZoom;
    final from = _zoomFrom;
    if (from == null) return to;
    final f = (_clock.elapsed - _zoomAt).inMicroseconds / _zoomTime.inMicroseconds;
    if (f >= 1) {
      _zoomFrom = null;
      return to;
    }
    return from + (to - from) * Curves.easeOut.transform(f.clamp(0.0, 1.0).toDouble());
  }

  /// frames while the truck moves or the zoom eases, and only then
  void _startTicker() {
    if (_ml == null || !_mlReady || !_follow) return;
    final t = _ticker ??= createTicker(_tick);
    if (!t.isActive) t.start();
  }

  void _tick(Duration _) {
    final now = _clock.elapsed;
    final live = mounted && _ml != null && _mlReady && _follow && st.gpsFix;
    if (live) _moveTo(now);
    if (!live || (!_glide.animating(now) && _zoomFrom == null)) _ticker?.stop();
  }

  /// the camera onto the truck as predicted for [now], heading up; a move that finds the last one
  /// still going waits for it, so moves never queue up behind a busy map
  void _moveTo(Duration now) {
    final m = _ml;
    final p = _glide.pose(now);
    if (m == null || !_mlReady || p == null) return;
    if (_moving) {
      _behind = true;
      return;
    }
    final zoom = _followZoom;
    final target = (p.lat, p.lon, p.bearing, zoom);
    if (target == _lastTarget) return;
    _lastTarget = target;
    _moving = true;
    final camera = ml.CameraUpdate.newCameraPosition(ml.CameraPosition(
      target: ml.LatLng(p.lat, p.lon),
      zoom: zoom,
      bearing: p.bearing,
    ));
    unawaited(_quietly(m.moveCamera(camera).then((_) {})).whenComplete(() {
      _moving = false;
      final again = _behind;
      _behind = false;
      if (again && mounted && identical(_ml, m) && _follow) _moveTo(_clock.elapsed);
    }));
  }

  Widget _vectorMap(LatLng? me) {
    _loadStyle();
    final style = _style;
    if (style == null) return const SizedBox.expand();  // the background shows until the style is here
    final interactive = widget.interactive;
    return IgnorePointer(
      // the mini map: taps go to the drive view under it
      ignoring: !interactive,
      child: ml.MapLibreMap(
        // a new map for a new style (day/night, another token): it then sets itself up again
        key: ValueKey(_styleFor),
        styleString: style.json,
        initialCameraPosition: ml.CameraPosition(
          target: ml.LatLng((me ?? _fallbackCenter).latitude, (me ?? _fallbackCenter).longitude),
          zoom: me == null ? 3 : _vectorZoom,
          bearing: me == null || widget.overview ? 0 : st.gpsBearing,
        ),
        onMapCreated: (c) {
          _ml = c;
          _mlReady = false;
        },
        onStyleLoadedCallback: _styleLoaded,
        onCameraMoveStarted: (reason) {
          // the driver moved the map: stop following until Recentre
          if (reason == ml.CameraMoveReason.gesture && following && mounted) {
            setState(() => following = false);
            _syncLayers();  // the truck back onto the map, which now moves without it
          }
        },
        trackCameraPosition: true,
        // the camera moves every frame while driving: without the fade, labels show at once rather
        // than fading in again after every move
        symbolPlacementTransitionsEnabled: false,
        minMaxZoomPreference: const ml.MinMaxZoomPreference(3, 19),
        compassEnabled: false,
        rotateGesturesEnabled: false,
        tiltGesturesEnabled: false,
        scrollGesturesEnabled: interactive,
        zoomGesturesEnabled: interactive,
        doubleClickZoomEnabled: interactive,
        dragEnabled: interactive,
        // credited by our own line, as before
        attributionEnabled: false,
        logoEnabled: false,
        foregroundLoadColor: const Color(0xFF1B1D20),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.unit;
    final me = _me;
    final dest = _dest;
    final route = [for (final (lat, lon) in st.navRoute) LatLng(lat, lon)];
    // a short map (a phone held upright, while searching, a wide phone): only Recentre, as in Apple Maps;
    // pinching zooms. Short when the GPS pill over the whole button column would not fit
    final k = _k;
    final pill = Rv.s8 * 2 + Rv.caption.fontSize! * Rv.caption.height!;
    final column = 4 * Rv.circle + 2 * Rv.s16 + Rv.s8;
    final needed = (Rv.s12 + pill + Rv.s12 + column + Rv.s32) * k + widget.obscured.vertical;
    return LayoutBuilder(builder: (context, c) => _stack(u, me, dest, route, short: c.maxHeight < needed));
  }

  Widget _stack(double u, LatLng? me, LatLng? dest, List<LatLng> route, {required bool short}) {
    final vector = _vector(context);
    final k = _k;
    final trip = st.rivian?.trip;
    final (tripW, routeW, casingW) = _lines;
    final ob = widget.obscured;
    if (!vector && _ml != null) {
      // back to the raster map (the style failed): the MapLibre map is gone
      _ml = null;
      _mlReady = false;
    }
    return Stack(fit: StackFit.expand, children: [
      ColoredBox(
        color: const Color(0xFF1B1D20),
        child: vector ? _vectorMap(me) : FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: me ?? _fallbackCenter,
            initialZoom: me == null ? 3 : widget.zoom,
            initialRotation: me == null || widget.overview ? 0 : headingUpRotation(st.gpsBearing),
            backgroundColor: const Color(0xFF1B1D20),
            interactionOptions: InteractionOptions(flags: widget.interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none),
            onMapReady: () {
              _ready = true;
              _place();
            },
            onPositionChanged: (camera, hasGesture) {
              // the driver moved the map: stop following until Recentre
              if (hasGesture && following) setState(() => following = false);
            },
          ),
          children: [
            if (widget.tiles)
              TileLayer(
                urlTemplate: mapTileUrl(widget.mapKey!, light: widget.light),
                userAgentPackageName: 'RiView',
                tileProvider: _tileProvider,
                maxZoom: 19,
              ),
            if (trip != null && trip.outline.length >= 2)
              PolylineLayer(polylines: [
                Polyline(
                  points: [for (final (lat, lon) in trip.outline) LatLng(lat, lon)],
                  strokeWidth: tripW,
                  color: navRouteColor.withValues(alpha: 0.8),
                  pattern: const StrokePattern.dotted(),
                ),
              ]),
            if (route.length >= 2)
              PolylineLayer(polylines: [
                Polyline(points: route, strokeWidth: routeW, color: navRouteColor, borderStrokeWidth: (casingW - routeW) / 2, borderColor: const Color(0xFF0B3C8C)),
              ]),
            MarkerLayer(markers: [
              for (final stop in trip?.ahead ?? const <RivianStop>[])
                Marker(
                  point: LatLng(stop.lat, stop.lon),
                  width: (stop.charger ? Rv.chip : Rv.touch) * k,
                  height: (stop.charger ? Rv.chip : Rv.touch) * k,
                  alignment: stop.charger ? Alignment.center : Alignment.topCenter,
                  rotate: true,
                  child: stop.charger
                      ? _chargerMarker()
                      : Icon(Icons.location_on, key: const ValueKey('navRivianStop'), color: navPinColor, size: Rv.touch * k),
                ),
              if (dest != null && trip == null)
                Marker(
                  point: dest,
                  width: Rv.touch * k,
                  height: Rv.touch * k,
                  alignment: Alignment.topCenter,
                  rotate: true,  // the pin stays upright as the map turns
                  child: Icon(Icons.location_on, key: const ValueKey('navPin'), color: navPinColor, size: Rv.touch * k),
                ),
              if (me != null)
                Marker(
                  point: me,
                  width: Rv.circle * k,
                  height: Rv.circle * k,
                  child: Transform.rotate(
                    // turns with the map; pointing along the heading it ends up pointing up while heading up
                    angle: st.gpsBearing * pi / 180,
                    child: _meMarker(const ValueKey('navMe')),
                  ),
                ),
            ]),
          ],
        ),
      ),
      // following on the vector map: the truck sits in the middle, pointing up, and the map moves
      // under it frame by frame, so the two never part (2026-12-22)
      if (vector && _follow && me != null && _style != null)
        IgnorePointer(
          child: Center(child: _meMarker(const ValueKey('navMeFollow'))),
        ),
      // Mapbox and OpenStreetMap must be credited on the map
      // (the mini map keeps its own unit's)
      Positioned(
        right: widget.interactive ? Rv.s8 * k : 8 * u,
        bottom: widget.interactive ? Rv.s4 * k : 6 * u,
        child: Text(mapAttribution,
            style: TextStyle(color: const Color(0xB3FFFFFF), fontSize: widget.interactive ? Rv.label.fontSize! * k : 10 * u)),
      ),
      if (!widget.tiles)
        Padding(
          // in the part of the map the floating UI leaves free
          padding: ob,
          child: Center(
            child: Padding(
              // clear of the buttons down the right
              padding: EdgeInsets.symmetric(horizontal: (Rv.circle + Rv.s12 + Rv.s16) * k),
              child: Text(
                'No map: add a Mapbox token in Settings › Navigation',
                key: const ValueKey('navNoKey'),
                textAlign: TextAlign.center,
                style: TextStyle(color: const Color(0x99FFFFFF), fontSize: Rv.body.fontSize! * k),
              ),
            ),
          ),
        ),
      if (me == null)
        Positioned(
          // below a floating search pill
          top: ob.top + Rv.s12 * k,
          right: ob.right + Rv.s12 * k,
          child: Container(
            key: const ValueKey('navNoGps'),
            padding: EdgeInsets.symmetric(horizontal: Rv.s12 * k, vertical: Rv.s8 * k),
            decoration: BoxDecoration(
                color: const Color(0xE6000000), borderRadius: BorderRadius.circular(Rv.rPill), border: Border.all(color: const Color(0x29FFFFFF))),
            child: Text('Waiting for the comma\'s GPS', style: TextStyle(color: Rv.text2, fontSize: Rv.caption.fontSize! * k)),
          ),
        ),
      if (widget.interactive)
        Positioned(
          // down the right, clear of the panel on the left and of the credit line under them
          right: ob.right + Rv.s12 * k,
          bottom: ob.bottom + (short ? Rv.s20 : Rv.s32) * k,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Night/Day: on the night map a sun and Day, on the day map a moon and Night; a wider
            // gap so it is not hit while zooming
            if (widget.onToggleStyle != null && !short) ...[
              _button(widget.light ? Icons.dark_mode : Icons.light_mode, widget.onToggleStyle!, 'navMapStyle',
                  label: widget.light ? 'Night' : 'Day'),
              SizedBox(height: Rv.s16 * k),
            ],
            if (!short) ...[
              _button(Icons.add, () => zoomBy(1), 'navZoomIn'),
              SizedBox(height: Rv.s8 * k),
              _button(Icons.remove, () => zoomBy(-1), 'navZoomOut'),
              SizedBox(height: Rv.s16 * k),
            ],
            _button(following ? Icons.navigation : Icons.my_location, recentre, 'navRecentre'),
          ]),
        ),
    ]);
  }

  /// a Rivian map button: a near-black circle with a faint edge and a white icon, on the day map as on the night one
  Widget _button(IconData icon, VoidCallback onTap, String key, {String? label}) {
    final k = Rv.scale(context);
    return Material(
      color: const Color(0xE6000000),
      shape: const CircleBorder(side: BorderSide(color: Color(0x29FFFFFF))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey(key),
        onTap: onTap,
        child: SizedBox.square(
          dimension: Rv.circle * k,
          child: label == null
              ? Icon(icon, color: Rv.text, size: Rv.icon * k)
              : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, color: Rv.text, size: Rv.iconSmall * k),
                  SizedBox(height: Rv.s2 * k),
                  Text(label, style: Rv.label.copyWith(color: Rv.text, fontSize: Rv.label.fontSize! * k, letterSpacing: 0.2)),
                ]),
        ),
      ),
    );
  }
}
