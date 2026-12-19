import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/responsive.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../../core/widgets.dart';
import 'view_switcher.dart';

class Destination {
  const Destination(this.label, this.icon, this.path, {this.badge, this.section, this.desktopOnly = false});
  final String label;
  final IconData icon;
  final String path;
  final int? badge;

  /// Titre de groupe affiché au-dessus de cette entrée dans le menu latéral.
  final String? section;

  /// Entrée affichée seulement dans le menu latéral (ordinateur) ; sur téléphone,
  /// elle reste accessible depuis l'écran « Plus ».
  final bool desktopOnly;
}

List<Destination> destinationsFor(UserProfile me, {int pendingRequests = 0, int newNotices = 0}) {
  switch (me.role) {
    case Role.admin:
      return const [
        Destination('Vue d’ensemble', Icons.space_dashboard_outlined, '/admin', section: 'Administration'),
        Destination('Utilisateurs', Icons.people_outline, '/admin/users'),
        Destination('Boutiques', Icons.storefront_outlined, '/admin/shops'),
        Destination('Accès', Icons.admin_panel_settings_outlined, '/admin/access'),
      ];
    case Role.owner:
      return [
        const Destination('Accueil', Icons.dashboard_outlined, '/owner', section: 'Pilotage'),
        const Destination('Stock', Icons.inventory_2_outlined, '/owner/stock'),
        Destination('Demandes', Icons.fact_check_outlined, '/owner/requests', badge: pendingRequests),
        Destination('Réductions', Icons.sell_outlined, '/owner/notices', badge: newNotices, desktopOnly: true),
        const Destination('Dépenses', Icons.receipt_long_outlined, '/owner/expenses', desktopOnly: true),
        const Destination('Commandes', Icons.local_shipping_outlined, '/owner/orders', desktopOnly: true),
        const Destination('Boutiques', Icons.storefront_outlined, '/owner/shops', section: 'Équipe', desktopOnly: true),
        const Destination('Utilisateurs', Icons.people_outline, '/owner/users', desktopOnly: true),
        const Destination('Présences', Icons.how_to_reg_outlined, '/owner/attendance', desktopOnly: true),
        const Destination('Caisses', Icons.point_of_sale_outlined, '/owner/cash', desktopOnly: true),
        const Destination('Autorisations', Icons.lock_open_outlined, '/owner/permissions', desktopOnly: true),
        const Destination('Charges fixes', Icons.payments_outlined, '/owner/charges', desktopOnly: true),
        const Destination('Plus', Icons.menu, '/owner/more', section: 'Réglages'),
      ];
    case Role.seller:
      return const [
        Destination('Caisse', Icons.point_of_sale_outlined, '/seller', section: 'Boutique'),
        Destination('Ma caisse', Icons.account_balance_wallet_outlined, '/seller/cash'),
        Destination('Présence', Icons.how_to_reg_outlined, '/seller/attendance'),
        Destination('Menu', Icons.menu, '/seller/menu'),
      ];
    case Role.manager:
    case Role.storekeeper:
      return [
        const Destination('Stock', Icons.inventory_2_outlined, '/stock', section: 'Boutique'),
        const Destination('Entrée', Icons.move_to_inbox_outlined, '/stock/entry'),
        const Destination('Transfert', Icons.swap_horiz, '/stock/transfer'),
        const Destination('Présence', Icons.how_to_reg_outlined, '/stock/attendance'),
        if (me.can(ManagerPermission.attendance))
          const Destination('Équipe', Icons.groups_outlined, '/stock/team', desktopOnly: true),
        if (me.can(ManagerPermission.dashboard))
          const Destination('Tableau de bord', Icons.dashboard_outlined, '/stock/dashboard'),
      ];
  }
}

/// Navigation adaptée à la largeur : barre en bas sur téléphone, rail sur tablette,
/// menu latéral bleu nuit sur ordinateur.
class AdaptiveShell extends ConsumerWidget {
  const AdaptiveShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final pending = me.isOwner ? (ref.watch(pendingRequestsProvider).valueOrNull?.length ?? 0) : 0;
    final all = destinationsFor(me, pendingRequests: pending, newNotices: me.isOwner ? ref.watch(newNoticesProvider) : 0);
    final desktop = context.isDesktop;
    final destinations = desktop ? all : all.where((d) => !d.desktopOnly).toList();

    // La destination active est celle dont le chemin correspond le plus longuement.
    var selected = 0;
    var best = -1;
    for (var i = 0; i < destinations.length; i++) {
      final p = destinations[i].path;
      if ((location == p || location.startsWith('$p/')) && p.length > best) {
        best = p.length;
        selected = i;
      }
    }
    void go(int i) => context.go(destinations[i].path);

    final body = Column(children: [
      if (ref.watch(isDemoProvider)) const _DemoBanner() else if (me.isActingAs) const _ActingBanner(),
      Expanded(child: child),
    ]);

    if (context.isPhone) {
      return Scaffold(
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: selected,
          onDestinationSelected: go,
          destinations: [
            for (final d in destinations)
              NavigationDestination(
                  icon: _icon(d), selectedIcon: _icon(d, color: AppColors.accentDark), label: d.label),
          ],
        ),
      );
    }

    if (!desktop) {
      return Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: selected,
            onDestinationSelected: go,
            labelType: NavigationRailLabelType.all,
            leading: const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: BrandLogo(size: 40),
            ),
            destinations: [
              for (final d in destinations)
                NavigationRailDestination(
                    icon: _icon(d), selectedIcon: _icon(d, color: AppColors.accentDark), label: Text(d.label)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    }

    return Scaffold(
      body: Row(children: [
        _Sidebar(destinations: destinations, selected: selected, onSelect: go),
        Expanded(child: body),
      ]),
    );
  }
}

Widget _icon(Destination d, {Color? color}) {
  final i = Icon(d.icon, color: color);
  if ((d.badge ?? 0) == 0) return i;
  return Badge(label: Text('${d.badge}'), child: i);
}

// ---------------------------------------------------------------------------
// Menu latéral (ordinateur)
// ---------------------------------------------------------------------------

const _sidebarText = Color(0xFFC9D3E3);
const _sidebarMuted = Color(0xFF8A97B0);

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.destinations, required this.selected, required this.onSelect});

  final List<Destination> destinations;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    return Container(
      width: 252,
      color: AppColors.navy,
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Marque
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 22, 20, 18),
            child: Row(children: [
              BrandLogo(size: 40),
              SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('La Shekinah GFS',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                  Text('Gestion des boutiques', style: TextStyle(color: _sidebarMuted, fontSize: 11)),
                ]),
              ),
            ]),
          ),
          if (me.isAdmin) const _ViewCard(),
          Expanded(
            child: ListView(padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (var i = 0; i < destinations.length; i++) ...[
                if (destinations[i].section != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
                    child: Text(destinations[i].section!.toUpperCase(),
                        style: const TextStyle(
                            color: _sidebarMuted, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
                  ),
                _SidebarItem(destination: destinations[i], selected: i == selected, onTap: () => onSelect(i)),
              ],
            ]),
          ),
          const _ProfileCard(),
        ]),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({required this.destination, required this.selected, required this.onTap});

  final Destination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = destination;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? Colors.white.withValues(alpha: 0.10) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          hoverColor: Colors.white.withValues(alpha: 0.06),
          onTap: onTap,
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: selected ? const Border(left: BorderSide(color: AppColors.accent, width: 3)) : null,
            ),
            child: Row(children: [
              Icon(d.icon, size: 20, color: selected ? AppColors.accent : _sidebarText),
              const SizedBox(width: 12),
              Expanded(
                child: Text(d.label,
                    style: TextStyle(
                        color: selected ? Colors.white : _sidebarText,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        fontSize: 14)),
              ),
              if ((d.badge ?? 0) > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(99)),
                  child: Text('${d.badge}',
                      style: const TextStyle(color: AppColors.navy, fontSize: 11, fontWeight: FontWeight.w700)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Bloc « Vue actuelle » du super admin, en haut du menu latéral.
class _ViewCard extends ConsumerWidget {
  const _ViewCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: me.isActingAs ? AppColors.accent.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: me.isActingAs ? AppColors.accent : Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('VUE ACTUELLE',
            style: TextStyle(color: _sidebarMuted, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        const SizedBox(height: 6),
        Row(children: [
          Icon(roleIcon(me.role), size: 18, color: me.isActingAs ? AppColors.accent : Colors.white),
          const SizedBox(width: 8),
          Expanded(
            child: Text(viewLabel(me, names),
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: _SmallButton(
              label: 'Changer',
              icon: Icons.swap_horiz,
              onTap: () => showViewSwitcher(context, ref),
            ),
          ),
          if (me.isActingAs) ...[
            const SizedBox(width: 6),
            Expanded(
              child: _SmallButton(
                label: 'Admin',
                icon: Icons.arrow_back,
                filled: true,
                onTap: () => switchView(context, ref, Role.admin),
              ),
            ),
          ],
        ]),
      ]),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.label, required this.icon, required this.onTap, this.filled = false});

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? AppColors.accent : Colors.white.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(
          height: 32,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 16, color: filled ? AppColors.navy : Colors.white),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    color: filled ? AppColors.navy : Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

class _ProfileCard extends ConsumerWidget {
  const _ProfileCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        CircleAvatar(
          radius: 17,
          backgroundColor: AppColors.navySoft,
          child: Text(me.name.isEmpty ? '?' : me.name[0].toUpperCase(),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(me.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
            Text(roleLabel(me.realRole), style: const TextStyle(color: _sidebarMuted, fontSize: 11)),
          ]),
        ),
        IconButton(
          tooltip: ref.watch(isDemoProvider) ? 'Quitter le mode test' : 'Se déconnecter',
          onPressed: ref.watch(signOutProvider),
          icon: const Icon(Icons.logout, size: 18, color: _sidebarText),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Bandeau du mode test
// ---------------------------------------------------------------------------

/// Toujours visible : on ne doit pas confondre les données fictives et les vraies.
class _DemoBanner extends ConsumerWidget {
  const _DemoBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = viewLabel(ref.watch(meProvider), ref.watch(shopNamesProvider));
    final phone = context.isPhone;
    return Material(
      color: AppColors.info,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 24, vertical: 6),
          child: Row(children: [
            const Icon(Icons.science_outlined, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                phone ? 'Mode test · $view' : 'Mode test : données fictives, rien n’est enregistré · $view',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
              onPressed: () => showViewSwitcher(context, ref),
              child: Text(phone ? 'Rôle' : 'Changer de rôle'),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: AppColors.info,
                backgroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => ref.read(setDemoModeProvider)(false),
              child: const Text('Quitter'),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bandeau « Vous agissez comme… »
// ---------------------------------------------------------------------------

class _ActingBanner extends ConsumerWidget {
  const _ActingBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    final phone = context.isPhone;
    return Material(
      color: AppColors.accent,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 24, vertical: 6),
          child: Row(children: [
            const Icon(Icons.visibility_outlined, color: AppColors.navy, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Vous agissez comme ${viewLabel(me, names)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.navy, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: AppColors.navy, visualDensity: VisualDensity.compact),
              onPressed: () => showViewSwitcher(context, ref),
              child: const Text('Changer'),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: AppColors.navy,
                backgroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => switchView(context, ref, Role.admin),
              icon: const Icon(Icons.arrow_back, size: 16),
              label: Text(phone ? 'Admin' : 'Retour à l’administration'),
            ),
          ]),
        ),
      ),
    );
  }
}
