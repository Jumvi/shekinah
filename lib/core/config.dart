import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';

/// Région des Cloud Functions : doit être la même que REGION dans functions/src/config.ts.
const functionsRegion = 'europe-west1';

/// Lancer avec `--dart-define=USE_EMULATORS=true` pour travailler sur les émulateurs Firebase.
const useEmulators = bool.fromEnvironment('USE_EMULATORS');

/// Adresse du serveur qui remplace les Cloud Functions tant que le projet n'a pas le forfait Blaze
/// (functions/src/server.ts). Vide, ou avec les émulateurs : on appelle les Cloud Functions.
const _serverUrl = String.fromEnvironment('SERVER_URL');
const serverUrl = useEmulators ? '' : _serverUrl;

/// Adresse du site donnée aux boutiques, pour les liens envoyés depuis l'application Android.
const siteUrl = 'https://shekinah-boutiques.web.app';

/// Taille maximale d'une photo de produit ; la même limite est dans firestore.rules.
const maxPhotoBytes = 700 * 1024;

/// Taille maximale d'une photo de profil ou de pointage ; la même limite est dans firestore.rules.
const maxSmallPhotoBytes = 200 * 1024;

/// Début d'un `photoUrl` qui désigne une photo rangée dans Firestore (`productPhotos/<id>`).
const firestorePhotoPrefix = 'firestore:';

/// Hôte des émulateurs : 10.0.2.2 depuis l'émulateur Android, localhost ailleurs.
const emulatorHost = String.fromEnvironment('EMULATOR_HOST', defaultValue: 'localhost');

/// Taux de change par défaut si le document settings/app n'existe pas encore.
const defaultUsdToCdf = 2850.0;

Future<void> connectToEmulators() async {
  FirebaseFirestore.instance.useFirestoreEmulator(emulatorHost, 8085);
  await FirebaseAuth.instance.useAuthEmulator(emulatorHost, 9098);
  FirebaseFunctions.instanceFor(region: functionsRegion).useFunctionsEmulator(emulatorHost, 5003);
  await FirebaseStorage.instance.useStorageEmulator(emulatorHost, 9198);
}
