import 'dart:convert';

import 'package:http/http.dart' as http;

import 'drc_places.dart';

/// Point trouvé pour une adresse.
typedef GeoPoint = ({double lat, double lng, String label});

/// Recherche une adresse sur OpenStreetMap (Nominatim), en RDC d'abord.
/// Rend null si rien n'est trouvé ou sans connexion.
Future<GeoPoint?> findAddress(String query) async {
  final q = query.trim();
  if (q.isEmpty) return null;
  final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
    'q': q,
    'format': 'jsonv2',
    'limit': '1',
    'countrycodes': 'cd',
    'accept-language': 'fr',
  });
  try {
    final res = await http
        .get(uri, headers: const {'User-Agent': 'gestion-boutiques/1.0'})
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return null;
    final list = jsonDecode(res.body) as List;
    if (list.isEmpty) return null;
    final m = list.first as Map<String, dynamic>;
    final lat = double.tryParse('${m['lat']}');
    final lng = double.tryParse('${m['lon']}');
    if (lat == null || lng == null) return null;
    return (lat: lat, lng: lng, label: '${m['display_name'] ?? ''}');
  } catch (_) {
    return null;
  }
}

/// Adresse d'un point (Nominatim /reverse), rapprochée des listes de la RDC.
/// Rend null sans connexion ou si rien n'est trouvé.
Future<AddressGuess?> reverseAddress(double lat, double lng) async {
  final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
    'lat': '$lat',
    'lon': '$lng',
    'format': 'jsonv2',
    'addressdetails': '1',
    'zoom': '18',
    'accept-language': 'fr',
  });
  try {
    final res = await http
        .get(uri, headers: const {'User-Agent': 'gestion-boutiques/1.0'})
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return null;
    final body = jsonDecode(res.body);
    if (body is! Map<String, dynamic> || body['error'] != null) return null;
    final guess = AddressGuess.fromNominatim(body);
    return guess.isEmpty ? null : guess;
  } catch (_) {
    return null;
  }
}
