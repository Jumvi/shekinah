import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/theme.dart';
import '../../core/data_table_card.dart';
import '../../core/format.dart';
import '../../core/order_profit.dart';
import '../../core/product_photo.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../../core/area.dart';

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

    final qtyByProduct = qtyByProductOf(stock.where((s) => shopId == null || s.shopId == shopId));

    return Scaffold(
      appBar: appBar('Stock', subtitle: 'Situation réelle · ${shops.length} boutiques', actions: [
        IconButton(
          tooltip: 'Catalogue de départ',
          onPressed: () => context.push('/owner/stock/starter'),
          icon: const Icon(Icons.auto_awesome_motion_outlined),
        ),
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
          final value = stockValueOf(filtered, qtyByProduct);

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
            if (list.length < 20)
              InfoNote(
                text: 'Catalogue presque vide : importez le catalogue de départ (pièces déjà classées par engin, '
                    'marque et catégorie), puis ajustez les quantités et les photos.',
                onTap: () => context.push('/owner/stock/starter'),
              ),
            if (alerts > 0)
              InfoNote(
                text: '$alerts produits en rupture ou presque',
                tone: Tone.warning,
                onTap: () => context.push('/owner/stock/alerts'),
              ),
            SectionTitle('${filtered.length} produits · valeur du stock ${money(value)}'),
            DataTableCard<Product>(
              rows: filtered,
              initialSort: 0,
              countLabel: (n) => '$n produits',
              emptyText: 'Aucun produit ne correspond aux filtres.',
              onTap: (p) => context.push('/owner/stock/product/${p.id}'),
              mobileTile: (p) => _ProductTile(product: p, qty: qtyByProduct[p.id] ?? 0),
              columns: [
                TableCol('Produit', (p) => Row(mainAxisSize: MainAxisSize.min, children: [
                      _Thumb(url: p.photoUrl, category: p.category, size: 36),
                      const SizedBox(width: 10),
                      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(p.reference, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                      ]),
                    ]), sortKey: (p) => p.name.toLowerCase()),
                TableCol('Engin', (p) => Text(p.engine), sortKey: (p) => p.engine),
                TableCol('Marque', (p) => Text(p.brand), sortKey: (p) => p.brand),
                TableCol('Catégorie', (p) => Text(p.category), sortKey: (p) => p.category),
                TableCol('Prix', (p) => p.price > 0 ? Text(money(p.price)) : const Tag('Prix à fixer', tone: Tone.warning), sortKey: (p) => p.price, numeric: true),
                TableCol('Coût de revient', (p) => Text(money(p.avgCost)), sortKey: (p) => p.avgCost, numeric: true),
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
          _Thumb(url: product.photoUrl, category: product.category),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(product.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(product.subtitle, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (product.price > 0)
              Text(money(product.price), style: const TextStyle(fontWeight: FontWeight.w600))
            else
              const Tag('Prix à fixer', tone: Tone.warning),
            Text(qty <= 0 ? 'Rupture' : '$qty en stock', style: TextStyle(fontSize: 12, color: _qtyColor(qty))),
          ]),
        ]),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({this.url, this.category = '', this.size = 44});
  final String? url;
  final String category;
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
            ? Icon(categoryIcon(category), color: AppColors.accentDark, size: size * 0.5)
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
    final me = ref.watch(meProvider);
    final moves =
        ref.watch(movementsProvider((productId: productId, shopId: me.isOwner ? null : me.shopId))).valueOrNull ??
            const <Movement>[];
    final names = ref.watch(shopNamesProvider);
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final qtyByShop = {for (final l in stock) l.shopId: l.qty};
    // Le magasinier consulte ; le gérant corrige la boutique qu'il a ouverte.
    final canEdit = me.isOwner || me.role == Role.manager;
    // Toute la fiche : le propriétaire, ou le gérant autorisé à ajouter des produits.
    final canEditSheet = me.can(ManagerPermission.createProduct);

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
            if (canEdit && !canEditSheet)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _changePhoto(context, ref, p),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(p.photoUrl == null ? 'Ajouter une photo' : 'Changer la photo'),
                ),
              ),
            const SizedBox(height: 12),
            if (canEditSheet && p.photoUrl == null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _changePhoto(context, ref, p),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Ajouter une photo'),
                ),
              ),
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
                ValueRow('Prix de vente (toutes boutiques)', money(p.price), bold: true),
                if (me.can(ManagerPermission.viewCosts)) ...[
                  ValueRow('Coût de revient', money(p.avgCost)),
                  ValueRow('Marge par pièce', '${money(p.margin)} (${percent(p.marginRate)})',
                      valueColor: p.margin >= 0 ? AppColors.success : AppColors.danger),
                ],
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  if (canEditSheet)
                    FilledButton.icon(
                      onPressed: () => openProductEdit(context, p),
                      icon: const Icon(Icons.edit_note),
                      label: const Text('Modifier la fiche'),
                    ),
                  if (me.can(ManagerPermission.setPrice))
                    OutlinedButton(onPressed: () => showSetPriceDialog(context, ref, p), child: const Text('Modifier le prix')),
                ]),
              ]),
            ),
          ]);
          final total = stock.fold<int>(0, (s, l) => s + l.qty);
          final quantities = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SectionTitle('Quantité par boutique'),
            const SizedBox(height: 8),
            AppCard(
              child: Column(children: [
                for (final s in shops)
                  Row(children: [
                    Expanded(
                      child: ValueRow(s.name, '${qtyByShop[s.id] ?? 0}', valueColor: _qtyColor(qtyByShop[s.id] ?? 0)),
                    ),
                    if (canEdit && (me.isOwner || s.id == me.shopId))
                      IconButton(
                        tooltip: 'Corriger la quantité de ${s.name}',
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => _AdjustStockDialog(product: p, shop: s, current: qtyByShop[s.id] ?? 0),
                        ),
                      )
                    else if (canEdit)
                      const SizedBox(width: 48),
                  ]),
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

/// Ouvre le formulaire de la fiche, pré-rempli.
Future<void> openProductEdit(BuildContext context, Product p) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => ProductFormScreen.edit(existing: p)));

Future<void> _changePhoto(BuildContext context, WidgetRef ref, Product p) async {
  final picked = await pickProductPhoto(context);
  if (picked == null || !context.mounted) return;
  final bytes = await picked.readAsBytes();
  if (!context.mounted) return;
  await runAction(context, () => ref.read(repositoryProvider).setProductPhoto(p, bytes), success: 'Photo enregistrée.');
}

/// Quantité comptée en boutique : appliquée tout de suite, avec un motif que le propriétaire verra.
class _AdjustStockDialog extends ConsumerStatefulWidget {
  const _AdjustStockDialog({required this.product, required this.shop, required this.current});

  final Product product;
  final Shop shop;

  /// Quantité affichée à l'ouverture : le serveur refuse si elle a changé depuis.
  final int current;

  @override
  ConsumerState<_AdjustStockDialog> createState() => _AdjustStockDialogState();
}

class _AdjustStockDialogState extends ConsumerState<_AdjustStockDialog> {
  final _qty = TextEditingController();
  final _reason = TextEditingController();
  bool busy = false;

  @override
  void dispose() {
    _qty.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final qty = int.tryParse(_qty.text.trim());
    final delta = qty == null ? 0 : qty - widget.current;
    final ready = !busy && qty != null && qty >= 0 && delta != 0 && _reason.text.trim().isNotEmpty;
    return AlertDialog(
      title: const Text('Corriger la quantité'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${widget.product.name} · ${widget.shop.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
            ValueRow('Quantité actuelle', '${widget.current}'),
            TextField(
              controller: _qty,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Quantité comptée',
                helperText: delta == 0 ? null : 'Écart : ${delta > 0 ? '+' : '−'}${delta.abs()}',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reason,
              decoration: const InputDecoration(labelText: 'Motif (obligatoire)', hintText: 'Inventaire, erreur de saisie…'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            InfoNote(
              text: ref.watch(meProvider).isOwner
                  ? 'Le stock change tout de suite. Pour une livraison, utilisez une entrée de stock : elle met à jour le coût.'
                  : 'Le stock change tout de suite et le propriétaire est informé. Pour une livraison, utilisez « Entrée ».',
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(
          onPressed: !ready
              ? null
              : () async {
                  setState(() => busy = true);
                  await runAction(
                    context,
                    () => ref.read(repositoryProvider).adjustStock(
                          shopId: widget.shop.id,
                          productId: widget.product.id,
                          expectedQty: widget.current,
                          newQty: qty,
                          reason: _reason.text.trim(),
                        ),
                    success: 'Quantité corrigée.',
                  );
                  // En cas de refus aussi : la fiche affiche la quantité à jour, à partir de laquelle recommencer.
                  if (context.mounted) Navigator.pop(context);
                },
          child: Text(busy ? 'Enregistrement…' : 'Enregistrer'),
        ),
      ],
    );
  }
}

/// Fixer le prix de vente : unique pour toutes les boutiques.
Future<void> showSetPriceDialog(BuildContext context, WidgetRef ref, Product p) async {
  final costs = ref.read(meProvider).can(ManagerPermission.viewCosts);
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
            if (costs) ValueRow('Coût de revient', money(p.avgCost)),
            ValueRow('Prix actuel', money(p.price)),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Nouveau prix de vente', suffixText: 'USD'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            if (costs)
              Text('Marge : ${money(margin)} par pièce${price > 0 ? ' (${percent(margin / price)})' : ''}',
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
  const ProductFormScreen({super.key})
      : draft = null,
        existing = null;

  /// Modifier la fiche d'un produit du catalogue : mêmes champs, pré-remplis, et la photo.
  const ProductFormScreen.edit({super.key, required Product this.existing}) : draft = null;

  /// Pour une commande : demande aussi la quantité et le prix d'achat, puis rend la ligne
  /// complétée sans rien enregistrer.
  const ProductFormScreen.forOrder({super.key, required OrderDraftLine this.draft}) : existing = null;

  final OrderDraftLine? draft;
  final Product? existing;

  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _ref = TextEditingController();
  final _price = TextEditingController();
  final _cost = TextEditingController();
  final _qty = TextEditingController();
  String? engine;
  String? brand;
  String? category;
  XFile? photo;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    String? known(String s) => s.isEmpty ? null : s;
    if (widget.existing case final e?) {
      _name.text = e.name;
      _ref.text = e.reference;
      _price.text = amountInput(e.price);
      engine = known(e.engine);
      brand = known(e.brand);
      category = known(e.category);
      return;
    }
    final d = widget.draft;
    if (d == null) return;
    _name.text = d.product.name;
    _ref.text = d.product.reference;
    if (d.product.price > 0) _price.text = amountInput(d.product.price);
    _cost.text = amountInput(d.unitCost);
    _qty.text = '${d.qty}';
    engine = known(d.product.engine);
    brand = known(d.product.brand);
    category = known(d.product.category);
  }

  @override
  void dispose() {
    _cost.dispose();
    _qty.dispose();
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
    if (widget.existing case final before?) {
      // Sans le droit de fixer le prix, le prix reste celui du catalogue.
      final price = ref.read(meProvider).can(ManagerPermission.setPrice) ? p.price : before.price;
      final after = Product(
          id: before.id,
          name: p.name,
          reference: p.reference,
          engine: p.engine,
          brand: p.brand,
          category: p.category,
          // Prix inchangé à l'écran : on garde la valeur exacte du catalogue (pas l'arrondi affiché).
          price: amountInput(price) == amountInput(before.price) ? before.price : price,
          avgCost: before.avgCost,
          totalQty: before.totalQty);
      final ok = await runAction(
        context,
        () => ref.read(repositoryProvider).updateProduct(before, after, photo: bytes),
        success: 'Fiche du produit enregistrée.',
      );
      if (!mounted) return;
      setState(() => busy = false);
      if (ok) Navigator.of(context).pop();
      return;
    }
    final draft = widget.draft;
    if (draft != null) {
      Navigator.pop(
        context,
        OrderDraftLine(
          product: p,
          qty: int.parse(_qty.text.trim()),
          unitCost: parseAmount(_cost.text),
          photo: bytes ?? draft.photo,
          demandedIds: draft.demandedIds,
          // Une répartition reste valable tant que la quantité totale ne change pas.
          byShop: int.parse(_qty.text.trim()) == draft.qty ? draft.byShop : const {},
        ),
      );
      return;
    }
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
    final forOrder = widget.draft != null;
    final name = normalizeProductName(_name.text);
    final editing = widget.existing;
    final canPrice = editing == null || ref.watch(meProvider).can(ManagerPermission.setPrice);
    final duplicate = (ref.watch(productsProvider).valueOrNull ?? const <Product>[])
        .where((p) => p.id != editing?.id && normalizeProductName(p.name) == name)
        .firstOrNull;
    final price = parseAmount(_price.text) ?? 0;
    final cost = parseAmount(_cost.text) ?? 0;
    final qty = int.tryParse(_qty.text.trim()) ?? 0;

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
      appBar: editing != null
          ? appBar('Modifier la fiche', subtitle: editing.name)
          : forOrder
              ? appBar('Nouveau produit à commander', subtitle: 'Il entre au catalogue à l’envoi de la commande')
              : appBar('Ajouter un produit', subtitle: 'Prix unique pour toutes les boutiques'),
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
            onChanged: (_) => setState(() {}),
          ),
          if (duplicate != null)
            InfoNote(
              text: '« ${duplicate.name} » existe déjà au catalogue (${duplicate.subtitle}, ${money(duplicate.price)}). '
                  '${editing != null ? 'Vérifiez qu’il ne s’agit pas de la même pièce.' : 'Si c’est la même pièce, revenez en arrière et choisissez-la dans le catalogue.'}',
              tone: Tone.warning,
            ),
          TextFormField(
            controller: _ref,
            decoration: const InputDecoration(
              labelText: 'Référence (facultatif)',
              helperText: 'Laissez vide si vous ne la connaissez pas ; elle pourra être ajoutée plus tard.',
            ),
          ),
          if (forOrder) ...[
            TextFormField(
              controller: _qty,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Quantité à commander'),
              validator: (v) => (int.tryParse((v ?? '').trim()) ?? 0) <= 0 ? 'Quantité obligatoire' : null,
              onChanged: (_) => setState(() {}),
            ),
            TextFormField(
              controller: _cost,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Prix d’achat (par pièce)', suffixText: 'USD'),
              validator: (v) => (parseAmount(v ?? '') ?? 0) <= 0 ? 'Prix d’achat obligatoire' : null,
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (canPrice)
            TextFormField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Prix de vente (toutes boutiques)',
                suffixText: 'USD',
                helperText: editing == null ? null : 'Le nouveau prix s’applique tout de suite dans toutes les boutiques.',
              ),
              validator: (v) => (parseAmount(v ?? '') ?? 0) <= 0 ? 'Prix obligatoire' : null,
              onChanged: (_) => setState(() {}),
            )
          else
            ValueRow('Prix de vente (fixé par le propriétaire)', money(editing.price)),
          if (editing?.photoUrl != null && photo == null)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(height: 160, child: ProductPhoto(editing!.photoUrl!)),
            ),
          if (forOrder && price > 0 && cost > 0 && qty > 0)
            AppCard(
              child: Column(children: [
                ValueRow('Bénéfice prévu par pièce', money(price - cost), valueColor: price < cost ? AppColors.danger : null),
                ValueRow('Bénéfice prévu pour $qty', money((price - cost) * qty),
                    bold: true, valueColor: price < cost ? AppColors.danger : AppColors.success),
              ]),
            ),
          OutlinedButton.icon(
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(photo != null
                ? 'Photo : ${photo!.name}'
                : widget.draft?.photo != null || editing?.photoUrl != null
                    ? 'Changer la photo'
                    : 'Ajouter une photo (facultatif)'),
            onPressed: () async {
              final picked = await pickProductPhoto(context);
              if (picked != null && mounted) setState(() => photo = picked);
            },
          ),
          if (engine == null || brand == null || category == null)
            const InfoNote(text: 'Choisissez l’engin, la marque et la catégorie.', tone: Tone.warning),
          if (!forOrder && editing == null)
            const InfoNote(text: 'Le stock se remplit ensuite par une entrée de stock dans chaque boutique.'),
          if (editing != null)
            const InfoNote(text: 'Les quantités ne changent pas ici : utilisez le crayon à côté de chaque boutique sur la fiche.'),
          FilledButton(
            onPressed: busy || engine == null || brand == null || category == null ? null : _save,
            child: Text(forOrder
                ? 'Mettre dans la commande'
                : editing != null
                    ? 'Enregistrer les modifications'
                    : 'Enregistrer le produit'),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Ruptures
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
              onTap: () => context.push('${areaOf(context)}/stock/product/${a.productId}'),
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
          FilledButton(onPressed: () => context.push('${areaOf(context)}/stock/order'), child: const Text('Préparer une commande')),
        ]),
      ),
    );
  }
}
