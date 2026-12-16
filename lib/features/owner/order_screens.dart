import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/order_profit.dart';
import '../../core/product_picker.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import 'stock_screens.dart';

Color _profitColor(double value) => value < 0 ? AppColors.danger : AppColors.success;

// ---------------------------------------------------------------------------
// Préparer une commande
// ---------------------------------------------------------------------------

class SupplierOrderScreen extends ConsumerStatefulWidget {
  const SupplierOrderScreen({super.key});

  @override
  ConsumerState<SupplierOrderScreen> createState() => _SupplierOrderScreenState();
}

class _SupplierOrderScreenState extends ConsumerState<SupplierOrderScreen> {
  final _supplier = TextEditingController();
  final _fees = TextEditingController();

  /// Clé : l'identifiant du produit, ou une clé provisoire pour un nouveau produit.
  final Map<String, OrderDraftLine> lines = {};
  int _newCount = 0;
  String? destShopId;
  bool prefilled = false;
  bool busy = false;

  @override
  void dispose() {
    _supplier.dispose();
    _fees.dispose();
    super.dispose();
  }

  /// Le prix d'achat proposé est le coût moyen actuel, arrondi au centime.
  OrderDraftLine _lineFor(Product p, int qty) {
    final cost = (p.avgCost * 100).round() / 100;
    return OrderDraftLine(product: p, qty: qty, unitCost: cost > 0 ? cost : null);
  }

  void _prefill(List<StockAlert>? alerts, Map<String, Product>? products) {
    if (prefilled || alerts == null || products == null) return;
    prefilled = true;
    for (final a in alerts) {
      final p = products[a.productId];
      if (p != null) lines.putIfAbsent(p.id, () => _lineFor(p, 10));
    }
  }

  Future<void> _addFromCatalog({DemandedProduct? demand}) async {
    final p = await pickProduct(context);
    if (p == null || !mounted) return;
    setState(() {
      final existing = lines[p.id];
      if (demand == null) {
        lines[p.id] = existing ?? _lineFor(p, 5);
        return;
      }
      final line = existing == null ? _lineFor(p, demand.qty) : existing.copyWith(qty: existing.qty + demand.qty);
      lines[p.id] = line.copyWith(demandedIds: {...line.demandedIds, demand.id});
    });
  }

  /// Sans `key`, ajoute une ligne ; avec, corrige le nouveau produit déjà dans la commande.
  Future<void> _editNewProduct({String? key, DemandedProduct? demand}) async {
    final draft = lines[key] ??
        OrderDraftLine(
          product: Product(
              id: '', name: demand?.name ?? '', reference: '', engine: '', brand: '', category: '', price: 0, avgCost: 0, totalQty: 0),
          qty: demand?.qty ?? 5,
          demandedIds: {if (demand != null) demand.id},
        );
    final line = await Navigator.of(context)
        .push<OrderDraftLine>(MaterialPageRoute(builder: (_) => ProductFormScreen.forOrder(draft: draft)));
    if (line == null || !mounted) return;
    setState(() => lines[key ?? 'nouveau-${_newCount++}'] = line);
  }

  Future<void> _addDemand(DemandedProduct d) async {
    final isNew = await showDialog<bool>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('${d.name} × ${d.qty}'),
        children: [
          ListTile(
            leading: const Icon(Icons.inventory_2_outlined),
            title: const Text('Produit du catalogue'),
            subtitle: const Text('La pièce existe déjà, peut-être sous un autre nom'),
            onTap: () => Navigator.pop(ctx, false),
          ),
          ListTile(
            leading: const Icon(Icons.add_box_outlined),
            title: const Text('Nouveau produit'),
            subtitle: const Text('Indiquez son prix d’achat et son prix de vente'),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (isNew == null || !mounted) return;
    await (isNew ? _editNewProduct(demand: d) : _addFromCatalog(demand: d));
  }

  Future<void> _send(double fees, double fixedCharges, double stockValue) async {
    setState(() => busy = true);
    final ok = await runAction(
      context,
      () => ref.read(repositoryProvider).createSupplierOrder(
            supplier: _supplier.text.trim(),
            destShopId: destShopId!,
            lines: lines.values.toList(),
            fees: fees,
            fixedCharges: fixedCharges,
            stockValue: stockValue,
            uid: ref.read(meProvider).id,
          ),
      success: 'Commande enregistrée.',
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) context.go('/owner/orders');
  }

  @override
  Widget build(BuildContext context) {
    final alerts = ref.watch(stockAlertsProvider);
    final products = ref.watch(productsProvider);
    final stock = ref.watch(stockProvider(null));
    final charges = ref.watch(fixedChargesProvider);
    final demanded = ref.watch(openDemandedProvider).valueOrNull ?? const <DemandedProduct>[];
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final names = ref.watch(shopNamesProvider);

    final byId = products.hasValue ? {for (final p in products.value!) p.id: p} : null;
    _prefill(alerts.valueOrNull, byId);
    // Le prix de vente suit le catalogue tant que la commande n'est pas envoyée.
    for (final e in lines.entries.toList()) {
      final p = byId?[e.key];
      if (p != null) lines[e.key] = e.value.copyWith(product: p);
    }

    final served = {for (final l in lines.values) ...l.demandedIds};
    final waiting = demanded.where((d) => !served.contains(d.id)).toList();
    final missing = lines.values.where((l) => !l.hasCost).length;

    final feesText = _fees.text.trim();
    final fees = feesText.isEmpty ? 0.0 : parseAmount(feesText);
    final feesOk = fees != null && fees >= 0;

    // Sans les charges ou le stock, la part des charges serait fausse, et elle est figée à l'envoi.
    final ready = products.hasValue && stock.hasValue && charges.hasValue;
    final failed = products.hasError || stock.hasError || charges.hasError;
    final fixedCharges = (charges.valueOrNull ?? const <FixedCharge>[]).fold<double>(0, (s, c) => s + c.amount);
    final stockValue = stockValueOf(
        products.valueOrNull ?? const <Product>[], qtyByProductOf(stock.valueOrNull ?? const <StockLevel>[]));
    final result = computeOrderProfit(
      lines: lines.values.where((l) => l.hasCost).map((l) => l.toEstimate()),
      fees: feesOk ? fees : 0,
      fixedCharges: fixedCharges,
      stockValue: stockValue,
    );

    return Scaffold(
      appBar: appBar('Préparer une commande', subtitle: 'Proposée à partir des ruptures et des demandes'),
      body: PageBody(maxWidth: 760, children: [
        const SectionTitle('Produits à commander'),
        if (lines.isEmpty) const EmptyState('Aucun produit pour l’instant.'),
        for (final e in lines.entries)
          _DraftLineCard(
            key: ValueKey(e.key),
            line: e.value,
            onChanged: (l) => setState(() => lines[e.key] = l),
            onRemove: () => setState(() => lines.remove(e.key)),
            onEdit: e.value.isNew
                ? () => _editNewProduct(key: e.key)
                : () => showSetPriceDialog(context, ref, e.value.product),
          ),
        Wrap(spacing: 12, runSpacing: 12, children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Produit du catalogue'),
            onPressed: _addFromCatalog,
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.add_box_outlined),
            label: const Text('Nouveau produit'),
            onPressed: _editNewProduct,
          ),
        ]),
        if (waiting.isNotEmpty) ...[
          const SectionTitle('Demandés par des clients'),
          for (final d in waiting)
            AppCard(
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${d.name} × ${d.qty}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${d.details} · ${names[d.shopId] ?? ''} · noté par ${d.createdByName}',
                        style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                  ]),
                ),
                TextButton(onPressed: () => _addDemand(d), child: const Text('Ajouter')),
              ]),
            ),
        ],
        const SectionTitle('Livraison'),
        TextField(controller: _supplier, decoration: const InputDecoration(labelText: 'Fournisseur')),
        DropdownButtonFormField<String>(
          value: destShopId,
          decoration: const InputDecoration(labelText: 'Boutique de destination'),
          items: [for (final s in shops) DropdownMenuItem(value: s.id, child: Text(s.name))],
          onChanged: (v) => setState(() => destShopId = v),
        ),
        TextField(
          controller: _fees,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Frais de commande (facultatif)',
            hintText: 'Transport, douane…',
            suffixText: 'USD',
            errorText: feesOk ? null : 'Montant incorrect',
          ),
          onChanged: (_) => setState(() {}),
        ),
        if (feesOk && fees > 0)
          const InfoNote(
              text: 'Une fois ces frais payés, notez-les aussi dans Dépenses : '
                  'le bénéfice du tableau de bord ne les compte pas tout seul.'),
        const SectionTitle('Bénéfice de la commande'),
        if (failed)
          const InfoNote(text: 'Les charges ou le stock n’ont pas pu être lus. Vérifiez la connexion.', tone: Tone.danger)
        else if (!ready)
          const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
        else
          OrderProfitCard(result: result, fixedCharges: fixedCharges),
        if (missing > 0)
          InfoNote(
            text: missing == 1
                ? 'Un produit n’a pas de prix d’achat : il n’est pas compté. Indiquez-le pour envoyer la commande.'
                : '$missing produits n’ont pas de prix d’achat : ils ne sont pas comptés. Indiquez-les pour envoyer la commande.',
            tone: Tone.warning,
          ),
        const InfoNote(text: 'À la réception, le magasinier valide l’entrée de stock dans la boutique de destination.'),
        FilledButton(
          onPressed: busy || !ready || failed || !feesOk || destShopId == null || lines.isEmpty || missing > 0
              ? null
              : () => _send(fees, fixedCharges, stockValue),
          child: const Text('Envoyer la commande'),
        ),
      ]),
    );
  }
}

class _DraftLineCard extends StatelessWidget {
  const _DraftLineCard(
      {super.key, required this.line, required this.onChanged, required this.onRemove, required this.onEdit});

  final OrderDraftLine line;
  final ValueChanged<OrderDraftLine> onChanged;
  final VoidCallback onRemove;

  /// Nouveau produit : rouvre la fiche. Produit du catalogue : change son prix de vente.
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final profit = line.toEstimate().profit;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(line.product.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (line.isNew) const Tag('Nouveau'),
            ]),
          ),
          IconButton(
            tooltip: 'Moins',
            onPressed: () => line.qty <= 1 ? onRemove() : onChanged(line.copyWith(qty: line.qty - 1)),
            icon: const Icon(Icons.remove_circle_outline),
          ),
          Text('${line.qty}', style: const TextStyle(fontWeight: FontWeight.w700)),
          IconButton(
            tooltip: 'Plus',
            onPressed: () => onChanged(line.copyWith(qty: line.qty + 1)),
            icon: const Icon(Icons.add_circle_outline),
          ),
          IconButton(
            tooltip: 'Retirer de la commande',
            onPressed: onRemove,
            icon: const Icon(Icons.close, color: AppColors.muted),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 6, right: 8),
          child: Wrap(spacing: 16, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(
              width: 150,
              child: TextFormField(
                // Corriger la fiche d'un nouveau produit peut changer son prix d'achat.
                key: ValueKey(line.isNew ? line.product : null),
                initialValue: amountInput(line.unitCost),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Prix d’achat',
                  suffixText: 'USD',
                  isDense: true,
                  errorText: line.hasCost ? null : 'Obligatoire',
                ),
                onChanged: (v) => onChanged(line.withCost(parseAmount(v))),
              ),
            ),
            TextButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: Text('Vente ${usd(line.product.price)}'),
            ),
            if (line.hasCost)
              Text(
                profit < 0 ? 'Perte ${usd(-profit)}' : 'Bénéfice ${usd(profit)}',
                style: TextStyle(fontWeight: FontWeight.w700, color: _profitColor(profit)),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Du prix d'achat au bénéfice après charges. Toujours « prévu » : le bénéfice réel se lit
/// sur le tableau de bord, une fois les pièces vendues.
class OrderProfitCard extends StatelessWidget {
  const OrderProfitCard({super.key, required this.result, required this.fixedCharges});

  final OrderProfit result;
  final double fixedCharges;

  @override
  Widget build(BuildContext context) {
    final r = result;
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ValueRow('Ventes prévues', usd(r.sales)),
        ValueRow('Achats', usd(-r.purchases)),
        ValueRow('Bénéfice prévu', usd(r.profit), bold: true, valueColor: _profitColor(r.profit)),
        const Divider(height: 20),
        if (r.fees > 0) ValueRow('Frais de commande', usd(-r.fees)),
        ValueRow('Part des charges fixes', usd(-r.chargesShare)),
        ValueRow('Bénéfice prévu après charges', usd(r.afterCharges),
            bold: true, valueColor: _profitColor(r.afterCharges)),
        const SizedBox(height: 8),
        Text(
          fixedCharges <= 0
              ? 'Aucune charge fixe n’est enregistrée : ajoutez les loyers et les salaires dans Charges fixes.'
              : 'Si tout est vendu au prix indiqué. Les charges fixes du mois (loyers, salaires…) font '
                  '${usd(fixedCharges)} ; la commande en porte ${percent(r.chargesShare / fixedCharges)}, '
                  'selon son poids dans le stock.',
          style: const TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Commandes envoyées
// ---------------------------------------------------------------------------

OrderProfit _profitOf(OrderEstimate e) =>
    computeOrderProfit(lines: e.lines, fees: e.fees, fixedCharges: e.fixedCharges, stockValue: e.stockValue);

String _supplierOf(SupplierOrder o) => o.supplier.isEmpty ? 'Fournisseur non précisé' : o.supplier;

Widget _statusTag(SupplierOrder o) =>
    Tag(o.status == 'received' ? 'Reçue' : 'En cours', tone: o.status == 'received' ? Tone.success : Tone.warning);

class SupplierOrdersListScreen extends ConsumerWidget {
  const SupplierOrdersListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(supplierOrdersProvider);
    final estimates = ref.watch(supplierOrderEstimatesProvider);
    final names = ref.watch(shopNamesProvider);

    Widget profit(SupplierOrder o) {
      final e = estimates.valueOrNull?[o.id];
      if (e == null) {
        return Text(
          estimates.hasValue ? 'Bénéfice non calculé' : (estimates.hasError ? 'Bénéfice illisible pour le moment' : '…'),
          style: const TextStyle(color: AppColors.muted, fontSize: 13),
        );
      }
      final r = _profitOf(e);
      return Column(children: [
        ValueRow('Bénéfice prévu', usd(r.profit), valueColor: _profitColor(r.profit)),
        ValueRow('Après charges', usd(r.afterCharges), valueColor: _profitColor(r.afterCharges)),
      ]);
    }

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
              onTap: () => context.push('/owner/orders/${o.id}'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(_supplierOf(o), style: const TextStyle(fontWeight: FontWeight.w700))),
                  _statusTag(o),
                ]),
                Text('${names[o.destShopId] ?? ''} · ${day(o.createdAt)}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                const SizedBox(height: 6),
                Text(o.lines.map((l) => '${l.name} × ${l.qty}').join(' · ')),
                const Divider(height: 18),
                profit(o),
              ]),
            ),
        ]),
      ),
    );
  }
}

class SupplierOrderDetailScreen extends ConsumerWidget {
  const SupplierOrderDetailScreen({super.key, required this.orderId});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(supplierOrdersProvider);
    final estimates = ref.watch(supplierOrderEstimatesProvider);
    final names = ref.watch(shopNamesProvider);
    final order = orders.valueOrNull?.where((o) => o.id == orderId).firstOrNull;

    return Scaffold(
      appBar: appBar(order == null ? 'Commande' : _supplierOf(order),
          subtitle: order == null ? null : '${names[order.destShopId] ?? ''} · ${day(order.createdAt)}'),
      body: AsyncView(
        value: orders,
        builder: (_) {
          if (order == null) return const EmptyState('Cette commande est introuvable.');
          return AsyncView(
            value: estimates,
            builder: (all) {
              final e = all[orderId];
              return PageBody(maxWidth: 760, children: [
                Align(alignment: Alignment.centerLeft, child: _statusTag(order)),
                const SectionTitle('Bénéfice de la commande'),
                if (e == null)
                  const InfoNote(
                      text: 'Bénéfice non calculé : les prix d’achat de cette commande n’ont pas été enregistrés.')
                else ...[
                  OrderProfitCard(result: _profitOf(e), fixedCharges: e.fixedCharges),
                  const InfoNote(
                      text: 'Calculé avec les prix et les charges du jour de la commande. '
                          'Le bénéfice réel se lit sur le tableau de bord, une fois les pièces vendues.'),
                ],
                const SectionTitle('Produits commandés'),
                if (e == null)
                  for (final l in order.lines) AppCard(child: ValueRow(l.name, '× ${l.qty}'))
                else
                  for (final l in e.lines)
                    AppCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('${l.name} × ${l.qty}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('Achat ${usd(l.unitCost)} · Vente ${usd(l.salePrice)}',
                            style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                        ValueRow(l.profit < 0 ? 'Perte prévue' : 'Bénéfice prévu', usd(l.profit),
                            valueColor: _profitColor(l.profit)),
                      ]),
                    ),
              ]);
            },
          );
        },
      ),
    );
  }
}
