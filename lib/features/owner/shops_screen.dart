import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../../core/drc_places.dart';
import '../attendance/attendance_settings_screen.dart';
import 'place_fields.dart';
import 'shop_location_screen.dart';

/// Propriétaire et super admin : créer et renommer les boutiques.
class ShopsScreen extends ConsumerWidget {
  const ShopsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Les horaires sont écrits dans settings/attendance : le propriétaire seul (firestore.rules).
    final owner = ref.watch(meProvider).isOwner;
    final settings = ref.watch(attendanceSettingsProvider).valueOrNull ?? const AttendanceSettings();
    return Scaffold(
      appBar: appBar('Boutiques', actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: () async {
              final id = await showShopDialog(context);
              if (id == null || !context.mounted) return;
              // Une nouvelle boutique se place tout de suite sur la carte.
              final shop = (ref.read(shopsProvider).valueOrNull ?? const <Shop>[]).where((s) => s.id == id).firstOrNull;
              if (shop == null) return;
              await openShopLocation(context, shop);
              // Puis l'heure d'ouverture et de fermeture, préremplie avec l'horaire général.
              if (owner && context.mounted) await editShopSchedule(context, ref, shop);
            },
            icon: const Icon(Icons.add_business_outlined),
            label: const Text('Ajouter'),
          ),
        ),
      ]),
      body: AsyncView(
        value: ref.watch(shopsProvider),
        builder: (shops) => PageBody(maxWidth: 760, children: [
          if (shops.isEmpty)
            const EmptyState('Aucune boutique. Ajoutez la première : il en faut une pour créer un vendeur, un magasinier ou un gérant.')
          else
            Card(
              child: Column(children: [
                for (final s in shops) ...[
                  if (s != shops.first) const Divider(),
                  ListTile(
                    leading: const Icon(Icons.storefront_outlined, color: AppColors.navy),
                    title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      [
                        s.address.isEmpty ? 'Adresse non renseignée' : s.address,
                        s.hasLocation ? 'sur la carte' : 'pas encore placée sur la carte',
                      ].join(' · ') +
                          '\n${shopHoursText(settings.scheduleFor(s.id))}',
                    ),
                    isThreeLine: true,
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (owner)
                        IconButton(
                          tooltip: 'Horaires et caisse',
                          icon: const Icon(Icons.schedule, color: AppColors.navy),
                          onPressed: () => editShopSchedule(context, ref, s),
                        ),
                      IconButton(
                        tooltip: 'Adresse et emplacement',
                        icon: Icon(Icons.map_outlined, color: s.hasLocation ? AppColors.navy : AppColors.warning),
                        onPressed: () => openShopLocation(context, s),
                      ),
                      const Icon(Icons.edit_outlined),
                    ]),
                    onTap: () => showShopDialog(context, shop: s),
                  ),
                ],
              ]),
            ),
          const InfoNote(
            text: 'Carte : adresse et emplacement ; le pointage n’est accepté que dans le rayon autour de ce point. '
                'Horloge : heure d’ouverture et de fermeture de la boutique, et heures où la caisse peut être ouverte. '
                'La tablette de pointage se règle dans Présences.',
          ),
        ]),
      ),
    );
  }
}

/// Crée une boutique, ou modifie [shop]. Rend son identifiant, ou null si l'on annule.
Future<String?> showShopDialog(BuildContext context, {Shop? shop}) =>
    showDialog<String>(context: context, builder: (_) => _ShopDialog(shop));

class _ShopDialog extends ConsumerStatefulWidget {
  const _ShopDialog(this.shop);
  final Shop? shop;

  @override
  ConsumerState<_ShopDialog> createState() => _ShopDialogState();
}

class _ShopDialogState extends ConsumerState<_ShopDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.shop?.name ?? '');
  late Place place = (
    province: widget.shop?.province.isNotEmpty ?? false
        ? widget.shop!.province
        : provinceOfCity(widget.shop?.city)?.name ?? '',
    city: widget.shop?.city ?? '',
    territoire: widget.shop?.territoire ?? '',
    commune: widget.shop?.commune ?? '',
  );
  bool busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _checkName(String? value) {
    final name = (value ?? '').trim().toLowerCase();
    if (name.isEmpty) return 'Obligatoire';
    final shops = ref.read(shopsProvider).valueOrNull ?? const <Shop>[];
    return shops.any((s) => s.id != widget.shop?.id && s.name.trim().toLowerCase() == name)
        ? 'Une boutique porte déjà ce nom'
        : null;
  }

  Future<void> _save() async {
    if (busy || !_form.currentState!.validate()) return;
    setState(() => busy = true);
    String? id;
    await runAction(
      context,
      () async => id = await ref
          .read(repositoryProvider)
          .saveShop(
              id: widget.shop?.id,
              name: _name.text.trim(),
              province: place.province,
              city: place.city,
              territoire: place.territoire),
      success: widget.shop == null ? 'Boutique créée.' : 'Boutique modifiée.',
    );
    if (!mounted) return;
    if (id != null) return Navigator.pop(context, id);
    setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.shop == null ? 'Nouvelle boutique' : 'Modifier la boutique'),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nom de la boutique'),
              validator: _checkName,
            ),
            const SizedBox(height: 12),
            PlaceFields(value: place, withCommune: false, onChanged: (v) => setState(() => place = v)),
            const SizedBox(height: 8),
            Text(
              widget.shop == null
                  ? 'Ensuite : commune, avenue, numéro et point exact sur la carte.'
                  : 'Commune, avenue, numéro et point : icône de carte dans la liste.',
              style: const TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(onPressed: busy ? null : _save, child: const Text('Enregistrer')),
      ],
    );
  }
}
