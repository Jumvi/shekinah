import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

String _icon(Role r) => switch (r) {
      Role.admin => 'Gérer les comptes et les accès',
      Role.owner => 'Tableau de bord, stock, demandes',
      Role.manager => 'Stock de la boutique + fonctions ouvertes',
      Role.storekeeper => 'Entrées, transferts, pièces abîmées',
      Role.seller => 'Caisse, ventes, retours',
    };

IconData roleIcon(Role r) => switch (r) {
      Role.admin => Icons.admin_panel_settings_outlined,
      Role.owner => Icons.workspace_premium_outlined,
      Role.manager => Icons.manage_accounts_outlined,
      Role.storekeeper => Icons.inventory_outlined,
      Role.seller => Icons.point_of_sale_outlined,
    };

/// Libellé de la vue en cours : « Vendeur · Kolwezi Centre ».
String viewLabel(UserProfile me, Map<String, String> shopNames) {
  final shop = me.shopId == null ? null : shopNames[me.shopId];
  return shop == null ? roleLabel(me.role) : '${roleLabel(me.role)} · $shop';
}

/// Super admin : passer dans la vue d'un rôle (et d'une boutique) pour y agir.
Future<void> switchView(BuildContext context, WidgetRef ref, Role role, {String? shopId}) async {
  final me = ref.read(meProvider);
  await runAction(context, () => ref.read(repositoryProvider).setView(me.id, role, shopId));
}

/// Dialogue « Voir l'application comme… ».
Future<void> showViewSwitcher(BuildContext context, WidgetRef ref, {Role? initialRole}) async {
  final result = await showDialog<(Role, String?)>(
    context: context,
    builder: (_) => _ViewSwitcherDialog(initialRole: initialRole),
  );
  if (result != null && context.mounted) await switchView(context, ref, result.$1, shopId: result.$2);
}

class _ViewSwitcherDialog extends ConsumerStatefulWidget {
  const _ViewSwitcherDialog({this.initialRole});
  final Role? initialRole;

  @override
  ConsumerState<_ViewSwitcherDialog> createState() => _ViewSwitcherDialogState();
}

class _ViewSwitcherDialogState extends ConsumerState<_ViewSwitcherDialog> {
  late Role role;
  String? shopId;

  @override
  void initState() {
    super.initState();
    final me = ref.read(meProvider);
    role = widget.initialRole ?? me.role;
    shopId = me.shopId;
  }

  @override
  Widget build(BuildContext context) {
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final needsShop = shopRoles.contains(role);
    if (needsShop && shopId == null && shops.isNotEmpty) shopId = shops.first.id;
    final ready = !needsShop || shopId != null;

    return AlertDialog(
      title: const Text('Voir l’application comme…'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final r in Role.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: r == role ? AppColors.accentSoft : Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: r == role ? AppColors.accentDark : AppColors.line),
                  ),
                  child: ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    leading: Icon(roleIcon(r), color: r == role ? AppColors.accentDark : AppColors.navy),
                    title: Text(roleLabel(r), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(_icon(r), style: const TextStyle(fontSize: 12)),
                    onTap: () => setState(() => role = r),
                  ),
                ),
              ),
            if (needsShop) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: shopId,
                decoration: const InputDecoration(labelText: 'Boutique'),
                items: [for (final s in shops) DropdownMenuItem(value: s.id, child: Text(s.name))],
                onChanged: (v) => setState(() => shopId = v),
              ),
            ],
            const SizedBox(height: 12),
            if (ref.watch(isDemoProvider))
              const InfoNote(text: 'Mode test : essayez tout, rien n’est enregistré.')
            else
              const InfoNote(
                text: 'Dans cette vue, vous agissez réellement : ventes, entrées de stock et validations '
                    'sont enregistrées à votre nom.',
                tone: Tone.warning,
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: ready ? () => Navigator.pop(context, (role, needsShop ? shopId : null)) : null,
          child: const Text('Ouvrir cette vue'),
        ),
      ],
    );
  }
}
