// Navigate: search for a place (Mapbox), send it to the comma, which plans the route (navd).
// It fills the camera area like the Gallery; the menu and status bar stay. After Rivian's own app: the map full-bleed
// behind everything, the controls on cards over it.
//
//   every layout, searching: the map, and floating at its top the search pill, Home / Work / saved places as chips
//           under it, then the recent places or the results as list cards (a circle icon, a bold title, a grey line)
//           in their own card under those
//   upright phone: on the page's 16 pt margins, the map a rounded card; picked or routing, the route's card under it
//   sideways, tablet, head unit: the route's card floats on the left over the map (a sideways phone puts a
//           route's Rivian trip in a second column, so it fits the short page)
//   picked: the destination goes to the comma at once (Gerry 2026-11-05: send on pick); the card
//           shows navd's arrival time, time and distance with Start (back to driving) and Cancel
//   already routing: the current route's card with End route
//   typing: while the keyboard is up the search goes wide across the top, results three across
//           above the keyboard (Gerry 2026-11-05, mockup K1); the rest of the app keeps its size
//   shared from Google Maps (Share › RiView, or a Maps link pasted into the search): the place
//           is picked as if from the results, so it goes to the comma at once (Gerry 2026-11-06)
//   not connected: a picked place waits and goes to the comma once it connects
//   no Mapbox token: a card saying how to get one, in place of the search (the driver's own token,
//           Settings > Navigation; the builds carry none)
//
// Sizes are Rv's tokens, times Rv.scale(context) on a bigger screen

import 'dart:async';
import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:opview/selfdrive/ui/navigate/nav_map.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/nav/mapbox.dart';
import 'package:opview/services/nav/places.dart';
import 'package:opview/services/nav/shared_place.dart';
import 'package:opview/services/rivian/rivian_data.dart';

typedef PlaceSearch = Future<List<Place>> Function(String query, double? lat, double? lon);

/// sends a destination to the comma (null clears it); false when not connected
typedef SendDestination = Future<bool> Function((double, double)? destination);

/// finds the place in a share or a pasted Google Maps link (exact, or matches to choose from);
/// throws a StateError saying why not
typedef SharedPlaceResolver = Future<SharedResolution> Function(String text);

/// how long the card waits for navd before saying why there may be no route
const navPlanningPatience = Duration(seconds: 20);

class NavigateView extends StatefulWidget {
  final UIState uiState;
  final AppSettings settings;
  final SendDestination send;

  /// back to the driving view
  final VoidCallback onClose;

  /// replaceable in tests (Mapbox search otherwise)
  final PlaceSearch? search;

  /// load Mapbox tiles under the map (off in tests); needs the driver's token too
  final bool tiles;

  /// opens Settings > Navigation to add a Mapbox token
  final VoidCallback? onAddKey;

  /// a place shared from Google Maps, to open; [sharedId] counts shares, so the same place
  /// shared twice is taken twice. [onSharedTaken] says it has been taken
  final String? sharedText;
  final int sharedId;
  final VoidCallback? onSharedTaken;

  /// replaceable in tests (Google's links and Mapbox otherwise)
  final SharedPlaceResolver? resolveShared;

  const NavigateView({
    super.key,
    required this.uiState,
    required this.settings,
    required this.send,
    required this.onClose,
    this.search,
    this.tiles = true,
    this.onAddKey,
    this.sharedText,
    this.sharedId = 0,
    this.onSharedTaken,
    this.resolveShared,
  });

  @override
  State<NavigateView> createState() => _NavigateViewState();
}

class _NavigateViewState extends State<NavigateView> {
  final _field = TextEditingController();
  // the field moves between the side panel and the wide layout as the keyboard comes and goes;
  // the same node and key keep its focus (and the keyboard) through the move
  final _focus = FocusNode();
  final _fieldKey = GlobalKey();
  http.Client? _client;
  Timer? _debounce;
  int _query = 0;
  List<Place> _results = const [];
  bool _searching = false;
  String? _searchError;

  /// the place just picked (sent to the comma), until Start, Cancel or a new search
  Place? _picked;
  DateTime? _pickedAt;
  String? _sendError;

  /// searching for a new destination while one is being routed
  bool _newSearch = false;

  /// a share being read ("Opening the place from Google Maps…"), or why it could not be
  bool _opening = false;
  String? _shareError;

  /// the shared text, shown when it could not be opened
  String? _sharedText;

  /// Google gave no location: these results are name matches, for the driver to pick
  String? _matchesFor;

  /// picked while not connected: goes to the comma once it connects
  Place? _waitingToSend;

  UIState get st => widget.uiState;

  /// taller than wide: the map above, the search or the route's card in a sheet under it (set in build)
  bool _upright = false;

  /// the page's top on the screen, from the last frame (for the keyboard's overlap)
  double _pageTop = 0;

  /// Rv.scale for this screen, and the page's height (set in build)
  double k = 1;
  double _areaH = 0;

  /// a page too short for a card floating over the map with room to spare (a phone held sideways): the notice
  /// covers the map, a route's Rivian trip goes in a second column, and the trip shows fewer stops
  bool get _short => _areaH < 1.5 * Rv.cardMin * k;

  /// the upright map keeps its place (and its view) between searching and a route
  final _uprightMap = GlobalKey();
  String? get _key => widget.settings.mapboxToken;

  /// search works: the driver's key, or a search given by a test
  bool get _canSearch => _key != null || widget.search != null;

  @override
  void initState() {
    super.initState();
    st.addListener(_changed);
    if (widget.sharedText != null) _takeShareSoon();
  }

  @override
  void didUpdateWidget(NavigateView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sharedId != oldWidget.sharedId && widget.sharedText != null) _takeShareSoon();
  }

  // after this build: taking it changes the screen
  void _takeShareSoon() {
    final text = widget.sharedText!;
    widget.onSharedTaken?.call();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _takeShare(text);
    });
  }

  Future<SharedResolution> _resolve(String text) {
    final r = widget.resolveShared;
    if (r != null) return r(text);
    // near the truck: its fix, or the last place it had one
    final known = st.gpsFix || st.gpsLat != 0 || st.gpsLon != 0;
    return resolveSharedPlace(
      text,
      client: _client ??= http.Client(),
      mapKey: _key,
      lat: known ? st.gpsLat : null,
      lon: known ? st.gpsLon : null,
    );
  }

  /// opens the shared place: where Google puts it is picked, so it goes to the comma, as a search
  /// result would. Places only found by name are shown as results to pick from instead
  Future<void> _takeShare(String text) async {
    _focus.unfocus();
    setState(() {
      _opening = true;
      _shareError = null;
      _sharedText = text;
      _matchesFor = null;
      _picked = null;
      _newSearch = st.navDestination != null;
    });
    try {
      final r = await _resolve(text);
      if (!mounted) return;
      final exact = r.place;
      if (exact != null) {
        setState(() => _opening = false);
        await _pick(exact);
        return;
      }
      _field.text = r.lookedUp;
      setState(() {
        _opening = false;
        _results = r.matches;
        _searching = false;
        _searchError = null;
        _matchesFor = r.lookedUp;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _opening = false;
        _shareError = e is StateError ? e.message : 'Could not open that place';
      });
    }
  }

  /// the map's Night/Day button: the same setting as Settings › Navigation › Map, so the mini map
  /// follows too
  void _toggleMapStyle() {
    final s = widget.settings;
    s.setMapStyle(s.mapStyle == MapStyle.streets ? MapStyle.dark : MapStyle.streets);
    setState(() {});  // the setting changes at once; the save follows
  }

  @override
  void dispose() {
    st.removeListener(_changed);
    _debounce?.cancel();
    _client?.close();
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  // the card follows navd (the route arriving, the comma's answer); 20 updates a second is
  // more than it needs, so only rebuild on what it shows
  (bool, int, String?, (double, double)?, bool?, bool)? _seen;
  void _changed() {
    final now = (st.navValid, st.navRoute.length, st.navDestinationError, st.navDestination, st.navigationEnabled, st.isConnected);
    if (now == _seen || !mounted) return;
    _seen = now;
    // a place picked while not connected goes now
    final waiting = _waitingToSend;
    if (waiting != null && st.isConnected) {
      _waitingToSend = null;
      _send(waiting);
    }
    setState(() {});
  }

  Future<List<Place>> _doSearch(String q, double? lat, double? lon) {
    final s = widget.search;
    if (s != null) return s(q, lat, lon);
    final key = _key;
    if (key == null) return Future.error(StateError('Add a Mapbox token in Settings › Navigation'));
    return searchPlaces(_client ??= http.Client(), key, q, lat: lat, lon: lon);
  }

  void _onQuery(String text) {
    _debounce?.cancel();
    final q = text.trim();
    _matchesFor = null;
    // a Google Maps link pasted in: its place as the one result
    if (looksLikeMapsLink(q)) {
      setState(() {
        _searching = true;
        _searchError = null;
      });
      final id = ++_query;
      _resolve(q).then((r) {
        if (!mounted || id != _query) return;
        setState(() {
          _results = r.place != null ? [r.place!] : r.matches;
          _matchesFor = r.place != null ? null : r.lookedUp;
          _searching = false;
        });
      }, onError: (Object e) {
        if (!mounted || id != _query) return;
        setState(() {
          _results = const [];
          _searching = false;
          _searchError = e is StateError ? e.message : 'Could not open that link';
        });
      });
      return;
    }
    if (q.length < 3) {
      setState(() {
        _results = const [];
        _searching = false;
        _searchError = null;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final id = ++_query;
      try {
        final r = await _doSearch(q, st.gpsFix ? st.gpsLat : null, st.gpsFix ? st.gpsLon : null);
        if (!mounted || id != _query) return;
        setState(() {
          _results = r;
          _searching = false;
          _searchError = r.isEmpty ? 'Nothing found' : null;
        });
      } catch (e) {
        if (!mounted || id != _query) return;
        setState(() {
          _results = const [];
          _searching = false;
          _searchError = e is StateError ? e.message : 'Search failed: no internet on this device?';
        });
      }
    });
  }

  Future<void> _pick(Place p) async {
    FocusScope.of(context).unfocus();
    _waitingToSend = null;  // the new place replaces one still waiting
    setState(() {
      _picked = p;
      _pickedAt = DateTime.now();
      _sendError = null;
      _newSearch = false;
    });
    widget.settings.addNavRecent(p);
    await _send(p);
  }

  Future<void> _send(Place p) async {
    final ok = await widget.send((p.lat, p.lon));
    if (!mounted) return;
    if (ok) {
      if (_sendError != null) setState(() => _sendError = null);
    } else {
      _waitingToSend = p;
      setState(() => _sendError = 'Not connected to the comma: it goes as soon as it connects');
    }
  }

  Future<void> _cancel() async {
    _waitingToSend = null;
    await widget.send(null);
    if (!mounted) return;
    setState(() {
      _picked = null;
      _newSearch = false;
    });
  }

  /// the name for a destination the comma already has (picked here earlier, or from elsewhere)
  Place _currentPlace((double, double) d) {
    final probe = Place(name: '', address: '', lat: d.$1, lon: d.$2);
    final s = widget.settings;
    for (final p in [if (s.navHome != null) s.navHome!, if (s.navWork != null) s.navWork!, ...s.navRecents]) {
      if (p.sameSpot(probe)) return p;
    }
    return Place(name: 'Current destination', address: '${d.$1.toStringAsFixed(5)}, ${d.$2.toStringAsFixed(5)}', lat: d.$1, lon: d.$2);
  }

  // -- layout --

  /// the widest the floating card grows on a big screen
  static const _cardMax = 520.0;

  /// a list card's height (results, recent places)
  static const _rowH = Rv.listRow;

  /// [text]'s size in [style], wrapped at [width]
  Size _textSize(String text, TextStyle style, [double width = double.infinity]) {
    // the app's font under [style], as a Text here would lay it out
    final p = TextPainter(text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context))
      ..layout(maxWidth: width);
    final size = p.size;
    p.dispose();
    return size;
  }

  /// a floating card's shadow
  List<BoxShadow> get _shadow => [BoxShadow(color: const Color(0x66000000), blurRadius: Rv.s24 * k, offset: Offset(0, Rv.s8 * k))];

  @override
  Widget build(BuildContext context) {
    k = Rv.scale(context);
    final current = st.navDestination;
    final picked = _picked;
    final sharing = picked == null && (_opening || _shareError != null);
    final showRoute = picked != null || (current != null && !_newSearch);
    final noKey = !_canSearch && picked == null && !sharing && (current == null || _newSearch);
    // the keyboard is up over the search: go wide, in the space above it
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final searching = !showRoute && !sharing && _canSearch;
    final typing = searching && keyboard > 0;
    // built once the layout is known (upright or not: the cards depend on it)
    Widget panelNow() {
      if (picked != null) return _routeCard(picked, justPicked: true);
      if (sharing) return _shareCard();
      if (current != null && !_newSearch) return _routeCard(_currentPlace(current), justPicked: false);
      return _noKeyCard();
    }

    NavMap map({Key? key, EdgeInsets obscured = EdgeInsets.zero}) => NavMap(
          key: key,
          obscured: obscured,
          uiState: st,
          destination: picked == null ? null : (picked.lat, picked.lon),
          overview: showRoute && picked != null,
          mapKey: widget.tiles ? _key : null,
          light: widget.settings.mapStyle == MapStyle.streets,
          onToggleStyle: _toggleMapStyle,
        );

    return LayoutBuilder(builder: (context, c) {
      // this much of the page shows above the keyboard; the page's top on the screen is read after each frame (it
      // can't be read during layout, and doesn't move as the keyboard comes), 0 until then
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = context.mounted ? context.findRenderObject() as RenderBox? : null;
        if (box == null || !box.hasSize) return;
        final top = box.localToGlobal(Offset.zero).dy;
        if (top != _pageTop) setState(() => _pageTop = top);
      });
      final above = (MediaQuery.sizeOf(context).height - keyboard - _pageTop).clamp(0.0, c.maxHeight).toDouble();
      final upright = c.maxHeight > c.maxWidth;
      // turned with the field focused but no keyboard (focused on open): let it go, or iOS Safari scrolls the whole
      // page after the hidden input it keeps for the field, and the app is left off the screen
      if (upright != _upright && keyboard == 0 && _focus.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _focus.unfocus());
      }
      _upright = upright;
      _areaH = c.maxHeight;
      final edge = Rv.edge * k;
      if (_upright && !typing) {
        // nothing to show without a token: the whole page asks for one
        if (noKey) {
          return Padding(
            key: const ValueKey('navigateView'),
            padding: EdgeInsets.fromLTRB(edge, Rv.gap * k, edge, edge),
            child: _noKeyCard(full: true),
          );
        }
        // on the page's margins like every other page: the map a rounded card. Searching, it fills the page
        // with the search floating at its top (_floatingSearch); picked or routing, the route's card is under it
        final inset = Rv.s12 * k;
        final mapCard = ClipRRect(
          borderRadius: BorderRadius.circular(Rv.rCard * k),
          // searching, the pill covers the map's top
          child: map(key: _uprightMap, obscured: searching ? EdgeInsets.only(top: inset + Rv.field * k) : EdgeInsets.zero),
        );
        return Padding(
          key: const ValueKey('navigateView'),
          padding: EdgeInsets.fromLTRB(edge, Rv.gap * k, edge, Rv.gap * k),
          child: searching
              ? Stack(children: [
                  Positioned.fill(child: mapCard),
                  // clear of the map's buttons (four circles) down the bottom right
                  Positioned(left: inset, top: inset, right: inset, bottom: (4 * Rv.circle + Rv.s40 + Rv.s32) * k, child: _floatingSearch()),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: mapCard),
                  SizedBox(height: Rv.gap * k),
                  // as tall as it needs; on a short phone (an iPhone SE) it shrinks whole, leaving the map a quarter
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: max(0.0, c.maxHeight - 3 * Rv.gap * k - max(Rv.circle * k * 2, c.maxHeight * 0.25))),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topCenter,
                      child: SizedBox(width: c.maxWidth - 2 * edge, child: panelNow()),
                    ),
                  ),
                ]),
        );
      }
      final coverNoKey = _short && noKey;
      final avail = Size(c.maxWidth - 2 * edge, c.maxHeight - 2 * edge);
      // a route on a sideways phone: its Rivian trip in a second column, so the card fits the short page
      final twoColumns = _twoColumns(showRoute);
      final w = twoColumns
          ? min(2 * Rv.cardMin * k, avail.width * 0.85)
          : min((avail.width * 0.36).clamp(Rv.cardMin * k, _cardMax * k), avail.width * 0.6);
      return Container(
        key: const ValueKey('navigateView'),
        color: Rv.bg,
        child: Stack(fit: StackFit.expand, children: [
          // the card floats over the map's left; typing or the no-token notice cover all of it
          map(obscured: typing || coverNoKey ? EdgeInsets.zero : EdgeInsets.only(left: edge + w + edge)),
          if (typing) ...[
            const ColoredBox(color: Color(0xD90E0F10)),
            Positioned(left: edge, top: edge, right: edge, height: (above - 2 * edge).clamp(0.0, above).toDouble(), child: _wideSearch()),
          ] else if (coverNoKey)
            // nothing to show without a token: on a phone the notice covers the whole map, as it does upright
            Positioned.fill(child: _noKeyCard(full: true))
          else if (searching)
            // as upright: the search pill, the places under it, the list in its own card under those
            Positioned(left: edge, top: edge, bottom: edge, width: w, child: _floatingSearch())
          else
            // as tall as it needs; taller than a short screen, it scrolls inside rather than shrink its buttons
            Positioned(
              left: edge,
              top: edge,
              bottom: edge,
              width: w,
              child: Align(alignment: Alignment.topLeft, child: SingleChildScrollView(child: panelNow())),
            ),
        ]),
      );
    });
  }

  /// a route on a sideways phone, with a Rivian trip or its hint to show beside it
  bool _twoColumns(bool showRoute) =>
      showRoute && !_upright && _short && (st.rivian?.trip != null || st.brand == 'rivian');

  /// k times [s]'s size
  TextStyle _t(TextStyle s, {Color? color, FontWeight? weight}) =>
      s.copyWith(fontSize: s.fontSize! * k, color: color, fontWeight: weight);

  /// a caption: a stop's detail, a footnote
  static const _caption = Rv.caption;

  /// the page's surface: upright a sheet with round top corners, else a card floating over the map
  Widget _surface(String key, Widget child) {
    if (_upright) {
      return Container(key: ValueKey(key), padding: EdgeInsets.all(Rv.cardPad * k), decoration: Rv.cardBox(k, Rv.around(Rv.cardPad)), child: child);
    }
    return Container(
      key: ValueKey(key),
      padding: EdgeInsets.all(Rv.cardPad * k),
      decoration: Rv.cardBox(k, Rv.around(Rv.cardPad)).copyWith(boxShadow: _shadow),
      child: child,
    );
  }

  // -- a share from Google Maps --

  Widget _shareCard() {
    final error = _shareError;
    return _surface(
      'navShareCard',
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _listHead(
          Icons.share_location,
          error == null ? 'Opening the place from Google Maps…' : 'Could not open that place',
          null,
          trailing: error == null ? SizedBox.square(dimension: Rv.icon * k, child: CircularProgressIndicator(strokeWidth: 3 * k, color: Rv.accent)) : null,
        ),
        if (error != null) ...[
          SizedBox(height: Rv.s12 * k),
          Text(error, key: const ValueKey('navShareError'), style: _t(Rv.body, color: Rv.red)),
          if (_sharedText != null) ...[
            SizedBox(height: Rv.s12 * k),
            Text('GOOGLE MAPS SHARED', style: _t(Rv.label)),
            SizedBox(height: Rv.s4 * k),
            Text(_sharedText!,
                key: const ValueKey('navShareText'),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: _t(_caption).copyWith(fontFamily: 'monospace')),
          ],
          SizedBox(height: Rv.s16 * k),
          _pill('OK', () => setState(() {
                _shareError = null;
                _newSearch = false;
              }), key: 'navShareOk'),
        ],
      ]),
    );
  }

  // -- no key --

  /// [full]: the whole page on a phone, the explanation centred and the button at the bottom, in reach of a thumb
  Widget _noKeyCard({bool full = false}) {
    // at the start, as the text is, in a stretched column
    final key = Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: Container(
        width: Rv.circle * k,
        height: Rv.circle * k,
        decoration: const BoxDecoration(color: Rv.circleFill, shape: BoxShape.circle),
        child: Icon(Icons.vpn_key_outlined, color: Rv.orange, size: Rv.icon * k),
      ),
    );
    final head = [
      key,
      SizedBox(height: Rv.s12 * k),
      Text('Navigation needs a Mapbox token', style: _t(Rv.title)),
      SizedBox(height: Rv.s8 * k),
      Text('The map and place search come from Mapbox, with your own free token.', style: _t(Rv.subtitle)),
    ];
    // [gap]: tighter on a phone held sideways, so the notice fits the shorter page
    List<Widget> steps([double gap = Rv.s8]) => [
          for (final step in const [
            '1.  Sign up free at mapbox.com',
            '2.  Account › Tokens: copy the Default public token (pk.…)',
            '3.  Settings › Navigation › Mapbox token: paste it',
          ])
            Padding(padding: EdgeInsets.only(bottom: gap * k), child: Text(step, style: _t(Rv.body))),
          SizedBox(height: gap / 2 * k),
          Text('Use a public token (pk.), never a secret one (sk.). '
              'Routes the comma already has still show their turns while driving.',
              style: _t(_caption, color: Rv.text3)),
        ];
    final button = widget.onAddKey == null ? null : _pill('Add token in Settings', widget.onAddKey!, primary: true, key: 'navAddKey');
    Widget card(Widget child, {bool tight = false}) => Container(
          key: const ValueKey('navNoKeyCard'),
          padding: EdgeInsets.all((full && !tight ? Rv.s24 : Rv.cardPad) * k),
          decoration: Rv.cardBox(k),
          child: child,
        );
    if (!full) {
      return card(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ...head,
        SizedBox(height: Rv.s16 * k),
        ...steps(),
        if (button != null) ...[SizedBox(height: Rv.s16 * k), button],
      ]));
    }
    return LayoutBuilder(builder: (_, c) {
      // sideways the key sits beside the title, not above it, so the notice fits the shorter page
      final side = c.maxWidth > c.maxHeight;
      // the notice fills the card, its spare room around it; a page too short for it scrolls
      final inner = c.maxHeight - 2 * (side ? Rv.cardPad : Rv.s24) * k - 2;
      return card(
        SingleChildScrollView(child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: max(0.0, inner)),
          child: IntrinsicHeight(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Spacer(),
          if (side)
            Row(children: [head[0], SizedBox(width: Rv.s12 * k), Expanded(child: head[2])])
          else
            ...head.sublist(0, 3),
          ...head.sublist(3),
          SizedBox(height: (side ? Rv.s8 : Rv.s12) * k),
          ...steps(side ? Rv.s4 : Rv.s8),
          const Spacer(),
          if (button != null) ...[SizedBox(height: (side ? Rv.s8 : Rv.s16) * k), button],
        ])))),
        tight: side,
      );
    });
  }

  // -- search --

  /// Home, Work and the saved places, as chips
  List<(IconData, Place)> get _chipPlaces {
    final s = widget.settings;
    return [
      if (s.navHome != null) (Icons.home_outlined, s.navHome!),
      if (s.navWork != null) (Icons.work_outline, s.navWork!),
      for (final p in s.navSaved) (Icons.bookmark_outline, p),
    ];
  }

  /// recent places not already a chip
  List<Place> get _recents {
    final s = widget.settings;
    return s.navRecents.where((r) => ![s.navHome, s.navWork, ...s.navSaved].any((k) => k != null && k.sameSpot(r))).take(4).toList();
  }

  /// the search field, a pill; the same one in every layout (see _focus). [floating]: over the map, so it stands
  /// out from it
  Widget _searchField({bool floating = false}) {
    final h = Rv.field * k;
    return KeyedSubtree(
      key: _fieldKey,
      child: Container(
        height: h,
        decoration: BoxDecoration(
          color: floating ? Rv.card : Rv.raised,
          borderRadius: BorderRadius.circular(Rv.rPill),
          border: floating ? Border.all(color: Rv.line) : null,
          boxShadow: floating ? [BoxShadow(color: const Color(0x80000000), blurRadius: Rv.s16 * k, offset: Offset(0, Rv.s4 * k))] : null,
        ),
        alignment: Alignment.center,
        child: TextField(
          key: const ValueKey('navSearchField'),
          controller: _field,
          focusNode: _focus,
          autofocus: st.navDestination == null,
          onChanged: _onQuery,
          textInputAction: TextInputAction.search,
          textAlignVertical: TextAlignVertical.center,
          style: _t(Rv.body),
          cursorColor: Rv.accent,
          decoration: InputDecoration(
            hintText: 'Search for a place or address',
            hintStyle: _t(Rv.subtitle, color: Rv.text3),
            prefixIcon: Padding(
              padding: EdgeInsets.only(left: Rv.s16 * k, right: Rv.s8 * k),
              child: Icon(Icons.search, color: Rv.text2, size: Rv.icon * k),
            ),
            prefixIconConstraints: BoxConstraints(minHeight: h),
            suffixIcon: _field.text.isEmpty
                ? null
                : IconButton(
                    icon: Icon(Icons.close, color: Rv.text2, size: Rv.iconSmall * k),
                    constraints: BoxConstraints.tight(Size.square(h)),
                    onPressed: () {
                      _field.clear();
                      _onQuery('');
                    },
                  ),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ),
    );
  }

  /// Home, Work and the saved places, one tap each; they wrap, never scroll
  Widget _chips(List<(IconData, Place)> chips) {
    return Wrap(spacing: Rv.s8 * k, runSpacing: Rv.s8 * k, children: [
      for (final (icon, p) in chips)
        Material(
          color: Rv.raised,
          shape: const StadiumBorder(),
          child: InkWell(
            key: ValueKey('navChip_${p.name}'),
            customBorder: const StadiumBorder(),
            onTap: () => _pick(p),
            child: Container(
              height: Rv.touch * k,
              padding: EdgeInsets.only(left: Rv.s12 * k, right: Rv.s16 * k),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, color: Rv.text2, size: Rv.iconSmall * k),
                SizedBox(width: Rv.s8 * k),
                Text(icon == Icons.home_outlined ? 'Home' : (icon == Icons.work_outline ? 'Work' : p.name),
                    style: _t(Rv.body, weight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
    ]);
  }

  /// what the list below the chips shows: the results, or the recent places before a search
  (String, List<(IconData, Place, String)>) get _listItems {
    if (_results.isNotEmpty) return ('RESULTS', [for (final p in _results) (Icons.place_outlined, p, 'navResult_${p.name}')]);
    if (_field.text.trim().isEmpty) return ('RECENT', [for (final p in _recents) (Icons.history, p, 'navChip_${p.name}')]);
    return ('RESULTS', const []);
  }

  /// the label over the list, and the note for a share Google gave no location for
  static const _matchesNote = 'Google Maps did not say where this is: tap the right one';
  TextStyle get _matchesStyle => _t(Rv.body, color: Rv.orange, weight: FontWeight.w600);

  Widget _listLabel(String label) {
    final text = Text(label, style: _t(Rv.label));
    if (_matchesFor == null) return text;
    // a share Google gave no location for: these are only name matches near the truck
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(_matchesNote, key: const ValueKey('navShareMatches'), style: _matchesStyle),
      SizedBox(height: Rv.s8 * k),
      text,
    ]);
  }

  /// the list: as many list cards as the room holds (nothing scrolls in a card), or why there are none
  Widget _list() {
    final (label, items) = _listItems;
    final Widget body;
    if (_searching && _results.isEmpty) {
      body = Align(
          alignment: Alignment.topCenter,
          heightFactor: 1,
          child: SizedBox.square(dimension: Rv.icon * k, child: CircularProgressIndicator(strokeWidth: 3 * k, color: Rv.accent)));
    } else if (_searchError != null) {
      body = Text(_searchError!, key: const ValueKey('navSearchError'), style: _t(Rv.subtitle));
    } else if (items.isEmpty) {
      body = Text('Search for a place: it goes to the comma, which plans the route', style: _t(Rv.subtitle, color: Rv.text3));
    } else {
      body = LayoutBuilder(builder: (context, c) {
        final rowH = _rowH * k, gap = Rv.s8 * k;
        final n = ((c.maxHeight + gap) / (rowH + gap)).floor().clamp(0, items.length);
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, (icon, p, key)) in items.take(n).indexed) ...[
            if (i > 0) SizedBox(height: gap),
            _place(icon, p, key),
          ],
        ]);
      });
    }
    final shown = items.isEmpty && !_searching && _searchError == null && _matchesFor == null ? '' : label;
    // as tall as it needs, up to the room it has
    return LayoutBuilder(builder: (context, c) {
      final labelH = _textSize(shown, _t(Rv.label), c.maxWidth).height +
          (_matchesFor == null ? 0 : _textSize(_matchesNote, _matchesStyle, c.maxWidth).height + Rv.s8 * k);
      // no room for the label and one card (a short screen with many places): nothing, rather than a label over nothing
      if (c.maxHeight < labelH + (Rv.s8 + _rowH) * k) return const SizedBox.shrink();
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _listLabel(shown),
        SizedBox(height: Rv.s8 * k),
        Flexible(child: body),
      ]);
    });
  }

  /// the search as it floats over the map, every layout: the pill (Back beside it while a route is under way), the
  /// places as chips under it, then the recent places or the results in their own card, as tall as they need
  Widget _floatingSearch() {
    if (!_canSearch) return Align(alignment: Alignment.topLeft, child: _noKeyCard());
    final chips = _chipPlaces;
    final (_, items) = _listItems;
    final hasList = _searching && _results.isEmpty || _searchError != null || items.isNotEmpty || _matchesFor != null;
    return Column(key: const ValueKey('navSearchPanel'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: _searchField(floating: true)),
        if (st.navDestination != null) ...[
          SizedBox(width: Rv.s8 * k),
          _pill('Back', () => setState(() => _newSearch = false), key: 'navSearchBack', fit: true),
        ],
      ]),
      if (chips.isNotEmpty) ...[SizedBox(height: Rv.s12 * k), _chips(chips)],
      if (hasList) ...[
        SizedBox(height: Rv.s12 * k),
        // as tall as the list needs (_list sizes itself), up to what is left
        Flexible(
          child: Container(
            padding: EdgeInsets.all(Rv.cardPad * k),
            decoration: Rv.cardBox(k, Rv.around(Rv.cardPad)).copyWith(boxShadow: _shadow),
            child: _list(),
          ),
        ),
      ],
    ]);
  }

  /// while the keyboard is up: the field across the top, the places under it, the results in a
  /// grid filling what is left above the keyboard
  Widget _wideSearch() {
    final chips = _chipPlaces;
    return LayoutBuilder(builder: (context, c) {
      final columns = (c.maxWidth / (Rv.cardMin * k)).floor().clamp(1, 3);
      final shown = _results.length;
      return Column(key: const ValueKey('navSearchWide'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: _searchField(floating: true)),
          SizedBox(width: Rv.s8 * k),
          // puts the keyboard away, and with it the wide layout
          _pill('Cancel', () => _focus.unfocus(), key: 'navKeyboardCancel', fit: true),
          if (st.navDestination != null) ...[
            SizedBox(width: Rv.s8 * k),
            _pill('Back', () {
              _focus.unfocus();
              setState(() => _newSearch = false);
            }, key: 'navSearchBack', fit: true),
          ],
        ]),
        if (chips.isNotEmpty) ...[SizedBox(height: Rv.s12 * k), _chips(chips)],
        SizedBox(height: Rv.s16 * k),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _listLabel('RESULTS'),
          const Spacer(),
          if (shown > 0)
            Text('Tap one to see the route and start${shown > columns * 2 ? ' · scroll for more' : ''}', style: _t(_caption)),
        ]),
        SizedBox(height: Rv.s8 * k),
        Expanded(
          child: _searching && _results.isEmpty || _searchError != null
              ? _list()
              : GridView.builder(
                  key: const ValueKey('navResultsGrid'),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: Rv.s8 * k,
                    crossAxisSpacing: Rv.s8 * k,
                    mainAxisExtent: _rowH * k,
                  ),
                  itemCount: shown,
                  itemBuilder: (_, i) => _place(Icons.place_outlined, _results[i], 'navResult_${_results[i].name}', selected: i == 0),
                ),
        ),
      ]);
    });
  }

  /// a list card: a circle icon, the bold name, the grey address, and how far it is from the truck
  Widget _place(IconData icon, Place p, String key, {bool selected = false}) {
    final dist = st.gpsFix ? formatNavDistance(distanceMetres(st.gpsLat, st.gpsLon, p.lat, p.lon), st.isMetric) : '';
    final r = BorderRadius.circular(Rv.rControl * k);
    return Material(
      color: Rv.raised,
      shape: RoundedRectangleBorder(borderRadius: r, side: selected ? BorderSide(color: Rv.accent, width: 2 * k) : BorderSide.none),
      child: InkWell(
        key: ValueKey(key),
        borderRadius: r,
        onTap: () => _pick(p),
        child: SizedBox(
          height: _rowH * k,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: Rv.s12 * k),
            child: _listHead(icon, p.name, p.address, small: true, trailing: dist.isEmpty ? null : Text(dist, style: _t(Rv.subtitle))),
          ),
        ),
      ),
    );
  }

  /// Rivian's list card's insides: a circle icon, a bold title, a grey line under it. [small]: a list's (a 40 pt
  /// circle, a headline), else a card's own (52 pt, a title)
  Widget _listHead(IconData icon, String title, String? sub, {Widget? trailing, bool small = false, Color iconColor = Rv.text}) {
    final d = (small ? Rv.circle - Rv.s12 : Rv.circleSmall) * k;
    return Row(children: [
      Container(
        width: d,
        height: d,
        decoration: const BoxDecoration(color: Rv.circleFill, shape: BoxShape.circle),
        child: Icon(icon, color: iconColor, size: (small ? Rv.iconSmall : Rv.icon) * k),
      ),
      SizedBox(width: Rv.s12 * k),
      Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, maxLines: small ? 1 : 2, overflow: TextOverflow.ellipsis, style: _t(small ? Rv.headline : Rv.title)),
          if (sub != null && sub.isNotEmpty) ...[
            SizedBox(height: Rv.s2 * k),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: _t(small ? Rv.subtitle : Rv.subtitle)),
          ],
        ]),
      ),
      if (trailing != null) ...[SizedBox(width: Rv.s8 * k), trailing],
    ]);
  }

  // -- the route card --

  Widget _routeCard(Place p, {required bool justPicked}) {
    final error = _sendError ?? (st.navDestinationError?.isNotEmpty == true ? st.navDestinationError : null);
    // navd's figures are for this place once the comma has taken it as its destination
    final dest = st.navDestination;
    final routed = st.navValid && dest != null && (!justPicked || p.sameSpot(Place(name: '', address: '', lat: dest.$1, lon: dest.$2)));
    final waitedLong = _pickedAt != null && DateTime.now().difference(_pickedAt!) > navPlanningPatience;
    final Widget status;
    if (error != null) {
      status = _note(error, key: 'navError', color: Rv.red);
    } else if (st.navigationEnabled == false) {
      status = _note('Turn on Navigation on the comma: it plans the route', key: 'navTurnOn', color: Rv.orange);
    } else if (routed) {
      final arrival = DateTime.now().add(Duration(seconds: st.navTimeRemaining.round()));
      status = Row(key: const ValueKey('navEta'), children: [
        _figure('ARRIVE', formatArrival(arrival)),
        SizedBox(width: Rv.s24 * k),
        _figure('TIME', formatNavDuration(st.navTimeRemaining)),
        SizedBox(width: Rv.s24 * k),
        _figure('DISTANCE', formatNavDistance(st.navDistanceRemaining, st.isMetric)),
      ]);
    } else {
      status = _note(
        waitedLong
            ? 'No route yet: the comma plans routes while driving, with a GPS fix'
            : 'Planning the route on the comma…',
        key: waitedLong ? 'navNoRoute' : 'navPlanning',
      );
    }
    // the trip in the Rivian's own navigation (Rivian Navigation Sync on the comma), or how to get it
    final Widget? trip = st.rivian?.trip != null
        ? _rivianTrip(st.rivian!.trip!)
        : (st.brand == 'rivian'
            ? _note('Start the trip in your Rivian to see battery at arrival and charging stops', key: 'navRivianHint', color: Rv.text3)
            : null);
    final saved = widget.settings.navSaved.any((x) => x.sameSpot(p));
    final actions = <(String, VoidCallback, String, IconData?)>[
      ('Set Home', () => widget.settings.setNavHome(p), 'navSaveHome', Icons.home_outlined),
      ('Set Work', () => widget.settings.setNavWork(p), 'navSaveWork', Icons.work_outline),
      (saved ? 'Saved ✓' : 'Save…', () => _savePlace(p), 'navSavePlace', saved ? null : Icons.bookmark_outline),
      if (!justPicked) ('New', () => setState(() => _newSearch = true), 'navNewSearch', Icons.search),
    ];
    // the widest pill at full size: its words (as _pill sets them), an icon and the padding
    final widest = actions.map((a) => _textSize(a.$1, _t(Rv.body, weight: FontWeight.w600)).width).reduce(max) +
        (Rv.iconSmall + Rv.s4 + 2 * Rv.s8) * k;
    final two = _twoColumns(true) && trip != null;
    final main = [
      _listHead(Icons.flag_outlined, p.name, p.address, iconColor: Rv.accent),
      SizedBox(height: Rv.s16 * k),
      // one height for the figures and for the notes before them, so nothing moves as the route arrives
      ConstrainedBox(constraints: BoxConstraints(minHeight: Rv.s40 * k), child: Align(alignment: Alignment.centerLeft, child: status)),
      SizedBox(height: Rv.s16 * k),
      // side by side; in a sideways phone's narrower first column, one above the other
      Flex(direction: two ? Axis.vertical : Axis.horizontal, mainAxisSize: MainAxisSize.min, crossAxisAlignment: two ? CrossAxisAlignment.stretch : CrossAxisAlignment.center, children: [
        Flexible(
          fit: two ? FlexFit.loose : FlexFit.tight,
          child: justPicked
              ? _pill('Start', widget.onClose, primary: true, key: 'navStart')
              : _pill('Back to driving', widget.onClose, primary: true, key: 'navBackToDriving'),
        ),
        SizedBox(width: Rv.s8 * k, height: Rv.s8 * k),
        Flexible(
            fit: two ? FlexFit.loose : FlexFit.tight,
            child: _pill(justPicked ? 'Cancel' : 'End route', _cancel, key: justPicked ? 'navCancel' : 'navEndRoute')),
      ]),
    ];
    // all in a row when each has room for its words, else two to a row, else one
    Widget actionRows(double width) {
      bool fits(int n) => (width - (n - 1) * Rv.s8 * k) / n >= widest;
      final perRow = fits(actions.length) ? actions.length : (fits(2) ? 2 : 1);
      final rows = [
        for (var i = 0; i < actions.length; i += perRow)
          [for (final a in actions.sublist(i, min(i + perRow, actions.length))) _pill(a.$1, a.$2, key: a.$3, small: true, icon: a.$4)]
      ];
      return Column(mainAxisSize: MainAxisSize.min, children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) SizedBox(height: Rv.s8 * k),
          Row(children: [
            for (final (j, a) in row.indexed) ...[if (j > 0) SizedBox(width: Rv.s8 * k), Expanded(child: a)],
            // an odd one out keeps the others' width
            for (var j = row.length; j < perRow; j++) ...[SizedBox(width: Rv.s8 * k), const Expanded(child: SizedBox())],
          ]),
        ],
      ]);
    }

    final Widget body;
    if (two) {
      body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 25, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: main)),
        SizedBox(width: Rv.cardPad * k),
        Expanded(
          flex: 28,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            trip,
            SizedBox(height: Rv.s12 * k),
            LayoutBuilder(builder: (context, c) => actionRows(c.maxWidth)),
          ]),
        ),
      ]);
    } else {
      body = LayoutBuilder(
        builder: (context, c) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ...main,
          if (trip != null) ...[SizedBox(height: Rv.s16 * k), trip],
          SizedBox(height: Rv.s12 * k),
          actionRows(c.maxWidth),
        ]),
      );
    }
    return _surface('navRouteCard', body);
  }

  /// the Rivian's trip: its stops ahead with arrival time and charge, charging stops' arrive / leave charge, and what's
  /// on the road ahead (Gerry 2026-12-24, mockup riview-navigate-rivian-trip.png)
  Widget _rivianTrip(RivianTrip trip) {
    final metric = st.isMetric;
    final r = st.rivian!;
    final at = st.rivianAt;
    final age = at == null ? null : (r.ageS ?? 0) + DateTime.now().difference(at).inMilliseconds / 1000;
    // upright or a short page has less room: the next stop and the destination; a short one held upright (an iPhone SE), the next stop
    // shortcut: "short" is a page under two cards' widths tall, not the rows that fit; measure if stops still get cut
    final ahead = trip.ahead;
    final stops = _upright && _areaH < 2 * Rv.cardMin * k && ahead.isNotEmpty
        ? [ahead.first]
        : ((_upright || _short) && ahead.length > 2 ? [ahead.first, ahead.last] : ahead.take(4).toList());
    final name = _t(Rv.body, weight: FontWeight.w600);
    final sub = _t(_caption);
    final time = _t(Rv.body, weight: FontWeight.w700).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    String at2(DateTime? t) => t == null ? '' : formatArrival(t);
    Widget stop(RivianStop s) {
      final arrive = trip.arrivalAt(s);
      final String detail;
      final String charge;
      if (s.charger) {
        final mins = s.chargeMin?.round();
        detail = [if (mins != null) 'Charge $mins min', if (s.departure != null) 'leave ${formatArrival(s.departure!)}'].join(' · ');
        charge = s.arriveSoc != null && s.leaveSoc != null ? '${s.arriveSoc!.round()}% → ${s.leaveSoc!.round()}%' : '';
      } else {
        final soc = identical(s, trip.last) ? trip.arriveSoc : s.soc;
        detail = identical(s, trip.last) ? 'Destination' : 'Stop';
        charge = soc == null ? '' : '${soc.round()}% left';
      }
      return Padding(
        padding: EdgeInsets.only(top: Rv.s12 * k),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: Rv.s24 * k,
            height: Rv.s24 * k,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: s.charger ? navChargerColor : navPinColor, shape: BoxShape.circle),
            child: Icon(s.charger ? Icons.bolt : Icons.circle, size: (s.charger ? Rv.s16 : Rv.s8) * k, color: s.charger ? Rv.bg : Rv.text),
          ),
          SizedBox(width: Rv.s12 * k),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.name, style: name),
              if (detail.isNotEmpty) ...[SizedBox(height: Rv.s2 * k), Text(detail, style: sub)],
            ]),
          ),
          SizedBox(width: Rv.s8 * k),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(at2(arrive), style: time),
            if (charge.isNotEmpty) ...[SizedBox(height: Rv.s2 * k), Text(charge, style: sub)],
          ]),
        ]),
      );
    }
    final incident = trip.incidentsAhead.isEmpty ? null : trip.incidentsAhead.first;
    final saves = trip.fasterSavesS;
    final note = incident != null
        ? ('⚠ ${incident.label} in ${incident.km < 1.6 && !metric ? 'under a mile' : '${fmtDistanceKm(incident.km, metric)} ${distanceUnit(metric)}'}', Rv.orange)
        : (saves != null && saves >= 60 ? ('Faster route found: saves ${(saves / 60).round()} min', Rv.accent) : null);
    return Container(
      key: const ValueKey('navRivianTrip'),
      padding: EdgeInsets.fromLTRB(Rv.cardPad * k, Rv.s12 * k, Rv.cardPad * k, Rv.s12 * k),
      decoration: BoxDecoration(color: Rv.raised, borderRadius: BorderRadius.circular(Rv.rControl * k)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text("YOUR RIVIAN'S TRIP", maxLines: 1, overflow: TextOverflow.ellipsis, style: _t(Rv.label))),
          if (trip.stops.length > 1)
            Container(
              padding: EdgeInsets.symmetric(horizontal: Rv.s8 * k, vertical: Rv.s4 * k),
              decoration: BoxDecoration(color: Rv.orange.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(Rv.rPill)),
              child: Text('STOP ${trip.nextStopIndex + 1} OF ${trip.stops.length}', style: _t(Rv.label, color: Rv.orange)),
            ),
        ]),
        for (final s in stops) stop(s),
        if (note != null || age != null) ...[
          SizedBox(height: Rv.s12 * k),
          Container(height: 1, color: Rv.line),
          SizedBox(height: Rv.s8 * k),
          Row(children: [
            if (note != null)
              Expanded(child: Text(note.$1, key: const ValueKey('navRivianNote'), maxLines: 1, overflow: TextOverflow.ellipsis, style: sub.copyWith(color: note.$2)))
            else
              const Spacer(),
            if (age != null) Text('Rivian · ${fmtAge(age).toLowerCase()}', style: sub.copyWith(color: Rv.text3)),
          ]),
        ],
      ]),
    );
  }

  /// asks for a name and keeps [p] in the saved places (saving it again renames it)
  Future<void> _savePlace(Place p) async {
    final saved = widget.settings.navSaved.where((k) => k.sameSpot(p)).firstOrNull;
    final name = await askPlaceName(context, title: 'Save place', initial: saved?.name ?? p.name);
    if (name == null || !mounted) return;
    await widget.settings.saveNavPlace(p.named(name));
    if (mounted) setState(() {});  // "Saved ✓"
  }

  Widget _figure(String label, String value) => Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: _t(Rv.label)),
            SizedBox(height: Rv.s4 * k),
            Text(value, style: _t(Rv.figure)),
          ]),
        ),
      );

  Widget _note(String text, {required String key, Color color = Rv.text2}) => Text(text, key: ValueKey(key), style: _t(Rv.body, color: color));

  /// a pill button: [primary] green, else grey. [small]: a touch target's height and a chip's words, else a field's
  /// height; [fit]: as wide as its words
  Widget _pill(String text, VoidCallback onTap, {required String key, bool primary = false, bool small = false, bool fit = false, IconData? icon}) {
    final fg = primary ? Rv.bg : Rv.text;
    final label = Text(text, maxLines: 1, style: _t(small ? Rv.body : Rv.headline, color: fg, weight: small ? FontWeight.w600 : FontWeight.w700));
    final content = icon == null
        ? label
        : Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, color: Rv.text2, size: Rv.iconSmall * k), SizedBox(width: Rv.s4 * k), label]);
    return Material(
      color: primary ? Rv.accent : Rv.raised,
      shape: const StadiumBorder(),
      child: InkWell(
        key: ValueKey(key),
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Container(
          height: (small ? Rv.touch : Rv.field) * k,
          padding: EdgeInsets.symmetric(horizontal: (small ? Rv.s8 : Rv.s20) * k),
          alignment: Alignment.center,
          // never cut: a long word shrinks a little instead
          child: fit ? content : FittedBox(fit: BoxFit.scaleDown, child: content),
        ),
      ),
    );
  }
}

/// asks for a place's name; null for Cancel. Used to save a place and to rename one
Future<String?> askPlaceName(BuildContext context, {required String title, required String initial}) async {
  final field = TextEditingController(text: initial);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
      key: const ValueKey('placeNameDialog'),
      title: Text(title),
      content: SizedBox(
        width: double.maxFinite,
        child: TextField(
          key: const ValueKey('placeNameField'),
          controller: field,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(hintText: 'Name, e.g. Gym or Mum\'s'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
      ),
      actions: [
        TextButton(key: const ValueKey('placeNameCancel'), onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(key: const ValueKey('placeNameSave'), onPressed: () => Navigator.of(context).pop(field.text), child: const Text('Save')),
      ],
    ),
  );
  final n = name?.trim();
  return n == null || n.isEmpty ? null : n;
}
