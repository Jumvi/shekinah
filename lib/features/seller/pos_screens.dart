import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/discount.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../../core/currency.dart';

// ---------------------------------------------------------------------------
// Panier
// ---------------------------------------------------------------------------

class CartLine {
  const CartLine(this.product, this.qty, {this.price});
  final Product product;
  final int qty;

  /// Prix négocié, ou null au prix catalogue.
  final double? price;

  double get unitPrice => price == null || price! > product.price ? product.price : price!;
  double get total => unitPrice * qty;
  double get discount => (product.price - unitPrice) * qty;

  SaleLine toSaleLine() =>
      SaleLine(productId: product.id, name: product.name, qty: qty, unitPrice: unitPrice, listPrice: product.price);
}

class CartNotifier extends Notifier<Map<String, CartLine>> {
  @override
  Map<String, CartLine> build() => {};

  void add(Product p) {
    final current = state[p.id]?.qty ?? 0;
    state = {...state, p.id: CartLine(p, current + 1, price: state[p.id]?.price)};
  }

  void setQty(String productId, int qty) {
    final line = state[productId];
    if (line == null) return;
    final next = {...state};
    if (qty <= 0) {
      next.remove(productId);
    } else {
      next[productId] = CartLine(line.product, qty, price: line.price);
    }
    state = next;
  }

  /// Prix négocié pour ce client ; null revient au prix catalogue.
  void setPrice(String productId, double? price) {
    final line = state[productId];
    if (line == null) return;
    final reduced = price != null && price < line.product.price;
    state = {...state, productId: CartLine(line.product, line.qty, price: reduced ? price : null)};
  }

  void clear() => state = {};
}

final cartProvider = NotifierProvider<CartNotifier, Map<String, CartLine>>(CartNotifier.new);

double cartTotal(Map<String, CartLine> cart) => cart.values.fold(0, (s, l) => s + l.total);
double cartDiscount(Map<String, CartLine> cart) => cart.values.fold(0, (s, l) => s + l.discount);
int cartPieces(Map<String, CartLine> cart) => cart.values.fold(0, (s, l) => s + l.qty);

// ---------------------------------------------------------------------------
// Caisse : catalogue + panier
// ---------------------------------------------------------------------------

class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends ConsumerState<PosScreen> {
  String query = '';
  String? category;

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    final products = ref.watch(productsProvider);
    final stock = ref.watch(stockProvider(me.shopId)).valueOrNull ?? const <StockLevel>[];
    final catalog = ref.watch(catalogProvider).valueOrNull;
    final cart = ref.watch(cartProvider);
    final here = {for (final s in stock) s.productId: s.qty};

    final list = AsyncView(
      value: products,
      builder: (all) {
        final q = query.toLowerCase();
        final filtered = all.where((p) {
          if (category != null && p.category != category) return false;
          return q.isEmpty || '${p.name} ${p.reference} ${p.brand} ${p.engine}'.toLowerCase().contains(q);
        }).toList();
        return ListView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, context.isPhone && cart.isNotEmpty ? 110 : 24),
          children: [
            TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Nom, engin, marque ou référence'),
              onChanged: (v) => setState(() => query = v),
            ),
            const SizedBox(height: 12),
            ChoiceRow<String?>(
              options: [null, ...?catalog?.categories],
              selected: category,
              label: (c) => c ?? 'Tout',
              onSelected: (c) => setState(() => category = c),
            ),
            const SizedBox(height: 12),
            if (filtered.isEmpty) const EmptyState('Aucune pièce trouvée.'),
            for (final p in filtered)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _PosTile(
                  product: p,
                  qtyHere: here[p.id] ?? 0,
                  inCart: cart[p.id]?.qty ?? 0,
                  onAdd: () {
                    final available = here[p.id] ?? 0;
                    if ((cart[p.id]?.qty ?? 0) >= available) {
                      showElsewhereSheet(context, p);
                    } else {
                      ref.read(cartProvider.notifier).add(p);
                    }
                  },
                  onElsewhere: () => showElsewhereSheet(context, p),
                ),
              ),
          ],
        );
      },
    );

    return Scaffold(
      appBar: appBar('Caisse', subtitle: '${me.name} · ${names[me.shopId] ?? ''}', actions: const [CurrencyToggle()]),
      body: context.isPhone
          ? list
          : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: list),
              const VerticalDivider(width: 1),
              SizedBox(
                width: context.isDesktop ? 400 : 340,
                child: CartPanel(onCheckout: () => context.go('/seller/checkout')),
              ),
            ]),
      bottomSheet: context.isPhone && cart.isNotEmpty ? const _CartBar() : null,
    );
  }
}

class _PosTile extends StatelessWidget {
  const _PosTile({required this.product, required this.qtyHere, required this.inCart, required this.onAdd, required this.onElsewhere});

  final Product product;
  final int qtyHere;
  final int inCart;
  final VoidCallback onAdd;
  final VoidCallback onElsewhere;

  @override
  Widget build(BuildContext context) {
    final out = qtyHere <= 0;
    return AppCard(
      padding: const EdgeInsets.all(12),
      onTap: onAdd,
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: out ? AppColors.dangerSoft : AppColors.accentSoft,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(out ? Icons.remove_shopping_cart_outlined : Icons.add, color: out ? AppColors.danger : AppColors.accentDark),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(product.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(product.subtitle, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(money(product.price), style: const TextStyle(fontWeight: FontWeight.w600)),
          if (out)
            InkWell(
              onTap: onElsewhere,
              child: const Text('0 ici · voir ailleurs', style: TextStyle(color: AppColors.danger, fontSize: 12)),
            )
          else
            Text(inCart > 0 ? '$qtyHere ici · $inCart au panier' : '$qtyHere ici',
                style: TextStyle(fontSize: 12, color: inCart > 0 ? AppColors.success : AppColors.muted)),
        ]),
      ]),
    );
  }
}

class _CartBar extends ConsumerWidget {
  const _CartBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    final rate = ref.watch(usdToCdfProvider);
    final total = cartTotal(cart);
    return Material(
      color: AppColors.navy,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Panier : ${cartPieces(cart)} pièces', style: const TextStyle(color: Color(0xFFC9D3E3), fontSize: 12)),
                Text('${money(total)} · ${DisplayCurrency.dollars ? cdf(total, rate) : usd(total)}',
                    style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
              ]),
            ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(130, 44)),
              onPressed: () => context.go('/seller/checkout'),
              child: const Text('Encaisser'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Panier affiché à droite du catalogue sur tablette et ordinateur, et sur la page d'encaissement.
class CartPanel extends ConsumerWidget {
  const CartPanel({super.key, this.onCheckout});

  final VoidCallback? onCheckout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    final rate = ref.watch(usdToCdfProvider);
    final notifier = ref.read(cartProvider.notifier);
    final total = cartTotal(cart);
    return Material(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Panier · ${cartPieces(cart)} pièces', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Expanded(
          child: cart.isEmpty
              ? const EmptyState('Touchez une pièce pour l’ajouter.')
              : ListView(children: [
                  for (final l in cart.values)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l.product.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      onTap: () => _editPrice(context, notifier, l),
                      subtitle: Text.rich(TextSpan(children: [
                        TextSpan(text: '${l.qty} × '),
                        if (l.discount > 0)
                          TextSpan(
                              text: '${money(l.product.price)} ',
                              style: const TextStyle(decoration: TextDecoration.lineThrough, color: AppColors.muted)),
                        TextSpan(
                            text: money(l.unitPrice),
                            style: l.discount > 0 ? const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600) : null),
                        if (l.discount <= 0)
                          const TextSpan(text: ' · réduire', style: TextStyle(color: AppColors.info)),
                      ])),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => notifier.setQty(l.product.id, l.qty - 1),
                        ),
                        Text(money(l.total), style: const TextStyle(fontWeight: FontWeight.w600)),
                      ]),
                    ),
                ]),
        ),
        const Divider(),
        if (cartDiscount(cart) > 0) ValueRow('Réduction', money(-cartDiscount(cart)), valueColor: AppColors.warning),
        ValueRow('Total', money(total), bold: true),
        if (DisplayCurrency.dollars)
          ValueRow('En francs congolais', cdf(total, rate), valueColor: AppColors.muted)
        else
          ValueRow('En dollars', usd(total), valueColor: AppColors.muted),
        if (onCheckout != null) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: cart.isEmpty ? null : onCheckout, child: const Text('Encaisser')),
        ],
        ]),
      ),
    );
  }
}

Future<void> _editPrice(BuildContext context, CartNotifier notifier, CartLine line) async {
  final price = await showDialog<double>(context: context, builder: (_) => _PriceDialog(line: line));
  if (price != null) notifier.setPrice(line.product.id, price);
}

/// Réduction sur une ligne du panier ; le motif est demandé au paiement.
class _PriceDialog extends StatefulWidget {
  const _PriceDialog({required this.line});
  final CartLine line;

  @override
  State<_PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<_PriceDialog> {
  late final _price = TextEditingController(text: amountInput(widget.line.unitPrice));

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.line.product.price;
    final price = ((parseAmount(_price.text) ?? 0) * 100).round() / 100;
    final valid = price > 0 && price <= catalog;
    return AlertDialog(
      title: const Text('Prix pour ce client'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${widget.line.product.name} × ${widget.line.qty}', style: const TextStyle(fontWeight: FontWeight.w600)),
            ValueRow('Prix catalogue', money(catalog)),
            TextField(
              controller: _price,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Prix par pièce',
                suffixText: 'USD',
                errorText: price > catalog ? 'Pas plus que le prix catalogue' : null,
                helperText: valid && price < catalog ? 'Réduction : ${money((catalog - price) * widget.line.qty)}' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            const InfoNote(text: 'Le propriétaire voit chaque réduction. Vous indiquerez le motif au paiement.'),
          ]),
        ),
      ),
      actions: [
        if (widget.line.discount > 0)
          TextButton(onPressed: () => Navigator.pop(context, catalog), child: const Text('Prix catalogue')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(onPressed: valid ? () => Navigator.pop(context, price) : null, child: const Text('Appliquer')),
      ],
    );
  }
}

/// Disponibilité d'une pièce dans les autres boutiques du groupe.
Future<void> showElsewhereSheet(BuildContext context, Product product) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => _ElsewhereSheet(product: product),
  );
}

class _ElsewhereSheet extends ConsumerWidget {
  const _ElsewhereSheet({required this.product});
  final Product product;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    final stock = ref.watch(stockForProductProvider(product.id));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(product.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Text('Prix : ${money(product.price)} dans toutes les boutiques.', style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          AsyncView(
            value: stock,
            builder: (levels) {
              final sorted = [...levels]..sort((a, b) => b.qty.compareTo(a.qty));
              return Column(children: [
                for (final l in sorted)
                  ValueRow(
                    '${names[l.shopId] ?? l.shopId}${l.shopId == me.shopId ? ' (ici)' : ''}',
                    l.qty > 0 ? '${l.qty} en stock' : '0',
                    valueColor: l.qty > 0 ? AppColors.success : AppColors.danger,
                  ),
              ]);
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () {
              Navigator.pop(context);
              context.push('/seller/demanded', extra: product.name);
            },
            child: const Text('Noter comme produit demandé'),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Encaissement
// ---------------------------------------------------------------------------

class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({super.key});

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  PaymentMode mode = PaymentMode.cash;
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  DateTime? dueDate;
  String? reason;
  final _otherReason = TextEditingController();

  @override
  void dispose() {
    _otherReason.dispose();
    _customer.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final cart = ref.watch(cartProvider);
    final names = ref.watch(shopNamesProvider);
    final debtReady = mode != PaymentMode.debt || _customer.text.trim().isNotEmpty;
    final discount = cartDiscount(cart);
    final discountReason = reason == otherDiscountReason ? _otherReason.text.trim() : (reason ?? '');
    final discountReady = discount <= 0 || discountReason.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.go('/seller')),
        title: Text('Paiement · ${names[me.shopId] ?? ''}'),
      ),
      body: PageBody(maxWidth: 640, children: [
        SizedBox(height: 320, child: Card(clipBehavior: Clip.antiAlias, child: const CartPanel())),
        if (discount > 0) ...[
          SectionTitle('Motif de la réduction de ${money(discount)}'),
          ChoiceRow<String?>(
            options: discountReasons,
            selected: reason,
            label: (r) => r!,
            onSelected: (r) => setState(() => reason = r),
          ),
          if (reason == otherDiscountReason)
            TextField(
              controller: _otherReason,
              decoration: const InputDecoration(labelText: 'Précisez le motif'),
              onChanged: (_) => setState(() {}),
            ),
          const InfoNote(text: 'Le propriétaire est informé de cette réduction.'),
        ],
        const SectionTitle('Mode de paiement'),
        ChoiceRow<PaymentMode>(
          options: PaymentMode.values,
          selected: mode,
          label: paymentModeLabel,
          onSelected: (m) => setState(() => mode = m),
        ),
        if (mode == PaymentMode.debt)
          const InfoNote(text: 'Une dette n’est enregistrée qu’après confirmation du propriétaire.', tone: Tone.warning),
        TextField(
          controller: _customer,
          decoration: InputDecoration(labelText: mode == PaymentMode.debt ? 'Nom du client (obligatoire)' : 'Client (facultatif)'),
          onChanged: (_) => setState(() {}),
        ),
        TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone du client')),
        if (mode == PaymentMode.debt)
          OutlinedButton.icon(
            icon: const Icon(Icons.event),
            label: Text(dueDate == null ? 'Date de remboursement prévue' : 'Remboursement : ${day(dueDate)}'),
            onPressed: () async {
              final now = DateTime.now();
              final d = await showDatePicker(context: context, initialDate: now.add(const Duration(days: 7)), firstDate: now, lastDate: now.add(const Duration(days: 365)));
              if (d != null) setState(() => dueDate = d);
            },
          ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.success, foregroundColor: Colors.white),
          onPressed: cart.isEmpty || !debtReady || !discountReady
              ? null
              : () {
                  final lines = [for (final l in cart.values) l.toSaleLine()];
                  runOffline(
                    context,
                    () => ref.read(repositoryProvider).createSale(
                          seller: me,
                          lines: lines,
                          mode: mode,
                          customerName: _customer.text.trim(),
                          customerPhone: _phone.text.trim(),
                          dueDate: dueDate,
                          discountReason: discount > 0 ? discountReason : null,
                        ),
                    success: mode == PaymentMode.debt
                        ? 'Dette envoyée au propriétaire pour confirmation.'
                        : 'Vente enregistrée : ${money(cartTotal(cart))}.',
                  );
                  ref.read(cartProvider.notifier).clear();
                  context.go('/seller');
                },
          child: Text(mode == PaymentMode.debt ? 'Envoyer la dette au propriétaire' : 'Valider la vente'),
        ),
      ]),
    );
  }
}
