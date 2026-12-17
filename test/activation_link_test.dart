import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/data/providers.dart';
import 'package:gestion_boutiques/features/owner/staff_dialogs.dart';
import 'package:gestion_boutiques/main.dart';
import 'package:gestion_boutiques/models/models.dart';

void main() {
  testWidgets('le lien reçu ouvre la première connexion avec l’e-mail, même après le chargement', (tester) async {
    const email = 'aline+boutique@exemple.com';
    final link = Uri.parse(activationLink(email));
    expect(link.toString(), isNot(contains('code')));
    tester.platformDispatcher.defaultRouteNameTestValue = link.fragment;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);

    final profile = StreamController<UserProfile?>();
    addTearDown(profile.close);
    await tester.pumpWidget(ProviderScope(
      overrides: [currentProfileProvider.overrideWith((ref) => profile.stream)],
      child: const GestionBoutiquesApp(),
    ));
    await tester.pump();
    profile.add(null); // personne n'est connecté
    await tester.pumpAndSettle();
    expect(find.text('Activer mon compte'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, email), findsOneWidget);
  });
}
