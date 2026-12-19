import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../core/config.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

/// Gestion d'un compte : code de première connexion, e-mail et boutiques.

/// « Kolwezi Centre, Kananga », la boutique principale en premier.
String shopsLabel(UserProfile u, Map<String, String> names) =>
    u.shopIds.isEmpty ? '—' : u.shopIds.map((id) => names[id] ?? '?').join(', ');

Future<bool> confirmAction(BuildContext context, String title, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continuer')),
        ],
      ),
    ) ??
    false;

Future<void> renewActivationCode(BuildContext context, WidgetRef ref, UserProfile u) async {
  if (!await confirmAction(context, 'Nouveau code pour ${u.name} ?',
      'L’ancien code ne marchera plus. Avec le nouveau, la personne choisira un nouveau mot de passe.')) {
    return;
  }
  if (!context.mounted) return;
  String? code;
  await runAction(context, () async => code = await ref.read(repositoryProvider).resetActivationCode(u.id));
  if (code != null && context.mounted) {
    await showActivationCode(context, name: u.name, email: u.email, phone: u.phone, code: code!);
  }
}

/// Faute de frappe à la création : possible tant que la personne ne s'est jamais connectée.
Future<void> fixStaffEmail(BuildContext context, WidgetRef ref, UserProfile u) async {
  final email = await showDialog<String>(context: context, builder: (_) => _EmailDialog(user: u));
  if (email == null || !context.mounted) return;
  String? code;
  await runAction(context, () async => code = await ref.read(repositoryProvider).setStaffEmail(u.id, email),
      success: 'E-mail corrigé.');
  if (code != null && context.mounted) {
    await showActivationCode(context, name: u.name, email: email, phone: u.phone, code: code!);
  }
}

class _EmailDialog extends StatefulWidget {
  const _EmailDialog({required this.user});
  final UserProfile user;

  @override
  State<_EmailDialog> createState() => _EmailDialogState();
}

class _EmailDialogState extends State<_EmailDialog> {
  late final _email = TextEditingController(text: widget.user.email);

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final email = _email.text.trim();
    return AlertDialog(
      title: Text('E-mail de ${widget.user.name}'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _email,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'E-mail de connexion'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          const InfoNote(text: 'Un nouveau code s’affichera. L’ancien ne marchera plus.'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(
          onPressed: email.contains('@') && email != widget.user.email ? () => Navigator.pop(context, email) : null,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

/// Lien de première connexion avec l'e-mail déjà rempli. Le code n'y figure pas.
String activationLink(String email) =>
    '${kIsWeb ? Uri.base.origin : siteUrl}/#/activate?email=${Uri.encodeQueryComponent(email)}';

/// Affiche le code une seule fois : le serveur n'en garde qu'une empreinte.
Future<void> showActivationCode(BuildContext context,
    {required String name, required String email, required String phone, required String code}) {
  final message = 'Bonjour $name, voici votre code de première connexion à l’application La Shekinah GFS : $code\n'
      'Ouvrez ce lien, saisissez le code et choisissez votre mot de passe :\n${activationLink(email)}\n'
      'Votre e-mail de connexion : $email\n'
      'Le code est valable 7 jours.';
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => Consumer(builder: (ctx, ref, _) {
      final demo = ref.watch(isDemoProvider);
      return AlertDialog(
        title: Text('Code de $name'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SelectableText(code, style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700, letterSpacing: 8)),
            const SizedBox(height: 12),
            SelectableText(email,
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const Text('Vérifiez cette adresse lettre par lettre : le code ne marche qu’avec elle.',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 12),
            if (demo)
              const InfoNote(
                text: 'Mode test : code fictif. Il ne marche pas dans la vraie application, ne l’envoyez à personne.',
                tone: Tone.warning,
              )
            else ...[
              const Text('Valable 7 jours. Notez-le ou envoyez-le maintenant : il ne sera plus affiché.',
                  textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                TextButton.icon(
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(ctx);
                    await Clipboard.setData(ClipboardData(text: message));
                    messenger.showSnackBar(const SnackBar(content: Text('Message copié.')));
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copier'),
                ),
                TextButton.icon(
                  onPressed: () => runAction(ctx, () async {
                    // Avec un numéro international, WhatsApp ouvre directement la bonne conversation.
                    final number = phone.trim().startsWith('+') ? phone.replaceAll(RegExp(r'\D'), '') : '';
                    final uri = Uri.https('wa.me', '/$number', {'text': message});
                    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) throw 'WhatsApp ne s’ouvre pas.';
                  }),
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('WhatsApp'),
                ),
              ]),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(demo ? 'Fermer' : 'J’ai transmis le code')),
        ],
      );
    }),
  );
}

/// Choix de plusieurs boutiques. La première choisie est la principale.
class ShopsPicker extends ConsumerWidget {
  const ShopsPicker({super.key, required this.selected, required this.onChanged});

  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final names = ref.watch(shopNamesProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final s in shops)
          FilterChip(
            label: Text(s.name),
            selected: selected.contains(s.id),
            onSelected: (on) => onChanged(on ? [...selected, s.id] : [for (final id in selected) if (id != s.id) id]),
          ),
      ]),
      const SizedBox(height: 8),
      Text(
        selected.isEmpty
            ? 'Choisissez au moins une boutique.'
            : 'Principale : ${names[selected.first] ?? ''}. C’est la première choisie ; ses absences y sont comptées.',
        style: const TextStyle(color: AppColors.muted, fontSize: 12),
      ),
    ]);
  }
}

/// Boutiques d'un employé : plusieurs pour un gérant, une seule pour un vendeur ou un magasinier.
Future<void> showManagerShops(BuildContext context, WidgetRef ref, UserProfile u) async {
  final manager = u.realRole == Role.manager;
  var selected = u.shopIds;
  final result = await showDialog<List<String>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(manager ? 'Boutiques de ${u.name}' : 'Boutique de ${u.name}'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: manager
                ? ShopsPicker(selected: selected, onChanged: (v) => setState(() => selected = v))
                : Consumer(builder: (ctx, ref, _) {
                    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final s in shops)
                          ChoiceChip(
                            label: Text(s.name),
                            selected: selected.firstOrNull == s.id,
                            onSelected: (_) => setState(() => selected = [s.id]),
                          ),
                      ]),
                      const SizedBox(height: 12),
                      if (u.realRole == Role.seller)
                        const InfoNote(
                          text: 'Sa caisse et ses pointages passent à la nouvelle boutique. '
                              'Si sa caisse est ouverte, demandez-lui de la fermer avant le changement.',
                          tone: Tone.warning,
                        ),
                    ]);
                  }),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(
            onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, selected),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    ),
  );
  if (result == null || !context.mounted) return;
  await runAction(context, () => ref.read(repositoryProvider).setManagerShops(u.id, result),
      success: manager ? 'Boutiques enregistrées.' : 'Boutique changée.');
}
