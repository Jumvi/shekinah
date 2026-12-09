// Configuration pour les émulateurs Firebase (projet « demo-gestion-boutiques »).
// Les valeurs sont factices : un projet dont l'identifiant commence par « demo- »
// ne fonctionne qu'avec les émulateurs, sans connexion à Google.
//
// Pour brancher un vrai projet Firebase, remplacez ce fichier avec :
//   dart pub global activate flutterfire_cli
//   flutterfire configure --project=<id-du-projet> --platforms=android,ios,web
import 'package:firebase_core/firebase_core.dart';

class DefaultFirebaseOptions {
  static const _projectId = 'demo-gestion-boutiques';

  static FirebaseOptions get currentPlatform => const FirebaseOptions(
        apiKey: 'demo-api-key',
        appId: '1:000000000000:web:0000000000000000000000',
        messagingSenderId: '000000000000',
        projectId: _projectId,
        authDomain: '$_projectId.firebaseapp.com',
        storageBucket: '$_projectId.appspot.com',
        iosBundleId: 'cd.gestionboutiques.gestionBoutiques',
      );
}
