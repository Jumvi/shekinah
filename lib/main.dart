import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'app/app_root.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/config.dart';
import 'data/server.dart';
import 'firebase_options.dart';
import 'core/currency.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Données gardées sur l'appareil : la caisse continue de vendre sans internet.
  FirebaseFirestore.instance.settings = const Settings(
    persistenceEnabled: true,
    cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
  );
  if (useEmulators) await connectToEmulators();

  Intl.defaultLocale = 'fr_FR';
  await initializeDateFormatting('fr_FR');
  runApp(AppRoot(
    // Lien à envoyer pour faire essayer l'application : <adresse du site>/?demo=1
    startInDemo: Uri.base.queryParameters['demo'] == '1',
    child: const GestionBoutiquesApp(),
  ));

  // Ouvre le serveur dès maintenant, puis une fois les ventes faites hors ligne envoyées.
  wakeServer();
  FirebaseFirestore.instance.waitForPendingWrites().then((_) => wakeServer(), onError: (_) {});
}

class GestionBoutiquesApp extends ConsumerWidget {
  const GestionBoutiquesApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'La Shekinah GFS',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => CurrencyScope(child: child ?? const SizedBox.shrink()),
      locale: const Locale('fr', 'FR'),
      supportedLocales: const [Locale('fr', 'FR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    );
  }
}
