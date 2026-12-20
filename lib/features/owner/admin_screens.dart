import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/data_table_card.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import 'shops_screen.dart';
import 'staff_dialogs.dart';
import '../../core/area.dart';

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
            item('Boutiques', 'Ajouter ou renommer une boutique', Icons.storefront_outlined,
                () => context.push('/owner/shops')),
            const Divider(),
            item('Utilisateurs', '${users.where((u) => u.active).length} comptes actifs', Icons.people_outline,
                () => context.push('/owner/users')),
            const Divider(),
            item('Présences', 'Pointages, retards, absences et horaires', Icons.how_to_reg_outlined,
                () => context.push('/owner/attendance')),
            const Divider(),
            item('Caisses', 'Ouvertures, fermetures, écarts et réouverture', Icons.point_of_sale_outlined,
                () => context.push('/owner/cash')),
            const Divider(),
            item('Autorisations du gérant', 'Fonctions ouvertes au gérant', Icons.lock_open_outlined,
                () => context.push('/owner/permissions')),
            const Divider(),
            item('Salaires et charges fixes', '${money(due)} à payer ce mois', Icons.payments_outlined,
                () => context.push('/owner/charges')),
            const Divider(),
            item('Dépenses', 'Tout ce qui a été dépensé', Icons.receipt_long_outlined, () => context.push('/owner/expenses')),
            const Divider(),
            item('Commandes fournisseurs', 'Suivi des commandes envoyées', Icons.local_shipping_outlined,
                () => context.push('/owner/orders')),
            const Divider(),
            item('Dettes clients', 'Ce que les clients doivent encore', Icons.account_balance_wallet_outlined,
                () => context.push('/owner/debts')),
            const Divider(),
            item('Réductions, corrections et remboursements', 'Ce que l’équipe a fait sans attendre votre accord',
                Icons.sell_outlined, () => context.push('/owner/notices')),
            const Divider(),
            item('Taux du dollar', '1 USD = ${integer(rate)} FC', Icons.currency_exchange, () => editUsdRate(context, ref)),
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
}

/// Taux du dollar : le propriétaire, ou un gérant autorisé.
Future<void> editUsdRate(BuildContext context, WidgetRef ref) async {
  final current = ref.read(usdToCdfProvider);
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
            onPressed: () => context.push('${areaOf(context)}/users/new'),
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
            // Les comptes propriétaire et super admin sont gérés par le super admin ; un gérant ne gère que son équipe.
            if (u.realRole == Role.admin || u.realRole == Role.owner || (!me.isOwner && !me.isAdmin && u.realRole == Role.manager)) {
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
            final protected =
                u.realRole == Role.admin || u.realRole == Role.owner || (!me.isOwner && !me.isAdmin && u.realRole == Role.manager);
            if (u.id == me.id || protected || !u.active) return toggle(u);
            return Row(mainAxisSize: MainAxisSize.min, children: [
              if (!u.activated) const Tag('Jamais connecté', tone: Tone.warning),
              toggle(u),
              PopupMenuButton<String>(
                tooltip: 'Autres actions',
                onSelected: (a) => switch (a) {
                  'code' => renewActivationCode(context, ref, u),
                  'email' => fixStaffEmail(context, ref, u),
                  'shops' => showManagerShops(context, ref, u),
                  _ => _unlinkPhone(context, ref, u),
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'code', child: Text('Nouveau code de connexion')),
                  if (!u.activated) const PopupMenuItem(value: 'email', child: Text('Corriger l’e-mail')),
                  if (me.isOwner || me.isAdmin)
                    PopupMenuItem(
                        value: 'shops',
                        child: Text(u.realRole == Role.manager ? 'Boutiques du gérant' : 'Changer de boutique')),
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
                TableCol('Boutique', (u) => Text(shopsLabel(u, names)), sortKey: (u) => names[u.homeShopId] ?? ''),
                TableCol('Actif', actions, sortKey: (u) => u.active ? 0 : 1),
              ],
              mobileTile: (u) => AppCard(
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      person(u),
                      const SizedBox(height: 4),
                      Text('${roleLabel(u.realRole)}${u.homeShopId == null ? '' : ' · ${shopsLabel(u, names)}'}',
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

Future<void> _unlinkPhone(BuildContext context, WidgetRef ref, UserProfile u) async {
  if (!await confirmAction(context, 'Retirer le téléphone de ${u.name} ?',
      'Il ne pourra plus servir à pointer. La personne pourra en lier un autre depuis son profil.')) {
    return;
  }
  if (!context.mounted) return;
  await runAction(context, () => ref.read(repositoryProvider).unlinkPhone(u.id), success: 'Téléphone retiré.');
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

  /// Pour un gérant, qui peut avoir plusieurs boutiques.
  List<String> shopIds = const [];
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
    final me = ref.watch(meProvider);
    final isAdmin = me.isAdmin;
    // Un gérant autorisé ajoute des vendeurs et des magasiniers à sa boutique, rien d'autre.
    final manager = me.role == Role.manager && !isAdmin;
    if (manager) shopId = me.shopId;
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
            options: isAdmin
                ? Role.values.reversed.toList()
                : manager
                    ? const [Role.seller, Role.storekeeper]
                    : const [Role.seller, Role.storekeeper, Role.manager],
            selected: role,
            label: roleLabel,
            onSelected: (r) => setState(() => role = r),
          ),
          if (manager)
            InfoNote(text: 'Boutique : ${ref.watch(shopNamesProvider)[me.shopId] ?? ''}.')
          else if (needsShop) ...[
            if (role == Role.manager) ...[
              const SectionTitle('Boutiques'),
              ShopsPicker(selected: shopIds, onChanged: (v) => setState(() => shopIds = v)),
            ] else DropdownButtonFormField<String>(
              // Une boutique créée d'ici est choisie dès qu'elle arrive dans la liste.
              key: ValueKey(shops.any((s) => s.id == shopId) ? shopId : null),
              initialValue: shops.any((s) => s.id == shopId) ? shopId : null,
              decoration: const InputDecoration(labelText: 'Boutique'),
              items: [for (final s in shops) DropdownMenuItem(value: s.id, child: Text(s.name))],
              onChanged: (v) => setState(() => shopId = v),
              validator: (v) => v == null ? 'Choisissez une boutique' : null,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  final id = await showShopDialog(context);
                  if (id == null || !mounted) return;
                  setState(() {
                    shopId = id;
                    if (role == Role.manager) shopIds = [...shopIds, id];
                  });
                },
                icon: const Icon(Icons.add_business_outlined),
                label: Text(shops.isEmpty ? 'Créer la première boutique' : 'Nouvelle boutique'),
              ),
            ),
          ],
          const InfoNote(text: 'Un code à 6 chiffres s’affichera ensuite. Donnez-le à la personne : elle choisira elle-même son mot de passe.'),
          FilledButton(
            onPressed: busy || (role == Role.manager && shopIds.isEmpty)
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
                            shopIds: role == Role.manager ? shopIds : [if (needsShop && shopId != null) shopId!],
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
          text: 'Cochez ce que le gérant peut faire en votre absence. Tout s’applique à sa boutique ouverte, '
              'sans attendre votre validation, sauf le taux du dollar qui vaut pour toutes. '
              'Les autorisations, les boutiques et les comptes gérant restent à vous.',
        ),
        if (managers.isEmpty)
          const EmptyState('Aucun gérant actif. Créez d’abord un compte avec le rôle Gérant.')
        else ...[
          DropdownButtonFormField<String>(
            value: selected?.id,
            decoration: const InputDecoration(labelText: 'Gérant'),
            items: [
              for (final m in managers) DropdownMenuItem(value: m.id, child: Text('${m.name} · ${shopsLabel(m, names)}')),
            ],
            onChanged: (v) => setState(() {
              managerId = v;
              draft = null;
            }),
          ),
          Wrap(spacing: 8, children: [
            TextButton(
              onPressed: () => setState(() => draft = ManagerPermission.all.toSet()),
              child: const Text('Tout autoriser'),
            ),
            TextButton(onPressed: () => setState(() => draft = <String>{}), child: const Text('Tout retirer')),
            Text('${perms.length} sur ${ManagerPermission.all.length}', style: const TextStyle(color: AppColors.muted)),
          ]),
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
        // Créer ou changer une charge reste au propriétaire ; le gérant autorisé la marque payée.
        if (me.isOwner)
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
                      onTap: me.isOwner ? () => _edit(context, ref, c) : null,
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(money(c.amount), style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(width: 12),
                        c.isPaid(month)
                            ? const Tag('Payé', tone: Tone.success)
                            : !me.isOwner && c.shopId != me.shopId
                                ? const Tag('À payer', tone: Tone.warning)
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
                ValueRow('Total du mois', money(total), bold: true),
                ValueRow('Payé', money(paid), valueColor: AppColors.success),
                ValueRow('À payer', money(total - paid), valueColor: AppColors.warning),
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
