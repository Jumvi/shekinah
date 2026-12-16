import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/theme.dart';
import '../../core/config.dart';
import '../../core/data_table_card.dart';
import '../../core/format.dart';
import '../../core/product_photo.dart';
import '../../core/product_picker.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

// ---------------------------------------------------------------------------
// Liste du stock (toutes boutiques)
// ---------------------------------------------------------------------------

class OwnerStockScreen extends ConsumerStatefulWidget {
  const OwnerStockScreen({super.key});

  @override
  ConsumerState<OwnerStockScreen> createState() => _OwnerStockScreenState();
}

class _OwnerStockScreenState extends ConsumerState<OwnerStockScreen> {
  String query = '';
  String? shopId;
  String? brand;
  String? category;

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider);
    final stock = ref.watch(stockProvider(null)).valueOrNull ?? const <StockLevel>[];
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final catalog = ref.watch(catalogProvider).valueOrNull;
    final alerts = ref.watch(stockAlertsProvider).valueOrNull?.length ?? 0;

    final qtyByProduct = <String, int>{};
    for (final s in stock) {
      if (shopId != null && s.shopId != shopId) continue;
      qtyByProduct[s.productId] = (qtyByProduct[s.productId] ?? 0) + s.qty;
    }

    return Scaffold(
      appBar: appBar('Stock', subtitle: 'Situation réelle · ${shops.length} boutiques', actions: [
        IconButton(
          tooltip: 'Préparer une commande',
          onPressed: () => context.push('/owner/stock/order'),
          icon: const Icon(Icons.local_shipping_outlined),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: () => context.push('/owner/stock/new'),
            icon: const Icon(Icons.add),
            label: const Text('Produit'),
          ),
        ),
      ]),
      body: AsyncView(
        value: products,
        builder: (list) {
          final q = query.toLowerCase();
          final filtered = list.where((p) {
            if (brand != null && p.brand != brand) return false;
            if (category != null && p.category != category) return false;
            if (q.isNotEmpty && !'${p.name} ${p.reference} ${p.engine}'.toLowerCase().contains(q)) return false;
            return true;
          }).toList();
          final value = filtered.fold<double>(0, (s, p) {
            final q = qtyByProduct[p.id] ?? 0;
            return q > 0 ? s + q * p.avgCost : s;
          });

          return PageBody(children: [
            TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Nom, référence ou engin'),
              onChanged: (v) => setState(() => query = v),
            ),
            Wrap(spacing: 12, runSpacing: 12, children: [
              _Filter<String>(
                label: 'Boutique',
                value: shopId,
                items: {for (final s in shops) s.id: s.name},
                onChanged: (v) => setState(() => shopId = v),
              ),
              _Filter<String>(
                label: 'Marque',
                value: brand,
                items: {for (final b in catalog?.brands ?? const <String>[]) b: b},
                onChanged: (v) => setState(() => brand = v),
              ),
              _Filter<String>(
                label: 'Catégorie',
                value: category,
                items: {for (final c in catalog?.categories ?? const <String>[]) c: c},
                onChanged: (v) => setState(() => category = v),
              ),
            ]),
            if (alerts > 0)
              InfoNote(
                text: '$alerts produits en rupture ou presque',
                tone: Tone.warning,
                onTap: () => context.push('/owner/stock/alerts'),
              ),
            SectionTitle('${filtered.length} produits · valeur du stock ${usd(value)}'),
            DataTableCard<Product>(
              rows: filtered,
              initialSort: 0,
              countLabel: (n) => '$n produits',
              emptyText: 'Aucun produit ne correspond aux filtres.',
              onTap: (p) => context.push('/owner/stock/product/${p.id}'),
              mobileTile: (p) => _ProductTile(product: p, qty: qtyByProduct[p.id] ?? 0),
              columns: [
                TableCol('Produit', (p) => Row(mainAxisSize: MainAxisSize.min, children: [
                      _Thumb(url: p.photoUrl, size: 36),
                      const SizedBox(width: 10),
                      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(p.reference, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                      ]),
                    ]), sortKey: (p) => p.name.toLowerCase()),
                TableCol('Engin', (p) => Text(p.engine), sortKey: (p) => p.engine),
                TableCol('Marque', (p) => Text(p.brand), sortKey: (p) => p.brand),
                TableCol('Catégorie', (p) => Text(p.category), sortKey: (p) => p.category),
                TableCol('Prix', (p) => Text(usd(p.price)), sortKey: (p) => p.price, numeric: true),
                TableCol('Coût de revient', (p) => Text(usd(p.avgCost)), sortKey: (p) => p.avgCost, numeric: true),
                TableCol('Quantité', (p) {
                  final q = qtyByProduct[p.id] ?? 0;
                  return Tag(q <= 0 ? 'Rupture' : '$q', tone: q <= 0 ? Tone.danger : (q <= 3 ? Tone.warning : Tone.success));
                }, sortKey: (p) => qtyByProduct[p.id] ?? 0, numeric: true),
              ],
            ),
          ]);
        },
      ),
    );
  }
}

class _Filter<T> extends StatelessWidget {
  const _Filter({required this.label, required this.value, required this.items, required this.onChanged});

  final String label;
  final T? value;
  final Map<T, String> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: context.isPhone ? double.infinity : 220,
      child: DropdownButtonFormField<T?>(
        value: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          DropdownMenuItem<T?>(value: null, child: Text('Toutes')),
          for (final e in items.entries) DropdownMenuItem<T?>(value: e.key, child: Text(e.value)),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

Color _qtyColor(int qty) => qty <= 0 ? AppColors.danger : (qty <= 3 ? AppColors.warning : AppColors.muted);

class _ProductTile extends StatelessWidget {
  const _ProductTile({required this.product, required this.qty});

  final Product product;
  final int qty;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.zero,
      child: AppCard(
        padding: const EdgeInsets.all(12),
        onTap: () => context.push('/owner/stock/product/${product.id}'),
        child: Row(children: [
          _Thumb(url: product.photoUrl),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(product.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(product.subtitle, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(usd(product.price), style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(qty <= 0 ? 'Rupture' : '$qty en stock', style: TextStyle(fontSize: 12, color: _qtyColor(qty))),
          ]),
        ]),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({this.url, this.size = 44});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: size,
        height: size,
        color: AppColors.accentSoft,
        child: url == null
            ? const Icon(Icons.settings_outlined, color: AppColors.accentDark)
            : ProductPhoto(url!),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Fiche produit
// ---------------------------------------------------------------------------

class ProductDetailScreen extends ConsumerWidget {
  const ProductDetailScreen({super.key, required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final product = ref.watch(productProvider(productId));
    final stock = ref.watch(stockForProductProvider(productId)).valueOrNull ?? const <StockLevel>[];
    final moves = ref.watch(movementsProvider(productId)).valueOrNull ?? const <Movement>[];
    final names = ref.watch(shopNamesProvider);

    return Scaffold(
      appBar: appBar('Fiche produit', subtitle: product.valueOrNull?.name),
      body: AsyncView(
        value: product,
        builder: (p) {
          if (p == null) return const EmptyState('Produit introuvable.');
          final info = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (p.photoUrl != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(aspectRatio: 16 / 9, child: ProductPhoto(p.photoUrl!)),
              ),
            const SizedBox(height: 12),
            AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text('${p.subtitle}${p.reference.isEmpty ? '' : ' · réf. ${p.reference}'}',
                    style: const TextStyle(color: AppColors.muted)),
              ]),
            ),
            const SizedBox(height: 12),
            AppCard(
              child: Column(children: [
                ValueRow('Prix de vente (toutes boutiques)', usd(p.price), bold: true),
                ValueRow('Coût de revient', usd(p.avgCost)),
                ValueRow('Marge par pièce', '${usd(p.margin)} (${percent(p.marginRate)})',
                    valueColor: p.margin >= 0 ? AppColors.success : AppColors.danger),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: () => showSetPriceDialog(context, ref, p), child: const Text('Modifier le prix')),
              ]),
            ),
          ]);
          final total = stock.fold<int>(0, (s, l) => s + l.qty);
          final quantities = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SectionTitle('Quantité par boutique'),
            const SizedBox(height: 8),
            AppCard(
              child: Column(children: [
                for (final l in stock) ValueRow(names[l.shopId] ?? l.shopId, '${l.qty}', valueColor: _qtyColor(l.qty)),
                const Divider(),
                ValueRow('Total', '$total', bold: true),
              ]),
            ),
            const SizedBox(height: 12),
            const SectionTitle('Derniers mouvements'),
            const SizedBox(height: 8),
            AppCard(
              child: moves.isEmpty
                  ? const Text('Aucun mouvement.')
                  : Column(children: [
                      for (final m in moves)
                        ValueRow('${m.label} · ${names[m.shopId] ?? ''} · ${day(m.createdAt)}', m.qty > 0 ? '+ ${m.qty}' : '− ${m.qty.abs()}',
                            valueColor: m.qty > 0 ? AppColors.success : AppColors.ink),
                    ]),
            ),
          ]);
          if (context.isPhone) return PageBody(children: [info, quantities]);
          return PageBody(children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: info),
              const SizedBox(width: 16),
              Expanded(child: quantities),
            ]),
          ]);
        },
      ),
    );
  }
}

/// Fixer le prix de vente : unique pour toutes les boutiques.
Future<void> showSetPriceDialog(BuildContext context, WidgetRef ref, Product p) async {
  final controller = TextEditingController(text: p.price.toStringAsFixed(2));
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
      final price = parseAmount(controller.text) ?? 0;
      final margin = price - p.avgCost;
      return AlertDialog(
        title: const Text('Fixer le prix'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ValueRow('Coût de revient', usd(p.avgCost)),
            ValueRow('Prix actuel', usd(p.price)),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Nouveau prix de vente', suffixText: 'USD'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Text('Marge : ${usd(margin)} par pièce${price > 0 ? ' (${percent(margin / price)})' : ''}',
                style: TextStyle(color: margin >= 0 ? AppColors.success : AppColors.danger, fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            const InfoNote(text: 'Le prix est le même dans toutes les boutiques et s’applique dès l’enregistrement.'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: price <= 0
                ? null
                : () async {
                    final ok = await runAction(ctx, () => ref.read(repositoryProvider).setPrice(p.id, price),
                        success: 'Prix enregistré.');
                    if (ok && ctx.mounted) Navigator.pop(ctx);
                  },
            child: const Text('Enregistrer'),
          ),
        ],
      );
    }),
  );
}

// ---------------------------------------------------------------------------
// Ajouter un produit
// ---------------------------------------------------------------------------

class ProductFormScreen extends ConsumerStatefulWidget {
  const ProductFormScreen({super.key});

  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _ref = TextEditingController();
  final _price = TextEditingController();
  String? engine;
  String? brand;
  String? category;
  XFile? photo;
  bool busy = false;

  @override
  void dispose() {
    _name.dispose();
    _ref.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _addCatalogValue(String field, String title, ValueChanged<String> onAdded) async {
    final c = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Ajouter')),
        ],
      ),
    );
    if (value == null || value.isEmpty) return;
    await ref.read(repositoryProvider).addCatalogItem(field, value);
    onAdded(value);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => busy = true);
    final p = Product(
      id: '',
      name: _name.text.trim(),
      reference: _ref.text.trim(),
      engine: engine ?? '',
      brand: brand ?? '',
      category: category ?? '',
      price: parseAmount(_price.text) ?? 0,
      avgCost: 0,
      totalQty: 0,
    );
    final bytes = await photo?.readAsBytes();
    if (!mounted) return;
    final ok = await runAction(
      context,
      () => ref.read(repositoryProvider).createProduct(p, photo: bytes),
      success: 'Produit ajouté. Ajoutez maintenant son stock par une entrée de stock.',
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(catalogProvider).valueOrNull ?? const Catalog(engines: [], brands: [], categories: []);
    Widget picker(String label, List<String> options, String? value, ValueChanged<String> onPick, String field) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SectionTitle(label),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceRow<String>(options: options, selected: value, label: (s) => s, onSelected: (v) => setState(() => onPick(v))),
          ActionChip(
            avatar: const Icon(Icons.add, size: 18),
            label: const Text('Nouveau'),
            onPressed: () => _addCatalogValue(field, '$label : nouvelle valeur', (v) => setState(() => onPick(v))),
          ),
        ]),
      ]);
    }

    return Scaffold(
      appBar: appBar('Ajouter un produit', subtitle: 'Prix unique pour toutes les boutiques'),
      body: Form(
        key: _form,
        child: PageBody(maxWidth: 640, children: [
          picker('Engin', catalog.engines, engine, (v) => engine = v, 'engines'),
          picker('Marque', catalog.brands, brand, (v) => brand = v, 'brands'),
          picker('Catégorie', catalog.categories, category, (v) => category = v, 'categories'),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Nom du produit'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Nom obligatoire' : null,
          ),
          TextFormField(controller: _ref, decoration: const InputDecoration(labelText: 'Référence')),
          TextFormField(
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Prix de vente (toutes boutiques)', suffixText: 'USD'),
            validator: (v) => (parseAmount(v ?? '') ?? 0) <= 0 ? 'Prix obligatoire' : null,
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(photo == null ? 'Ajouter une photo' : 'Photo : ${photo!.name}'),
            onPressed: () async {
              final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, maxHeight: 800, imageQuality: 75);
              if (picked == null) return;
              final tooBig = await picked.length() > maxPhotoBytes;
              if (!context.mounted) return;
              if (tooBig) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Photo trop lourde. Choisissez-en une autre.'), backgroundColor: AppColors.danger));
                return;
              }
              setState(() => photo = picked);
            },
          ),
          if (engine == null || brand == null || category == null)
            const InfoNote(text: 'Choisissez l’engin, la marque et la catégorie.', tone: Tone.warning),
          const InfoNote(text: 'Le stock se remplit ensuite par une entrée de stock dans chaque boutique.'),
          FilledButton(
            onPressed: busy || engine == null || brand == null || category == null ? null : _save,
            child: const Text('Enregistrer le produit'),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Ruptures et commande fournisseur
// ---------------------------------------------------------------------------

class StockAlertsScreen extends ConsumerWidget {
  const StockAlertsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(stockAlertsProvider);
    return Scaffold(
      appBar: appBar('Ruptures de stock', subtitle: 'D’après le rythme des ventes des 4 dernières semaines', actions: [
        IconButton(
          tooltip: 'Recalculer maintenant',
          icon: const Icon(Icons.refresh),
          onPressed: () => runAction(context, () => ref.read(repositoryProvider).refreshStockAlerts(), success: 'Alertes recalculées.'),
        ),
      ]),
      body: AsyncView(
        value: alerts,
        builder: (list) => PageBody(maxWidth: 900, children: [
          if (list.isEmpty) const EmptyState('Aucune rupture à signaler.'),
          for (final a in list)
            AppCard(
              onTap: () => context.push('/owner/stock/product/${a.productId}'),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.productName, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${a.brand} · ${a.category} · ${a.shopName}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                  ]),
                ),
                Tag(
                  a.isOut ? 'Rupture' : '≈ ${a.daysLeft?.toStringAsFixed(0)} jours',
                  tone: a.isOut ? Tone.danger : Tone.warning,
                ),
              ]),
            ),
          FilledButton(onPressed: () => context.push('/owner/stock/order'), child: const Text('Préparer une commande')),
        ]),
      ),
    );
  }
}

class SupplierOrderScreen extends ConsumerStatefulWidget {
  const SupplierOrderScreen({super.key});

  @override
  ConsumerState<SupplierOrderScreen> createState() => _SupplierOrderScreenState();
}

class _SupplierOrderScreenState extends ConsumerState<SupplierOrderScreen> {
  final _supplier = TextEditingController();
  final Map<String, QtyLine> lines = {};
  final Set<String> includedDemands = {};
  String? destShopId;
  bool prefilled = false;
  bool busy = false;

  @override
  void dispose() {
    _supplier.dispose();
    super.dispose();
  }

  void _prefill(List<StockAlert> alerts) {
    if (prefilled || alerts.isEmpty) return;
    prefilled = true;
    for (final a in alerts) {
      lines.putIfAbsent(a.productId, () => QtyLine(productId: a.productId, name: a.productName, qty: 10));
    }
  }

  @override
  Widget build(BuildContext context) {
    final alerts = ref.watch(stockAlertsProvider).valueOrNull ?? const <StockAlert>[];
    final demanded = ref.watch(openDemandedProvider).valueOrNull ?? const <DemandedProduct>[];
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final names = ref.watch(shopNamesProvider);
    _prefill(alerts);

    return Scaffold(
      appBar: appBar('Préparer une commande', subtitle: 'Proposée à partir des ruptures et des demandes'),
      body: PageBody(maxWidth: 760, children: [
        const SectionTitle('Produits à commander'),
        if (lines.isEmpty) const EmptyState('Aucun produit pour l’instant.'),
        for (final l in lines.values)
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(children: [
              Expanded(child: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w600))),
              IconButton(
                onPressed: () => setState(() {
                  if (l.qty <= 1) {
                    lines.remove(l.productId);
                  } else {
                    lines[l.productId] = l.copyWith(qty: l.qty - 1);
                  }
                }),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('${l.qty}', style: const TextStyle(fontWeight: FontWeight.w700)),
              IconButton(
                onPressed: () => setState(() => lines[l.productId] = l.copyWith(qty: l.qty + 1)),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ]),
          ),
        OutlinedButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('Ajouter un produit du catalogue'),
          onPressed: () async {
            final p = await pickProduct(context);
            if (p != null) setState(() => lines[p.id] = QtyLine(productId: p.id, name: p.name, qty: lines[p.id]?.qty ?? 5));
          },
        ),
        if (demanded.isNotEmpty) ...[
          const SectionTitle('Demandés par des clients'),
          for (final d in demanded)
            CheckboxListTile(
              value: includedDemands.contains(d.id),
              onChanged: (v) => setState(() => v == true ? includedDemands.add(d.id) : includedDemands.remove(d.id)),
              title: Text('${d.name} × ${d.qty}'),
              subtitle: Text('${d.details} · ${names[d.shopId] ?? ''} · noté par ${d.createdByName}'),
            ),
        ],
        TextField(controller: _supplier, decoration: const InputDecoration(labelText: 'Fournisseur')),
        DropdownButtonFormField<String>(
          value: destShopId,
          decoration: const InputDecoration(labelText: 'Boutique de destination'),
          items: [for (final s in shops) DropdownMenuItem(value: s.id, child: Text(s.name))],
          onChanged: (v) => setState(() => destShopId = v),
        ),
        const InfoNote(text: 'À la réception, le magasinier valide l’entrée de stock dans la boutique de destination.'),
        FilledButton(
          onPressed: busy || destShopId == null || (lines.isEmpty && includedDemands.isEmpty)
              ? null
              : () async {
                  setState(() => busy = true);
                  final extras = demanded
                      .where((d) => includedDemands.contains(d.id))
                      .map((d) => {'name': d.name, 'details': d.details, 'qty': d.qty})
                      .toList();
                  final ok = await runAction(
                    context,
                    () => ref.read(repositoryProvider).createSupplierOrder(
                          supplier: _supplier.text.trim(),
                          destShopId: destShopId!,
                          lines: lines.values.toList(),
                          demandedIds: includedDemands.toList(),
                          extraItems: extras,
                          uid: ref.read(meProvider).id,
                        ),
                    success: 'Commande enregistrée.',
                  );
                  if (!mounted) return;
                  setState(() => busy = false);
                  if (ok) context.go('/owner/orders');
                },
          child: const Text('Envoyer la commande'),
        ),
      ]),
    );
  }
}
