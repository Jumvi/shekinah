import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../core/data_table_card.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

// ---------------------------------------------------------------------------
// Menu « Plus »
// ---------------------------------------------------------------------------

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final users = ref.watch(usersProvider).valueOrNull ?? const [];
    final rate = ref.watch(usdToCdfProvider);
    final month = monthKey(DateTime.now());
    final charges = ref.watch(fixedChargesProvider).valueOrNull ?? const <FixedCharge>[];
    final due = charges.where((c) => !c.isPaid(month)).fold<double>(0, (s, c) => s + c.amount);

    Widget item(String title, String subtitle, IconData icon, VoidCallback onTap) => ListTile(
          leading: Icon(icon, color: AppColors.navy),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );

    return Scaffold(
      appBar: appBar('Plus', subtitle: 'Réglages et gestion'),
      body: PageBody(maxWidth: 760, children: [
        Card(
          child: Column(children: [
            item('Utilisateurs', '${users.where((u) => u.active).length} comptes actifs', Icons.people_outline,
                () => context.push('/owner/users')),
            const Divider(),
            item('Présences', 'Pointages, retards, absences et horaires', Icons.how_to_reg_outlined,
                () => context.push('/owner/attendance')),
            const Divider(),
            item('Autorisations du gérant', 'Fonctions ouvertes au gérant', Icons.lock_open_outlined,
                () => context.push('/owner/permissions')),
            const Divider(),
            item('Salaires et charges fixes', '${usd(due)} à payer ce mois', Icons.payments_outlined,
                () => context.push('/owner/charges')),
            const Divider(),
            item('Dépenses', 'Tout ce qui a été dépensé', Icons.receipt_long_outlined, () => context.push('/owner/expenses')),
            const Divider(),
            item('Commandes fournisseurs', 'Suivi des commandes envoyées', Icons.local_shipping_outlined,
                () => context.push('/owner/orders')),
            const Divider(),
            item('Taux du dollar', '1 USD = ${integer(rate)} FC', Icons.currency_exchange, () => _editRate(context, ref, rate)),
            if (!ref.watch(isDemoProvider)) ...[
              const Divider(),
              item('Mode test', 'Essayer l’application avec des données fictives', Icons.science_outlined,
                  () => ref.read(setDemoModeProvider)(true)),
            ],
          ]),
        ),
        OutlinedButton.icon(
          onPressed: ref.watch(signOutProvider),
          icon: const Icon(Icons.logout),
          label: Text(ref.watch(isDemoProvider) ? 'Quitter le mode test' : 'Se déconnecter'),
        ),
      ]),
    );
  }

  Future<void> _editRate(BuildContext context, WidgetRef ref, double current) async {
    final c = TextEditingController(text: current.toStringAsFixed(0));
    final value = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Taux du dollar'),
        content: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Francs congolais pour 1 USD', suffixText: 'FC'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, parseAmount(c.text)), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (value != null && value > 0 && context.mounted) {
      await runAction(context, () => ref.read(repositoryProvider).setUsdToCdf(value), success: 'Taux enregistré.');
    }
  }
}

// ---------------------------------------------------------------------------
// Utilisateurs
// ---------------------------------------------------------------------------

class UsersScreen extends ConsumerWidget {
  const UsersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final users = ref.watch(usersProvider);
    final names = ref.watch(shopNamesProvider);
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: appBar('Utilisateurs', actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: () => context.push('/owner/users/new'),
            icon: const Icon(Icons.person_add_alt),
            label: const Text('Ajouter'),
          ),
        ),
      ]),
      body: AsyncView(
        value: users,
        builder: (list) {
          Widget toggle(UserProfile u) {
            if (u.id == me.id) return const Tag('Vous', tone: Tone.neutral);
            // Les comptes propriétaire et super admin sont gérés par le super admin.
            if (u.realRole == Role.admin || u.realRole == Role.owner) {
              return Tag(u.active ? 'Actif' : 'Suspendu', tone: u.active ? Tone.success : Tone.danger);
            }
            return Switch(
              value: u.active,
              onChanged: (v) => runAction(
                context,
                () => ref.read(repositoryProvider).setUserActive(u.id, v),
                success: v ? 'Compte réactivé.' : 'Compte suspendu.',
              ),
            );
          }

          // Code de connexion et téléphone, pour les comptes que l'on peut gérer.
          Widget actions(UserProfile u) {
            final protected = u.realRole == Role.admin || u.realRole == Role.owner;
            if (u.id == me.id || protected || !u.active) return toggle(u);
            return Row(mainAxisSize: MainAxisSize.min, children: [
              if (!u.activated) const Tag('Jamais connecté', tone: Tone.warning),
              toggle(u),
              PopupMenuButton<String>(
                tooltip: 'Autres actions',
                onSelected: (a) => a == 'code' ? _newCode(context, ref, u) : _unlinkPhone(context, ref, u),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'code', child: Text('Nouveau code de connexion')),
                  if (u.phoneLinked) const PopupMenuItem(value: 'phone', child: Text('Retirer son téléphone de pointage')),
                ],
              ),
            ]);
          }

          Widget person(UserProfile u) => Row(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: AppColors.infoSoft,
                  child: Text(u.name.isEmpty ? '?' : u.name[0], style: const TextStyle(color: AppColors.info)),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(u.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(u.email, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                  ]),
                ),
              ]);

          return PageBody(children: [
            DataTableCard<UserProfile>(
              rows: list,
              initialSort: 0,
              searchText: (u) => '${u.name} ${u.email} ${u.phone}',
              searchHint: 'Nom, e-mail, téléphone',
              countLabel: (n) => '$n comptes',
              columns: [
                TableCol('Utilisateur', person, sortKey: (u) => u.name.toLowerCase()),
                TableCol('Rôle', (u) => Text(roleLabel(u.realRole)), sortKey: (u) => u.realRole.index),
                TableCol('Boutique', (u) => Text(names[u.homeShopId] ?? '—'), sortKey: (u) => names[u.homeShopId] ?? ''),
                TableCol('Actif', actions, sortKey: (u) => u.active ? 0 : 1),
              ],
              mobileTile: (u) => AppCard(
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      person(u),
                      const SizedBox(height: 4),
                      Text('${roleLabel(u.realRole)}${u.homeShopId == null ? '' : ' · ${names[u.homeShopId] ?? ''}'}',
                          style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                    ]),
                  ),
                  actions(u),
                ]),
              ),
            ),
            const InfoNote(text: 'Un compte suspendu ne peut plus se connecter. Ses ventes et dépenses restent dans l’historique.'),
          ]);
        },
      ),
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String text) async =>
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

Future<void> _newCode(BuildContext context, WidgetRef ref, UserProfile u) async {
  if (!await _confirm(context, 'Nouveau code pour ${u.name} ?',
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

Future<void> _unlinkPhone(BuildContext context, WidgetRef ref, UserProfile u) async {
  if (!await _confirm(context, 'Retirer le téléphone de ${u.name} ?',
      'Il ne pourra plus servir à pointer. La personne pourra en lier un autre depuis son profil.')) {
    return;
  }
  if (!context.mounted) return;
  await runAction(context, () => ref.read(repositoryProvider).unlinkPhone(u.id), success: 'Téléphone retiré.');
}

/// Affiche le code une seule fois : le serveur n'en garde qu'une empreinte.
Future<void> showActivationCode(BuildContext context,
    {required String name, required String email, required String phone, required String code}) {
  final message = 'Bonjour $name, voici votre code de première connexion à l’application La Shekinah GFS : $code\n'
      'E-mail : $email\nOuvrez l’application, touchez « Première connexion » et choisissez votre mot de passe. '
      'Le code est valable 7 jours.';
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text('Code de $name'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        SelectableText(code, style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700, letterSpacing: 8)),
        const SizedBox(height: 12),
        const Text('Valable 7 jours. Notez-le ou envoyez-le maintenant : il ne sera plus affiché.', textAlign: TextAlign.center),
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
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('J’ai transmis le code'))],
    ),
  );
}

class UserFormScreen extends ConsumerStatefulWidget {
  const UserFormScreen({super.key});

  @override
  ConsumerState<UserFormScreen> createState() => _UserFormScreenState();
}

class _UserFormScreenState extends ConsumerState<UserFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  Role role = Role.seller;
  String? shopId;
  bool busy = false;

  @override
  void dispose() {
    for (final c in [_name, _email, _phone]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final isAdmin = ref.watch(meProvider).isAdmin;
    final needsShop = shopRoles.contains(role);
    return Scaffold(
      appBar: appBar('Ajouter un utilisateur', subtitle: 'Le rôle décide de ce qu’il voit'),
      body: Form(
        key: _form,
        child: PageBody(maxWidth: 560, children: [
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Nom complet'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatoire' : null,
          ),
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'E-mail de connexion'),
            validator: (v) => (v ?? '').contains('@') ? null : 'E-mail invalide',
          ),
          TextFormField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone')),
          const SectionTitle('Rôle'),
          ChoiceRow<Role>(
            options: isAdmin ? Role.values.reversed.toList() : const [Role.seller, Role.storekeeper, Role.manager],
            selected: role,
            label: roleLabel,
            onSelected: (r) => setState(() => role = r),
          ),
          if (needsShop)
            DropdownButtonFormField<String>(
              initialValue: shopId,
              decoration: const InputDecoration(labelText: 'Boutique'),
              items: [for (final s in shops) DropdownMenuItem(value: s.id, child: Text(s.name))],
              onChanged: (v) => setState(() => shopId = v),
              validator: (v) => v == null ? 'Choisissez une boutique' : null,
            ),
          const InfoNote(text: 'Un code à 6 chiffres s’affichera ensuite. Donnez-le à la personne : elle choisira elle-même son mot de passe.'),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (!_form.currentState!.validate()) return;
                    setState(() => busy = true);
                    String? code;
                    final ok = await runAction(
                      context,
                      () async => code = await ref.read(repositoryProvider).createStaffUser(
                            name: _name.text.trim(),
                            email: _email.text.trim(),
                            phone: _phone.text.trim(),
                            role: role,
                            shopId: needsShop ? shopId : null,
                          ),
                      success: 'Compte créé.',
                    );
                    if (!context.mounted) return;
                    setState(() => busy = false);
                    if (!ok) return;
                    await showActivationCode(context,
                        name: _name.text.trim(), email: _email.text.trim(), phone: _phone.text.trim(), code: code!);
                    if (context.mounted) context.pop();
                  },
            child: const Text('Créer le compte'),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Autorisations du gérant
// ---------------------------------------------------------------------------

class PermissionsScreen extends ConsumerStatefulWidget {
  const PermissionsScreen({super.key});

  @override
  ConsumerState<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends ConsumerState<PermissionsScreen> {
  String? managerId;
  Set<String>? draft;

  @override
  Widget build(BuildContext context) {
    final managers = (ref.watch(usersProvider).valueOrNull ?? const <UserProfile>[])
        .where((u) => u.role == Role.manager && u.active)
        .toList();
    final names = ref.watch(shopNamesProvider);
    final selected = managers.where((m) => m.id == managerId).firstOrNull ?? managers.firstOrNull;
    final perms = draft ?? selected?.permissions.toSet() ?? <String>{};

    return Scaffold(
      appBar: appBar('Autorisations du gérant'),
      body: PageBody(maxWidth: 680, children: [
        const InfoNote(
          text: 'Une fonction autorisée apparaît chez le gérant. Ce qu’il y fait arrive dans Demandes '
              'et ne s’applique qu’après votre validation.',
        ),
        if (managers.isEmpty)
          const EmptyState('Aucun gérant actif. Créez d’abord un compte avec le rôle Gérant.')
        else ...[
          DropdownButtonFormField<String>(
            value: selected?.id,
            decoration: const InputDecoration(labelText: 'Gérant'),
            items: [
              for (final m in managers) DropdownMenuItem(value: m.id, child: Text('${m.name} · ${names[m.shopId] ?? ''}')),
            ],
            onChanged: (v) => setState(() {
              managerId = v;
              draft = null;
            }),
          ),
          Card(
            child: Column(children: [
              for (final p in ManagerPermission.all)
                SwitchListTile(
                  title: Text(ManagerPermission.label(p), style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(ManagerPermission.description(p)),
                  value: perms.contains(p),
                  onChanged: (v) => setState(() => draft = {...perms}..removeWhere((x) => x == p)..addAll(v ? [p] : [])),
                ),
            ]),
          ),
          FilledButton(
            onPressed: selected == null || draft == null
                ? null
                : () async {
                    final ok = await runAction(
                      context,
                      () => ref.read(repositoryProvider).setManagerPermissions(selected.id, draft!.toList()),
                      success: 'Autorisations enregistrées.',
                    );
                    if (ok && mounted) setState(() => draft = null);
                  },
            child: const Text('Enregistrer les autorisations'),
          ),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Salaires, loyers et charges fixes
// ---------------------------------------------------------------------------

class FixedChargesScreen extends ConsumerWidget {
  const FixedChargesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final charges = ref.watch(fixedChargesProvider);
    final names = ref.watch(shopNamesProvider);
    final month = monthKey(DateTime.now());
    final me = ref.watch(meProvider);

    return Scaffold(
      appBar: appBar('Salaires et charges', subtitle: 'Mois en cours : $month', actions: [
        IconButton(tooltip: 'Ajouter une charge', icon: const Icon(Icons.add), onPressed: () => _edit(context, ref, null)),
      ]),
      body: AsyncView(
        value: charges,
        builder: (list) {
          final total = list.fold<double>(0, (s, c) => s + c.amount);
          final paid = list.where((c) => c.isPaid(month)).fold<double>(0, (s, c) => s + c.amount);
          Widget group(String title, String kind) {
            final items = list.where((c) => c.kind == kind).toList();
            if (items.isEmpty) return const SizedBox.shrink();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SectionTitle(title),
              const SizedBox(height: 8),
              Card(
                child: Column(children: [
                  for (final c in items)
                    ListTile(
                      title: Text(c.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(c.shopId == null ? 'Toutes les boutiques' : (names[c.shopId] ?? '')),
                      onTap: () => _edit(context, ref, c),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(usd(c.amount), style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(width: 12),
                        c.isPaid(month)
                            ? const Tag('Payé', tone: Tone.success)
                            : TextButton(
                                onPressed: () => runAction(
                                  context,
                                  () => ref.read(repositoryProvider).payFixedCharge(c, month, me),
                                  success: '${c.label} payé : la dépense est enregistrée.',
                                ),
                                child: const Text('Payer'),
                              ),
                      ]),
                    ),
                ]),
              ),
            ]);
          }

          return PageBody(maxWidth: 860, children: [
            AppCard(
              child: Column(children: [
                ValueRow('Total du mois', usd(total), bold: true),
                ValueRow('Payé', usd(paid), valueColor: AppColors.success),
                ValueRow('À payer', usd(total - paid), valueColor: AppColors.warning),
              ]),
            ),
            group('Salaires', 'salary'),
            group('Loyers', 'rent'),
            group('Autres charges', 'other'),
            if (list.isEmpty) const EmptyState('Aucune charge fixe. Ajoutez les salaires et les loyers.'),
            const InfoNote(text: 'Payer une charge crée la dépense correspondante : elle entre dans le bénéfice réel.'),
          ]);
        },
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, FixedCharge? charge) async {
    final shops = ref.read(shopsProvider).valueOrNull ?? const <Shop>[];
    final label = TextEditingController(text: charge?.label ?? '');
    final amount = TextEditingController(text: charge == null ? '' : charge.amount.toStringAsFixed(2));
    var kind = charge?.kind ?? 'salary';
    String? shopId = charge?.shopId;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(charge == null ? 'Nouvelle charge fixe' : 'Modifier la charge'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ChoiceRow<String>(
                options: const ['salary', 'rent', 'other'],
                selected: kind,
                label: (k) => switch (k) { 'salary' => 'Salaire', 'rent' => 'Loyer', _ => 'Autre' },
                onSelected: (k) => setState(() => kind = k),
              ),
              const SizedBox(height: 12),
              TextField(controller: label, decoration: const InputDecoration(labelText: 'Libellé (ex. nom de l’employé)')),
              const SizedBox(height: 12),
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Montant mensuel', suffixText: 'USD'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                value: shopId,
                decoration: const InputDecoration(labelText: 'Boutique'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Toutes les boutiques')),
                  for (final s in shops) DropdownMenuItem<String?>(value: s.id, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() => shopId = v),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            TextButton(
              onPressed: () async {
                final value = parseAmount(amount.text);
                if (label.text.trim().isEmpty || value == null || value <= 0) return;
                final ok = await runAction(
                  ctx,
                  () => ref.read(repositoryProvider).saveFixedCharge(
                        id: charge?.id,
                        label: label.text.trim(),
                        kind: kind,
                        amount: value,
                        shopId: shopId,
                      ),
                );
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Commandes fournisseurs
// ---------------------------------------------------------------------------

class SupplierOrdersListScreen extends ConsumerWidget {
  const SupplierOrdersListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(supplierOrdersProvider);
    final names = ref.watch(shopNamesProvider);
    return Scaffold(
      appBar: appBar('Commandes fournisseurs', actions: [
        IconButton(tooltip: 'Nouvelle commande', icon: const Icon(Icons.add), onPressed: () => context.push('/owner/stock/order')),
      ]),
      body: AsyncView(
        value: orders,
        builder: (list) => PageBody(maxWidth: 860, children: [
          if (list.isEmpty) const EmptyState('Aucune commande pour l’instant.'),
          for (final o in list)
            AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(o.supplier.isEmpty ? 'Fournisseur non précisé' : o.supplier,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  Tag(o.status == 'received' ? 'Reçue' : 'En cours', tone: o.status == 'received' ? Tone.success : Tone.warning),
                ]),
                Text('${names[o.destShopId] ?? ''} · ${day(o.createdAt)}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                const SizedBox(height: 6),
                Text(o.lines.map((l) => '${l.name} × ${l.qty}').join(' · ')),
              ]),
            ),
        ]),
      ),
    );
  }
}
