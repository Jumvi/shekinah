import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/data_table_card.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../owner/staff_dialogs.dart';
import '../shell/view_switcher.dart';
import '../../core/currency.dart';

Tone roleTone(Role r) => switch (r) {
      Role.admin => Tone.danger,
      Role.owner => Tone.warning,
      Role.manager => Tone.info,
      Role.storekeeper => Tone.neutral,
      Role.seller => Tone.success,
    };

// ---------------------------------------------------------------------------
// Vue d'ensemble
// ---------------------------------------------------------------------------

class AdminHomeScreen extends ConsumerWidget {
  const AdminHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final users = ref.watch(usersProvider);
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final me = ref.watch(meProvider);

    return Scaffold(
      appBar: appBar('Administration', subtitle: 'Bonjour ${me.name} · comptes, accès et vues', actions: [
        const CurrencyToggle(),
        if (!ref.watch(isDemoProvider))
          IconButton(
            tooltip: 'Mode test : données fictives',
            icon: const Icon(Icons.science_outlined),
            onPressed: () => ref.read(setDemoModeProvider)(true),
          ),
      ]),
      body: AsyncView(
        value: users,
        builder: (list) {
          final active = list.where((u) => u.active).length;
          final byRole = {for (final r in Role.values) r: list.where((u) => u.realRole == r).length};
          final managersWithoutPerms =
              list.where((u) => u.realRole == Role.manager && u.permissions.isEmpty && u.active).length;

          final kpis = AdaptiveGrid(minItemWidth: 190, children: [
            KpiCard(
              label: 'Comptes',
              value: '${list.length}',
              caption: '$active actifs',
              icon: Icons.people_outline,
              onTap: () => context.go('/admin/users'),
            ),
            KpiCard(
              label: 'Suspendus',
              value: '${list.length - active}',
              caption: list.length - active == 0 ? 'Aucun compte bloqué' : 'Ne peuvent plus se connecter',
              captionTone: list.length - active == 0 ? Tone.success : Tone.warning,
              icon: Icons.block,
              tone: Tone.danger,
            ),
            KpiCard(
              label: 'Boutiques',
              value: '${shops.length}',
              caption: shops.map((s) => s.name).join(' · '),
              icon: Icons.storefront_outlined,
              tone: Tone.warning,
            ),
            KpiCard(
              label: 'Gérants sans accès',
              value: '$managersWithoutPerms',
              caption: 'Fonctions à ouvrir',
              icon: Icons.lock_outline,
              tone: Tone.success,
              onTap: () => context.go('/admin/access'),
            ),
          ]);

          final rolesCard = AppCard(
            padding: const EdgeInsets.all(18),
            child: BarList(
              color: AppColors.navy,
              items: [
                for (final r in Role.values)
                  (label: roleLabel(r), value: byRole[r]!.toDouble(), display: '${byRole[r]}'),
              ],
            ),
          );

          final views = AppCard(
            padding: const EdgeInsets.all(8),
            child: Column(children: [
              for (final r in Role.values.where((r) => r != Role.admin)) ...[
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: toneSoft(roleTone(r)),
                    child: Icon(roleIcon(r), color: toneColor(roleTone(r)), size: 20),
                  ),
                  title: Text('Voir comme ${roleLabel(r).toLowerCase()}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(shopRoles.contains(r) ? 'Choisir la boutique' : 'Toutes les boutiques'),
                  trailing: const Icon(Icons.arrow_forward),
                  onTap: () => shopRoles.contains(r)
                      ? showViewSwitcher(context, ref, initialRole: r)
                      : switchView(context, ref, r),
                ),
                if (r != Role.values.last) const Divider(indent: 72),
              ],
            ]),
          );

          final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SectionTitle('Comptes par rôle'),
            const SizedBox(height: 8),
            rolesCard,
          ]);
          final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SectionTitle('Basculer de vue'),
            const SizedBox(height: 8),
            views,
            const SizedBox(height: 16),
            const SectionTitle('Catalogue'),
            const SizedBox(height: 8),
            AppCard(
              padding: const EdgeInsets.all(8),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppColors.accentSoft,
                  child: Icon(Icons.auto_awesome_motion_outlined, color: AppColors.accentDark, size: 20),
                ),
                title: const Text('Catalogue de départ', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Importer les pièces classées par engin, marque et catégorie'),
                trailing: const Icon(Icons.arrow_forward),
                onTap: () => context.go('/admin/starter-catalog'),
              ),
            ),
          ]);

          return PageBody(children: [
            kpis,
            if (context.isDesktop)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: left),
                const SizedBox(width: 16),
                Expanded(child: right),
              ])
            else ...[
              right,
              left,
            ],
          ]);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Utilisateurs
// ---------------------------------------------------------------------------

class AdminUsersScreen extends ConsumerStatefulWidget {
  const AdminUsersScreen({super.key});

  @override
  ConsumerState<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends ConsumerState<AdminUsersScreen> {
  Role? role;
  String? shopId;

  @override
  Widget build(BuildContext context) {
    final users = ref.watch(usersProvider);
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final names = ref.watch(shopNamesProvider);
    final me = ref.watch(meProvider);

    return Scaffold(
      appBar: appBar('Utilisateurs', subtitle: 'Tous les comptes, tous les rôles', actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: () => context.push('/admin/users/new'),
            icon: const Icon(Icons.person_add_alt),
            label: const Text('Ajouter'),
          ),
        ),
      ]),
      body: AsyncView(
        value: users,
        builder: (all) {
          final list = all.where((u) {
            if (role != null && u.realRole != role) return false;
            if (shopId != null && !u.shopIds.contains(shopId)) return false;
            return true;
          }).toList();
          return PageBody(children: [
            DataTableCard<UserProfile>(
              rows: list,
              initialSort: 0,
              searchText: (u) => '${u.name} ${u.email} ${u.phone}',
              searchHint: 'Nom, e-mail, téléphone',
              countLabel: (n) => '$n comptes',
              emptyText: 'Aucun compte ne correspond.',
              filters: [
                _Dropdown<Role>(
                  label: 'Rôle',
                  value: role,
                  items: {for (final r in Role.values) r: roleLabel(r)},
                  onChanged: (v) => setState(() => role = v),
                ),
                _Dropdown<String>(
                  label: 'Boutique',
                  value: shopId,
                  items: {for (final s in shops) s.id: s.name},
                  onChanged: (v) => setState(() => shopId = v),
                ),
              ],
              columns: [
                TableCol('Utilisateur', (u) => _UserCell(user: u), sortKey: (u) => u.name.toLowerCase()),
                TableCol('Rôle', (u) => Tag(roleLabel(u.realRole), tone: roleTone(u.realRole)),
                    sortKey: (u) => u.realRole.index),
                TableCol('Boutique', (u) => Text(shopsLabel(u, names)),
                    sortKey: (u) => names[u.homeShopId] ?? ''),
                TableCol('Téléphone', (u) => Text(u.phone.isEmpty ? '—' : u.phone)),
                TableCol('Statut', (u) => _StatusTag(active: u.active), sortKey: (u) => u.active ? 0 : 1),
                TableCol('', (u) => _UserActions(user: u, isMe: u.id == me.id)),
              ],
              mobileTile: (u) => AppCard(
                child: Row(children: [
                  Expanded(child: _UserCell(user: u)),
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Tag(roleLabel(u.realRole), tone: roleTone(u.realRole)),
                    const SizedBox(height: 4),
                    _StatusTag(active: u.active),
                  ]),
                  _UserActions(user: u, isMe: u.id == me.id),
                ]),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

class _UserCell extends ConsumerWidget {
  const _UserCell({required this.user});
  final UserProfile user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tone = roleTone(user.realRole);
    final names = ref.watch(shopNamesProvider);
    final shop = user.shopIds.isEmpty ? null : shopsLabel(user, names);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      CircleAvatar(
        radius: 17,
        backgroundColor: toneSoft(tone) == Colors.white ? AppColors.background : toneSoft(tone),
        child: Text(user.name.isEmpty ? '?' : user.name[0].toUpperCase(),
            style: TextStyle(color: toneColor(tone), fontWeight: FontWeight.w700)),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(user.name, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(
            context.isPhone && shop != null ? '${user.email} · $shop' : user.email,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ]),
      ),
    ]);
  }
}

class _StatusTag extends StatelessWidget {
  const _StatusTag({required this.active});
  final bool active;

  @override
  Widget build(BuildContext context) =>
      active ? const Tag('Actif', tone: Tone.success) : const Tag('Suspendu', tone: Tone.danger);
}

class _UserActions extends ConsumerWidget {
  const _UserActions({required this.user, required this.isMe});
  final UserProfile user;
  final bool isMe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isMe) return const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Tag('Vous', tone: Tone.neutral));
    final repo = ref.read(repositoryProvider);
    return PopupMenuButton<String>(
      tooltip: 'Actions',
      icon: const Icon(Icons.more_horiz),
      onSelected: (a) async {
        switch (a) {
          case 'role':
            await showDialog<void>(context: context, builder: (_) => _RoleDialog(user: user));
          case 'code':
            await renewActivationCode(context, ref, user);
          case 'email':
            await fixStaffEmail(context, ref, user);
          case 'shops':
            await showManagerShops(context, ref, user);
          case 'access':
            context.go('/admin/access');
          case 'toggle':
            await runAction(context, () => repo.setUserActive(user.id, !user.active),
                success: user.active ? 'Compte suspendu.' : 'Compte réactivé.');
          case 'delete':
            if (await _confirmDelete(context, user) && context.mounted) {
              await runAction(context, () => repo.deleteUser(user.id), success: 'Compte supprimé.');
            }
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
            value: 'role', child: ListTile(leading: Icon(Icons.badge_outlined), title: Text('Changer le rôle'))),
        if (user.active)
          const PopupMenuItem(
              value: 'code', child: ListTile(leading: Icon(Icons.pin_outlined), title: Text('Nouveau code de connexion'))),
        if (!user.activated)
          const PopupMenuItem(
              value: 'email', child: ListTile(leading: Icon(Icons.alternate_email), title: Text('Corriger l’e-mail'))),
        if (shopRoles.contains(user.realRole))
          PopupMenuItem(
              value: 'shops',
              child: ListTile(
                  leading: const Icon(Icons.storefront_outlined),
                  title: Text(user.realRole == Role.manager ? 'Boutiques du gérant' : 'Changer de boutique'))),
        if (user.realRole == Role.manager)
          const PopupMenuItem(
              value: 'access', child: ListTile(leading: Icon(Icons.lock_open_outlined), title: Text('Autorisations'))),
        PopupMenuItem(
          value: 'toggle',
          child: ListTile(
            leading: Icon(user.active ? Icons.block : Icons.check_circle_outline,
                color: user.active ? AppColors.danger : AppColors.success),
            title: Text(user.active ? 'Suspendre' : 'Réactiver'),
          ),
        ),
        const PopupMenuItem(
          value: 'delete',
          child: ListTile(
            leading: Icon(Icons.delete_outline, color: AppColors.danger),
            title: Text('Supprimer', style: TextStyle(color: AppColors.danger)),
          ),
        ),
      ],
    );
  }
}

Future<bool> _confirmDelete(BuildContext context, UserProfile user) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer le compte de ${user.name} ?'),
        content: Text('${user.email}\n\n'
            'La suppression est définitive : la personne ne pourra plus se connecter ni pointer. '
            'Ses ventes, dépenses et présences déjà enregistrées sont conservées.\n\n'
            'Pour une absence ou un doute, choisissez plutôt « Suspendre ».'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer définitivement'),
          ),
        ],
      ),
    ) ??
    false;

class _RoleDialog extends ConsumerStatefulWidget {
  const _RoleDialog({required this.user});
  final UserProfile user;

  @override
  ConsumerState<_RoleDialog> createState() => _RoleDialogState();
}

class _RoleDialogState extends ConsumerState<_RoleDialog> {
  late Role role = widget.user.realRole;
  late List<String> shopIds = widget.user.shopIds;
  bool busy = false;

  @override
  Widget build(BuildContext context) {
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final needsShop = shopRoles.contains(role);
    return AlertDialog(
      title: Text('Rôle de ${widget.user.name}'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ChoiceRow<Role>(
            options: Role.values,
            selected: role,
            label: roleLabel,
            onSelected: (r) => setState(() => role = r),
          ),
          if (needsShop) ...[
            const SizedBox(height: 16),
            if (role == Role.manager)
              ShopsPicker(selected: shopIds, onChanged: (v) => setState(() => shopIds = v))
            else DropdownButtonFormField<String>(
              initialValue: shops.any((s) => s.id == shopIds.firstOrNull) ? shopIds.first : null,
              decoration: const InputDecoration(labelText: 'Boutique'),
              items: [for (final s in shops) DropdownMenuItem(value: s.id, child: Text(s.name))],
              onChanged: (v) => setState(() => shopIds = [if (v != null) v]),
            ),
          ],
          if (role == Role.admin) ...[
            const SizedBox(height: 12),
            const InfoNote(text: 'Un super admin gère tous les comptes et peut agir dans tous les rôles.', tone: Tone.warning),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: busy || (needsShop && shopIds.isEmpty)
              ? null
              : () async {
                  setState(() => busy = true);
                  final ok = await runAction(
                    context,
                    () => ref.read(repositoryProvider).setUserRole(
                        widget.user.id, role, needsShop ? (role == Role.manager ? shopIds : [shopIds.first]) : const []),
                    success: 'Rôle mis à jour.',
                  );
                  if (!context.mounted) return;
                  if (ok) {
                    Navigator.pop(context);
                  } else {
                    setState(() => busy = false);
                  }
                },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({required this.label, required this.value, required this.items, required this.onChanged});

  final String label;
  final T? value;
  final Map<T, String> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: context.isPhone ? double.infinity : 200,
      child: DropdownButtonFormField<T?>(
        initialValue: value,
        isExpanded: true,
        isDense: true,
        decoration: InputDecoration(labelText: label),
        items: [
          DropdownMenuItem<T?>(value: null, child: Text(label == 'Rôle' ? 'Tous' : 'Toutes')),
          for (final e in items.entries) DropdownMenuItem<T?>(value: e.key, child: Text(e.value)),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Accès
// ---------------------------------------------------------------------------

class AdminAccessScreen extends ConsumerWidget {
  const AdminAccessScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final users = ref.watch(usersProvider);
    final names = ref.watch(shopNamesProvider);
    final repo = ref.read(repositoryProvider);

    Future<void> toggle(UserProfile u, String p, bool on) => runAction(
          context,
          () => repo.setManagerPermissions(u.id, on ? [...u.permissions, p] : u.permissions.where((x) => x != p).toList()),
        );

    return Scaffold(
      appBar: appBar('Accès', subtitle: 'Ce que chaque rôle peut faire'),
      body: AsyncView(
        value: users,
        builder: (all) {
          final managers = all.where((u) => u.realRole == Role.manager).toList();
          return PageBody(children: [
            const SectionTitle('Fonctions ouvertes aux gérants'),
            if (managers.isEmpty)
              const AppCard(child: EmptyState('Aucun gérant pour le moment.'))
            else
              DataTableCard<UserProfile>(
                rows: managers,
                initialSort: 0,
                countLabel: (n) => '$n gérants',
                columns: [
                  TableCol('Gérant', (u) => _UserCell(user: u), sortKey: (u) => u.name.toLowerCase()),
                  TableCol('Boutique', (u) => Text(shopsLabel(u, names)),
                      sortKey: (u) => names[u.homeShopId] ?? ''),
                  for (final p in ManagerPermission.all)
                    TableCol(
                      ManagerPermission.label(p),
                      (u) => Tooltip(
                        message: ManagerPermission.description(p),
                        child: Checkbox(
                          value: u.permissions.contains(p),
                          activeColor: AppColors.accentDark,
                          onChanged: (v) => toggle(u, p, v ?? false),
                        ),
                      ),
                    ),
                ],
                mobileTile: (u) => AppCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _UserCell(user: u),
                    const SizedBox(height: 8),
                    for (final p in ManagerPermission.all)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        activeColor: AppColors.accentDark,
                        value: u.permissions.contains(p),
                        title: Text(ManagerPermission.label(p)),
                        subtitle: Text(ManagerPermission.description(p)),
                        onChanged: (v) => toggle(u, p, v ?? false),
                      ),
                  ]),
                ),
              ),
            const SectionTitle('Ce que voit chaque rôle'),
            AdaptiveGrid(minItemWidth: 220, maxColumns: 5, children: [
              for (final r in Role.values) _RoleCard(role: r),
            ]),
          ]);
        },
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({required this.role});
  final Role role;

  static List<String> _abilities(Role r) => switch (r) {
        Role.admin => ['Tous les comptes', 'Rôles et accès', 'Agir dans chaque rôle'],
        Role.owner => ['Tableau de bord', 'Stock et prix', 'Valider les demandes', 'Équipe et charges'],
        Role.manager => ['Stock de sa boutique', 'Entrées et transferts', 'Fonctions ouvertes'],
        Role.storekeeper => ['Stock de sa boutique', 'Entrées et transferts', 'Pièces abîmées'],
        Role.seller => ['Caisse et ventes', 'Retours et échanges', 'Fermeture de caisse'],
      };

  @override
  Widget build(BuildContext context) {
    final tone = roleTone(role);
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(roleIcon(role), color: toneColor(tone), size: 20),
          const SizedBox(width: 8),
          Text(roleLabel(role), style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 10),
        for (final a in _abilities(role))
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              const Icon(Icons.check, size: 14, color: AppColors.success),
              const SizedBox(width: 6),
              Expanded(child: Text(a, style: const TextStyle(fontSize: 13, color: AppColors.muted))),
            ]),
          ),
      ]),
    );
  }
}
