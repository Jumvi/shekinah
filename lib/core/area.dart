import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Espace de l'écran ouvert : `/stock` pour le gérant, `/owner` pour le propriétaire.
/// Les écrans partagés s'en servent pour leurs liens.
String areaOf(BuildContext context) => GoRouterState.of(context).uri.path.startsWith('/stock') ? '/stock' : '/owner';
