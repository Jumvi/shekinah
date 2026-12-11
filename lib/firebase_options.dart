// Configuration Firebase du projet « gestion-boutiques-cd » (même format que flutterfire configure).
// Ces clés identifient l'application auprès de Firebase ; elles ne sont pas secrètes :
// la sécurité repose sur les règles Firestore/Storage et les Cloud Functions.
//
// Pour les émulateurs, lancer avec --dart-define=USE_EMULATORS=true (voir lib/core/config.dart).
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => android,
      TargetPlatform.iOS => ios,
      _ => throw UnsupportedError('Plateforme non configurée pour Firebase : $defaultTargetPlatform'),
    };
  }

  static const _projectId = 'gestion-boutiques-cd';
  static const _senderId = '1079111513787';
  static const _bucket = 'gestion-boutiques-cd.firebasestorage.app';

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyCUkm4yRFJHna6EO5-L9jhNceC3sX9ZbBA',
    appId: '1:1079111513787:web:e8b0974e24c2e90d5f5b9e',
    messagingSenderId: _senderId,
    projectId: _projectId,
    authDomain: 'gestion-boutiques-cd.firebaseapp.com',
    storageBucket: _bucket,
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyBv1Ft270UBIAcM8lHnArKMccFXgZP48cI',
    appId: '1:1079111513787:android:db2afe83cb83024a5f5b9e',
    messagingSenderId: _senderId,
    projectId: _projectId,
    storageBucket: _bucket,
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyBBGEgaq-Li-BTCLZrTn2JxStqpEyfj4ZA',
    appId: '1:1079111513787:ios:9d7f73669280c6ef5f5b9e',
    messagingSenderId: _senderId,
    projectId: _projectId,
    storageBucket: _bucket,
    iosBundleId: 'cd.gestionboutiques.gestionBoutiques',
  );
}
