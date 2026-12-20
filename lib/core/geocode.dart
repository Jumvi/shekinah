import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import 'drc_places.dart';

/// OpenStreetMap demande qu'une application se nomme ; un navigateur refuse cet en-tête et envoie le sien.
const _headers = kIsWeb ? <String, String>{} : {'User-Agent': 'gestion-boutiques/1.0'};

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
        .get(uri, headers: _headers)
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
///
/// Au plus près d'abord (la rue) ; si la commune ou le quartier manquent, deux recherches plus larges
/// (quartier, puis cité) les complètent, à une seconde d'intervalle comme le demande OpenStreetMap.
/// Une position hors de la RDC est rendue telle quelle (voir [AddressGuess.inDrc]) pour être signalée.
/// Rend null sans connexion ou si rien n'est trouvé.
Future<AddressGuess?> reverseAddress(double lat, double lng) async {
  AddressGuess? guess;
  for (final zoom in const [18, 16, 14]) {
    if (guess != null) {
      if (!guess.inDrc || (guess.commune.isNotEmpty && guess.quartier.isNotEmpty)) break;
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    }
    final found = await _reverse(lat, lng, zoom);
    guess = guess == null ? found : guess.merge(found);
  }
  return guess == null || (guess.isEmpty && guess.inDrc) ? null : guess;
}

Future<AddressGuess?> _reverse(double lat, double lng, int zoom) async {
  final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
    'lat': '$lat',
    'lon': '$lng',
    'format': 'jsonv2',
    'addressdetails': '1',
    'zoom': '$zoom',
    'accept-language': 'fr',
  });
  try {
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return null;
    final body = jsonDecode(utf8.decode(res.bodyBytes));
    if (body is! Map<String, dynamic> || body['error'] != null) return null;
    return AddressGuess.fromNominatim(body);
  } catch (_) {
    return null;
  }
}

/// Coordonnées copiées de Google Maps (« -10.71, 25.46 ») ou lien contenant « @lat,lng » ou « q=lat,lng ».
GeoPoint? parseCoordinates(String input) {
  String text;
  try {
    text = Uri.decodeFull(input.trim());
  } catch (_) {
    text = input.trim();
  }
  const n = r'(-?\d{1,3}(?:\.\d+)?)';
  for (final pattern in [
    RegExp('@$n,\\s*$n'),
    RegExp('[?&](?:q|query|ll|destination)=$n,\\s*$n'),
    RegExp('!3d$n!4d$n'),
    RegExp('^$n\\s*[,; ]\\s*$n\$'),
  ]) {
    final m = pattern.firstMatch(text);
    if (m == null) continue;
    final lat = double.tryParse(m.group(1)!);
    final lng = double.tryParse(m.group(2)!);
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) return null;
    return (lat: lat, lng: lng, label: '');
  }
  return null;
}
