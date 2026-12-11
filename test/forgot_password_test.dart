import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/features/auth/login_screen.dart';

void main() {
  Future<void> open(WidgetTester tester, Future<void> Function(String) send, {String email = ''}) =>
      tester.pumpWidget(MaterialApp(home: ForgotPasswordDialog(initialEmail: email, send: send)));

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(find.text('Envoyer le lien'));
    await tester.pumpAndSettle();
  }

  testWidgets('un e-mail vide n’envoie rien', (tester) async {
    var calls = 0;
    await open(tester, (_) async => calls++);
    await submit(tester);
    expect(calls, 0);
    expect(find.text('Indiquez votre e-mail.'), findsOneWidget);
  });

  testWidgets('envoie le lien à l’adresse saisie, sans espaces', (tester) async {
    String? sentTo;
    await open(tester, (e) async => sentTo = e);
    await tester.enterText(find.byType(TextField), ' a@b.cd ');
    await submit(tester);
    expect(sentTo, 'a@b.cd');
    expect(find.text('Vérifiez vos e-mails'), findsOneWidget);
  });

  testWidgets('un compte inconnu donne la même réponse', (tester) async {
    await open(tester, (_) async => throw FirebaseAuthException(code: 'user-not-found'), email: 'a@b.cd');
    await submit(tester);
    expect(find.text('Vérifiez vos e-mails'), findsOneWidget);
  });

  testWidgets('sans internet, l’erreur s’affiche et on peut réessayer', (tester) async {
    await open(tester, (_) async => throw FirebaseAuthException(code: 'network-request-failed'), email: 'a@b.cd');
    await submit(tester);
    expect(find.text('Pas de connexion internet.'), findsOneWidget);
    expect(find.text('Envoyer le lien'), findsOneWidget);
  });
}
