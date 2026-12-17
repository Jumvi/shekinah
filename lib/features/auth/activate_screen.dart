import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';

/// Première connexion : l'e-mail et le code à 6 chiffres donnés par le propriétaire permettent de
/// choisir un mot de passe. La personne complète ensuite son profil.
class ActivateScreen extends ConsumerStatefulWidget {
  const ActivateScreen({super.key, this.email = ''});

  /// E-mail du lien reçu, déjà rempli.
  final String email;

  @override
  ConsumerState<ActivateScreen> createState() => _ActivateScreenState();
}

class _ActivateScreenState extends ConsumerState<ActivateScreen> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_email, _code, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final email = _email.text.trim();
    try {
      await ref.read(repositoryProvider).activateAccount(email: email, code: _code.text, password: _password.text);
      // Le routeur ouvre ensuite le profil à compléter.
      await FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: _password.text);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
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
            child: Form(
              key: _form,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: BrandLogo(size: 112)),
                const SizedBox(height: 20),
                const Text('Première connexion',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                const Text('Saisissez le code à 6 chiffres reçu du propriétaire, puis choisissez votre mot de passe.',
                    textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFC9D3E3), fontSize: 15)),
                const SizedBox(height: 28),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(labelText: 'E-mail', helperText: 'Celui que vous avez donné au propriétaire'),
                  validator: (v) => (v ?? '').contains('@') ? null : 'E-mail invalide',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  autofillHints: const [AutofillHints.oneTimeCode],
                  style: const TextStyle(fontSize: 22, letterSpacing: 8, fontWeight: FontWeight.w600),
                  decoration: const InputDecoration(labelText: 'Code à 6 chiffres', counterText: ''),
                  validator: (v) => (v ?? '').length == 6 ? null : '6 chiffres',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  decoration: const InputDecoration(labelText: 'Nouveau mot de passe'),
                  validator: (v) => (v ?? '').length < 8 ? '8 caractères minimum' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _confirm,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Répétez le mot de passe'),
                  validator: (v) => v == _password.text ? null : 'Les deux mots de passe sont différents',
                  onFieldSubmitted: (_) => _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Color(0xFFFFB4A8))),
                ],
                const SizedBox(height: 20),
                FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Vérification…' : 'Activer mon compte')),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy ? null : () => context.go('/login'),
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  child: const Text('J’ai déjà un mot de passe'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
