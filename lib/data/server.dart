import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:http/http.dart' as http;

import '../core/config.dart';

/// Fonction serveur, sur notre serveur ou sur les Cloud Functions selon [serverUrl].
HttpsCallable serverFunction(FirebaseFunctions functions, String name) {
  if (serverUrl.isEmpty) return functions.httpsCallable(name);
  return functions.httpsCallableFromUrl(
    '$serverUrl/$name',
    // L'hébergement gratuit s'endort : le premier appel peut attendre une minute.
    options: HttpsCallableOptions(timeout: const Duration(seconds: 120)),
  );
}

/// Réveille le serveur pour qu'il applique ce qui vient d'être enregistré. Sans attendre et sans
/// erreur : s'il ne répond pas, il rattrapera tout à son prochain réveil.
void wakeServer() {
  if (serverUrl.isEmpty) return;
  unawaited(http.get(Uri.parse('$serverUrl/wake')).then((_) {}, onError: (_) {}));
}
