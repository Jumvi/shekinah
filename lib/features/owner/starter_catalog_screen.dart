import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/product_photo.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../data/starter_catalog.dart';
import '../../models/models.dart';

/// Import du catalogue de départ : le propriétaire (ou le super admin) coche les marques
/// qui l'intéressent ; les pièces arrivent classées, stock à 0, à compléter ensuite.
class StarterCatalogScreen extends ConsumerStatefulWidget {
  const StarterCatalogScreen({super.key});

  @override
  ConsumerState<StarterCatalogScreen> createState() => _StarterCatalogScreenState();
}

typedef _Group = ({String engine, String brand, List<StarterPart> parts});

class _StarterCatalogScreenState extends ConsumerState<StarterCatalogScreen> {
  /// Clés « engin|marque » cochées : par défaut, celles relevées dans le cahier.
  final selected = <String>{'$tricycle|Bajaj RE', '$tricycle|SK', '$anyEngine|$universalBrand'};
  bool busy = false;

  static String _key(String engine, String brand) => '$engine|$brand';

  static final List<_Group> _groups = () {
    final groups = <String, _Group>{};
    for (final p in starterCatalog) {
      groups.putIfAbsent(_key(p.engine, p.brand), () => (engine: p.engine, brand: p.brand, parts: <StarterPart>[]))
          .parts
          .add(p);
    }
    return groups.values.toList();
  }();

  Future<void> _import(List<StarterPart> parts) async {
    setState(() => busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await ref.read(repositoryProvider).importStarterProducts([for (final p in parts) p.toProduct()]);
      messenger.showSnackBar(SnackBar(
        backgroundColor: AppColors.success,
        content: Text('${r.added} pièces ajoutées, stock à 0'
            '${r.skipped > 0 ? ' (${r.skipped} déjà au catalogue)' : ''}. '
            'Ajustez les quantités et ajoutez les photos depuis la fiche de chaque pièce.'),
      ));
      // Retour à la liste : Stock pour le propriétaire, accueil pour le super admin.
      if (mounted) context.go(GoRouterState.of(context).uri.path.startsWith('/admin') ? '/admin' : '/owner/stock');
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Échec : ${errorText(e)}'), backgroundColor: AppColors.danger));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider);
    return Scaffold(
      appBar: appBar('Catalogue de départ', subtitle: 'Pièces classées, prêtes à compléter'),
      body: AsyncView(
        value: products,
        builder: (list) {
          final known = {for (final p in list) productKey(p)};
          bool present(StarterPart p) => known.contains(productKey(p.toProduct()));
          final toImport = [
            for (final g in _groups)
              if (selected.contains(_key(g.engine, g.brand)))
                for (final p in g.parts)
                  if (!present(p)) p,
          ];

          return Column(children: [
            Expanded(
              child: PageBody(children: [
                const InfoNote(
                  text: 'Cochez les marques que vous vendez. Les pièces arrivent avec leur engin, marque, catégorie '
                      'et référence, stock à 0. Les prix viennent du cahier de ventes (2 350 FC = 1 \$) ; '
                      'les autres pièces sont « Prix à fixer » et ne peuvent pas être vendues avant. '
                      'Les pièces déjà au catalogue ne sont pas ajoutées deux fois.',
                ),
                for (final engine in [tricycle, moto, anyEngine]) ...[
                  SectionTitle(engine == anyEngine ? 'Toutes marques' : engine),
                  for (final g in _groups.where((g) => g.engine == engine))
                    _GroupCard(
                      group: g,
                      checked: selected.contains(_key(g.engine, g.brand)),
                      present: present,
                      onChanged: (v) => setState(() =>
                          v ? selected.add(_key(g.engine, g.brand)) : selected.remove(_key(g.engine, g.brand))),
                    ),
                ],
              ]),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: MaxWidth(
                  maxWidth: 1200,
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: busy || toImport.isEmpty ? null : () => _import(toImport),
                      icon: busy
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.download_done),
                      label: Text(toImport.isEmpty ? 'Rien de nouveau à importer' : 'Importer ${toImport.length} pièces'),
                    ),
                  ),
                ),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group, required this.checked, required this.present, required this.onChanged});

  final _Group group;
  final bool checked;
  final bool Function(StarterPart) present;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final parts = group.parts;
    final fromNotebook = parts.where((p) => p.fromNotebook).length;
    final already = parts.where(present).length;
    final byCategory = <String, List<StarterPart>>{};
    for (final p in parts) {
      byCategory.putIfAbsent(p.category, () => []).add(p);
    }
    final details = [
      '${parts.length} pièces',
      if (fromNotebook > 0) '$fromNotebook du cahier',
      if (already > 0) '$already déjà au catalogue',
    ].join(' · ');

    return AppCard(
      padding: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: Checkbox(value: checked, onChanged: (v) => onChanged(v ?? false)),
          title: Text(group.brand, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(details),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          children: [
            for (final MapEntry(key: category, value: list) in byCategory.entries) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Row(children: [
                  Icon(categoryIcon(category), size: 16, color: AppColors.accentDark),
                  const SizedBox(width: 6),
                  Text(category, style: const TextStyle(fontWeight: FontWeight.w600)),
                ]),
              ),
              for (final p in list) _PartRow(part: p, present: present(p)),
            ],
          ],
        ),
      ),
    );
  }
}

class _PartRow extends StatelessWidget {
  const _PartRow({required this.part, required this.present});

  final StarterPart part;
  final bool present;

  @override
  Widget build(BuildContext context) {
    final muted = present ? AppColors.muted : AppColors.ink;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(part.name, style: TextStyle(color: muted)),
            Text(
              [part.reference, if (part.note != null) part.note!].join(' · '),
              style: const TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ]),
        ),
        if (present)
          const Tag('Déjà au catalogue', tone: Tone.neutral)
        else if (part.priceFc > 0)
          Text(money(part.priceUsd), style: const TextStyle(fontWeight: FontWeight.w600))
        else
          const Tag('Prix à fixer', tone: Tone.warning),
      ]),
    );
  }
}
