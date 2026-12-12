// Mapbox: the map tiles and place search for Navigate (Gerry 2026-12-08: switch from MapTiler).
//
// Each driver brings their own public access token (pk.…), entered in Settings > Navigation and
// kept in AppSettings.mapboxToken; builds carry none. Requests go straight from the head unit to
// Mapbox:
//   tiles   Static Tiles API, Mapbox's Navigation Night (dark) / Navigation Day (light) styles,
//           256 px raster tiles (one request each)
//   search  Search Box API text search (/search/searchbox/v1/forward): addresses and places
//           (POIs), near the truck; billed per request
//   check   Tokens API (/tokens/v2): whether a token is valid before it's saved
// Mapbox's terms ask for "© Mapbox © OpenStreetMap" on the map (mapAttribution).

import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:opview/services/nav/places.dart';

const mapboxUserAgent = 'RiView/0.2 (Android head unit)';
/// on the web the browser sends its own User-Agent: one of ours makes it ask Mapbox first (CORS), and
/// Mapbox allows only Content-Type, so the browser would block every request
const mapboxHeaders = kIsWeb ? <String, String>{} : {'User-Agent': mapboxUserAgent};

/// the map styles: Navigation Night for the dark map, Navigation Day for the light one
const mapboxNightStyle = 'mapbox/navigation-night-v1';
const mapboxDayStyle = 'mapbox/navigation-day-v1';

/// the map's 256 px raster tiles (one API request each), night or [light] (day)
String mapTileUrl(String token, {bool light = false}) =>
    'https://api.mapbox.com/styles/v1/${light ? mapboxDayStyle : mapboxNightStyle}/tiles/256/{z}/{x}/{y}'
    '?access_token=${Uri.encodeQueryComponent(token)}';

/// shown on the map, as Mapbox's and OpenStreetMap's terms ask
const mapAttribution = '© Mapbox © OpenStreetMap';

/// where to get a token, for Settings and Navigate
const mapboxTokenHelp = 'Free at mapbox.com: sign up, then Account › Tokens. '
    'Copy the Default public token (it starts with pk.), or make a new public one.';

/// the text search for [query], ranked near [lat], [lon] when known
Uri geocodingUri(String query, {required String token, double? lat, double? lon, int limit = 6}) => Uri.https(
      'api.mapbox.com',
      '/search/searchbox/v1/forward',
      {
        'q': query.trim(),
        'access_token': token,
        'auto_complete': 'true',
        'language': 'en',
        'limit': '${limit.clamp(1, 10)}',
        if (lat != null && lon != null) 'proximity': '$lon,$lat',
      },
    );

/// places from a Search Box answer (GeoJSON features: properties.name, full_address /
/// place_formatted, geometry.coordinates [lon, lat])
List<Place> parseGeocoding(String body) {
  final j = jsonDecode(body);
  if (j is! Map) return [];
  final out = <Place>[];
  for (final f in (j['features'] as List? ?? const [])) {
    if (f is! Map) continue;
    final props = f['properties'] is Map ? f['properties'] as Map : const {};
    final geometry = f['geometry'] is Map ? f['geometry'] as Map : const {};
    double? lat, lon;
    final c = geometry['coordinates'];
    if (c is List && c.length >= 2 && c[0] is num && c[1] is num) {
      lon = (c[0] as num).toDouble();
      lat = (c[1] as num).toDouble();
    } else if (props['coordinates'] is Map) {
      final pc = props['coordinates'] as Map;
      if (pc['latitude'] is num && pc['longitude'] is num) {
        lat = (pc['latitude'] as num).toDouble();
        lon = (pc['longitude'] as num).toDouble();
      }
    }
    if (lat == null || lon == null) continue;
    final name = (props['name'] as String? ?? '').trim();
    var address = (props['full_address'] as String? ?? props['place_formatted'] as String? ?? '').trim();
    // an address's full_address starts with its name: "2655 El Camino Real, Tustin, ..."
    if (name.isNotEmpty && address.startsWith(name)) address = address.substring(name.length).replaceFirst(RegExp(r'^,\s*'), '');
    out.add(Place(name: name.isEmpty ? address : name, address: address, lat: lat, lon: lon));
  }
  return out;
}

/// what a refusal from Mapbox means, for the driver
String mapboxRefusal(int status) => switch (status) {
      401 => 'Mapbox refused the token (401): check it',
      403 => 'Mapbox refused the token (403): check its URL restrictions and the account',
      429 => 'Too many requests to Mapbox for now (429)',
      _ => 'Mapbox answered $status',
    };

/// search-as-you-type with [token]; throws on a network or Mapbox error
Future<List<Place>> searchPlaces(http.Client client, String token, String query, {double? lat, double? lon}) async {
  final r = await client
      .get(geocodingUri(query, token: token, lat: lat, lon: lon), headers: mapboxHeaders)
      .timeout(const Duration(seconds: 8));
  if (r.statusCode != 200) throw StateError('Search failed: ${mapboxRefusal(r.statusCode)}');
  return parseGeocoding(r.body);
}

/// the Tokens API's check of [token]
Uri tokenCheckUri(String token) => Uri.https('api.mapbox.com', '/tokens/v2', {'access_token': token});

/// whether [token] works: Mapbox's own token check. Null when it does, otherwise why not
Future<String?> checkMapboxToken(http.Client client, String token) async {
  final t = token.trim();
  if (t.isEmpty) return 'Enter a token';
  if (t.startsWith('sk.')) return 'That\'s a secret token (sk.): use a public one, which starts with pk.';
  if (!RegExp(r'^pk\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$').hasMatch(t)) {
    return "That doesn't look like a Mapbox public token: it starts with pk. and has no spaces";
  }
  try {
    final r = await client.get(tokenCheckUri(t), headers: mapboxHeaders).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return mapboxRefusal(r.statusCode);
    final j = jsonDecode(r.body);
    final code = j is Map ? j['code'] : null;
    return switch (code) {
      'TokenValid' => null,
      'TokenExpired' => 'Mapbox says the token has expired',
      'TokenRevoked' => 'Mapbox says the token was deleted',
      _ => 'Mapbox doesn\'t accept the token (${code ?? 'no answer'})',
    };
  } catch (_) {
    return 'Could not reach Mapbox: is this device online?';
  }
}
