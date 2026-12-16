import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../core/widgets.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const Scaffold(backgroundColor: AppColors.navy, body: Center(child: CircularProgressIndicator(color: Colors.white)));
}

/// Connexion par e-mail et mot de passe. Les comptes sont créés par le propriétaire.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(email: _email.text.trim(), password: _password.text);
    } on FirebaseAuthException catch (e) {
      setState(() => _error = switch (e.code) {
            'invalid-credential' || 'wrong-password' || 'user-not-found' => 'E-mail ou mot de passe incorrect.',
            'user-disabled' => 'Ce compte est suspendu. Contactez le propriétaire.',
            'network-request-failed' => 'Pas de connexion internet.',
            _ => 'Connexion impossible (${e.code}).',
          });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.navy,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Center(child: BrandLogo(size: 112)),
              const SizedBox(height: 20),
              const Text('La Shekinah GFS',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text('Gestion des boutiques',
                  textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFC9D3E3), fontSize: 15)),
              const SizedBox(height: 32),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(labelText: 'E-mail'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: true,
                autofillHints: const [AutofillHints.password],
                decoration: const InputDecoration(labelText: 'Mot de passe'),
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Color(0xFFFFB4A8))),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Se connecter'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => context.go('/activate'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFF8A97B0)),
                  backgroundColor: Colors.transparent,
                ),
                icon: const Icon(Icons.pin_outlined),
                label: const Text('Première connexion (j’ai un code)'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => showDialog<void>(
                          context: context,
                          builder: (_) => ForgotPasswordDialog(initialEmail: _email.text.trim()),
                        ),
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                child: const Text('Mot de passe oublié ?'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => ref.read(setDemoModeProvider)(true),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFF8A97B0)),
                  backgroundColor: Colors.transparent,
                ),
                icon: const Icon(Icons.science_outlined),
                label: const Text('Essayer avec des données test'),
              ),
              const SizedBox(height: 8),
              const Text('Chaque profil ne voit que ce que son rôle autorise.',
                  textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFC9D3E3), fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}

Future<void> _sendResetEmail(String email) async {
  await FirebaseAuth.instance.setLanguageCode('fr');
  await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
}

/// Envoie un lien de réinitialisation. La réponse est la même que le compte existe ou non,
/// pour ne pas révéler quelles adresses sont enregistrées.
class ForgotPasswordDialog extends StatefulWidget {
  const ForgotPasswordDialog({super.key, this.initialEmail = '', this.send = _sendResetEmail});

  final String initialEmail;
  final Future<void> Function(String email) send;

  @override
  State<ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<ForgotPasswordDialog> {
  late final _email = TextEditingController(text: widget.initialEmail);
  bool _busy = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Indiquez votre e-mail.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await widget.send(email);
    } on FirebaseAuthException catch (e) {
      error = switch (e.code) {
        'user-not-found' => null,
        'invalid-email' => 'Cet e-mail n’est pas valide.',
        'too-many-requests' => 'Trop de demandes. Réessayez plus tard.',
        'network-request-failed' => 'Pas de connexion internet.',
        _ => 'Envoi impossible (${e.code}).',
      };
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _sent = error == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_sent) {
      return AlertDialog(
        title: const Text('Vérifiez vos e-mails'),
        content: Text('Si un compte existe pour ${_email.text.trim()}, un lien pour choisir un nouveau '
            'mot de passe vient d’être envoyé. Regardez aussi dans les spams.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer'))],
      );
    }
    return AlertDialog(
      title: const Text('Mot de passe oublié'),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Nous vous enverrons un lien pour choisir un nouveau mot de passe.'),
          const SizedBox(height: 16),
          TextField(
            controller: _email,
            autofocus: true,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: InputDecoration(labelText: 'E-mail', errorText: _error),
            onSubmitted: (_) => _submit(),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Envoi…' : 'Envoyer le lien')),
      ],
    );
  }
}
