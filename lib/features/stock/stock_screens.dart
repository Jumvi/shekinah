import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/product_picker.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../owner/dashboard_screen.dart' show DashboardView;

// ---------------------------------------------------------------------------
// Accueil du gérant et du magasinier
// ---------------------------------------------------------------------------

class StockHomeScreen extends ConsumerWidget {
  const StockHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final shopId = me.shopId ?? '';
    final names = ref.watch(shopNamesProvider);
    final products = ref.watch(productsProvider).valueOrNull ?? const <Product>[];
    final stock = ref.watch(stockProvider(shopId)).valueOrNull ?? const <StockLevel>[];
    final incoming = ref.watch(incomingTransfersProvider(shopId)).valueOrNull ?? const <Transfer>[];
    final orders = ref.watch(pendingOrdersForShopProvider(shopId)).valueOrNull ?? const <SupplierOrder>[];
    final here = {for (final s in stock) s.productId: s.qty};

    Widget tile(String title, String subtitle, IconData icon, Color color, String path) => AppCard(
          onTap: () => context.push(path),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(height: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(subtitle, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ]),
        );

    final authorized = <Widget>[
      if (me.can(ManagerPermission.dashboard))
        ListTile(
          title: const Text('Tableau de bord de la boutique'),
          subtitle: const Text('Ventes, dépenses et bénéfice'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/stock/dashboard'),
        ),
      if (me.can(ManagerPermission.attendance))
        ListTile(
          title: const Text('Présences de l’équipe'),
          subtitle: const Text('Pointages, retards et corrections'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/stock/team'),
        ),
      if (me.can(ManagerPermission.createProduct))
        ListTile(
          title: const Text('Proposer un produit'),
          subtitle: const Text('Envoyé au propriétaire pour validation'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/stock/propose'),
        ),
      if (me.can(ManagerPermission.setPrice))
        const ListTile(
          title: Text('Proposer un prix'),
          subtitle: Text('Touchez un produit de la liste ci-dessous'),
        ),
    ];

    return Scaffold(
      appBar: appBar('Stock de la boutique', subtitle: '${me.name} · ${roleLabel(me.role)} · ${names[shopId] ?? ''}', actions: [
        IconButton(tooltip: 'Mes demandes', icon: const Icon(Icons.fact_check_outlined), onPressed: () => context.push('/stock/requests')),
        IconButton(tooltip: 'Se déconnecter', icon: const Icon(Icons.logout), onPressed: ref.watch(signOutProvider)),
      ]),
      body: PageBody(children: [
        // Un super admin change de boutique avec sa vue.
        if (!me.isAdmin && me.shopIds.length > 1)
          ChoiceRow<String>(
            options: me.shopIds,
            selected: shopId,
            label: (id) => names[id] ?? '',
            onSelected: (id) => runOffline(context, () => ref.read(repositoryProvider).openShop(me.id, id),
                success: 'Boutique ouverte : ${names[id] ?? ''}.'),
          ),
        AdaptiveGrid(minItemWidth: 150, children: [
          tile('Entrée de stock', 'Commande reçue', Icons.move_to_inbox_outlined, AppColors.success, '/stock/entry'),
          tile('Transfert', 'Vers une autre boutique', Icons.swap_horiz, AppColors.info, '/stock/transfer'),
          tile('Pièce abîmée', 'Retirer du stock', Icons.report_gmailerrorred, AppColors.danger, '/stock/damaged'),
          tile('Dépense', 'De la boutique', Icons.receipt_long_outlined, AppColors.accentDark, '/stock/expense'),
        ]),
        for (final o in orders)
          InfoNote(
            text: 'Commande ${o.supplier.isEmpty ? '' : 'de ${o.supplier} '}à réceptionner : ${o.lines.length} produits',
            tone: Tone.warning,
            onTap: () => context.push('/stock/entry'),
          ),
        if (incoming.isNotEmpty) ...[
          const SectionTitle('Transferts à réceptionner'),
          for (final t in incoming)
            AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Depuis ${names[t.fromShopId] ?? ''} · ${day(t.createdAt)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(t.lines.map((l) => '${l.name} × ${l.qty}').join(' · ')),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () => runAction(
                    context,
                    () => ref.read(repositoryProvider).receiveTransfer(t.id, me.id),
                    success: 'Réception confirmée : le stock est mis à jour.',
                  ),
                  child: const Text('Confirmer la réception'),
                ),
              ]),
            ),
        ],
        if (authorized.isNotEmpty) ...[
          const SectionTitle('Fonctions autorisées par le propriétaire'),
          Card(child: Column(children: authorized)),
        ],
        SectionTitle('Stock de ${names[shopId] ?? 'la boutique'}'),
        Card(
          child: Column(children: [
            for (final p in products)
              ListTile(
                title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(p.subtitle),
                trailing: Text(
                  (here[p.id] ?? 0) <= 0 ? 'Rupture' : '${here[p.id]} en stock',
                  style: TextStyle(
                    color: (here[p.id] ?? 0) <= 0 ? AppColors.danger : ((here[p.id] ?? 0) <= 3 ? AppColors.warning : AppColors.muted),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () => context.push('/stock/product/${p.id}'),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Prix proposé par un gérant autorisé : validé par le propriétaire.
Future<void> proposePrice(BuildContext context, WidgetRef ref, UserProfile me, Product p) async {
  final c = TextEditingController(text: p.price.toStringAsFixed(2));
  final price = await showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Proposer un prix · ${p.name}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        ValueRow('Prix actuel', usd(p.price)),
        TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Prix proposé', suffixText: 'USD'),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(ctx, parseAmount(c.text)), child: const Text('Envoyer')),
      ],
    ),
  );
  if (price == null || price <= 0 || !context.mounted) return;
  runOffline(
    context,
    () => ref.read(repositoryProvider).createRequest(
          by: me,
          type: 'manager_change',
          summary: 'Nouveau prix : ${p.name} · ${usd(price)}',
          payload: {'action': 'setPrice', 'permission': ManagerPermission.setPrice, 'productId': p.id, 'price': price},
        ),
    success: 'Proposition envoyée au propriétaire.',
  );
}

// ---------------------------------------------------------------------------
// Lignes produit + quantité (+ coût) réutilisées par l'entrée et le transfert
// ---------------------------------------------------------------------------

class _LinesEditor extends StatelessWidget {
  const _LinesEditor({required this.lines, required this.onChanged, this.withCost = false, this.source});

  final List<QtyLine> lines;
  final ValueChanged<List<QtyLine>> onChanged;
  final bool withCost;

  /// Commande d'où viennent les lignes : en changer remet les prix affichés à jour.
  final String? source;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < lines.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AppCard(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
              SizedBox(
                width: context.isPhone ? double.infinity : 240,
                child: Text(lines[i].name, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              IconButton(
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: () {
                  final next = [...lines];
                  if (lines[i].qty <= 1) {
                    next.removeAt(i);
                  } else {
                    next[i] = lines[i].copyWith(qty: lines[i].qty - 1);
                  }
                  onChanged(next);
                },
              ),
              Text('${lines[i].qty}', style: const TextStyle(fontWeight: FontWeight.w700)),
              IconButton(
                icon: const Icon(Icons.add_circle_outline),
                onPressed: () => onChanged([...lines]..[i] = lines[i].copyWith(qty: lines[i].qty + 1)),
              ),
              if (withCost)
                SizedBox(
                  width: 150,
                  child: TextFormField(
                    key: ValueKey('$source/${lines[i].productId}'),
                    initialValue: amountInput(lines[i].unitCost),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Coût d’achat', suffixText: 'USD', isDense: true),
                    onChanged: (v) {
                      final cost = parseAmount(v);
                      if (cost != null) onChanged([...lines]..[i] = lines[i].copyWith(unitCost: cost));
                    },
                  ),
                ),
            ]),
          ),
        ),
      OutlinedButton.icon(
        icon: const Icon(Icons.add),
        label: const Text('Ajouter un produit'),
        onPressed: () async {
          final p = await pickProduct(context);
          if (p == null) return;
          final existing = lines.indexWhere((l) => l.productId == p.id);
          if (existing >= 0) {
            onChanged([...lines]..[existing] = lines[existing].copyWith(qty: lines[existing].qty + 1));
          } else {
            onChanged([...lines, QtyLine(productId: p.id, name: p.name, qty: 1, unitCost: withCost && p.avgCost > 0 ? p.avgCost : null)]);
          }
        },
      ),
    ]);
  }
}

// ---------------------------------------------------------------------------
// Entrée de stock
// ---------------------------------------------------------------------------

class StockEntryScreen extends ConsumerStatefulWidget {
  const StockEntryScreen({super.key});

  @override
  ConsumerState<StockEntryScreen> createState() => _StockEntryScreenState();
}

class _StockEntryScreenState extends ConsumerState<StockEntryScreen> {
  SupplierOrder? order;
  List<QtyLine> lines = [];
  bool busy = false;

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    final orders = ref.watch(pendingOrdersForShopProvider(me.shopId ?? '')).valueOrNull ?? const <SupplierOrder>[];
    final missingCost = lines.any((l) => (l.unitCost ?? 0) <= 0);

    return Scaffold(
      appBar: appBar('Entrée de stock', subtitle: names[me.shopId]),
      body: PageBody(maxWidth: 760, children: [
        if (orders.isNotEmpty) ...[
          const SectionTitle('Commande reçue'),
          ChoiceRow<SupplierOrder?>(
            options: [null, ...orders],
            selected: order,
            label: (o) => o == null ? 'Entrée manuelle' : '${o.supplier.isEmpty ? 'Commande' : o.supplier} · ${day(o.createdAt)}',
            onSelected: (o) => setState(() {
              order = o;
              lines = o?.lines.map((l) => l.copyWith()).toList() ?? [];
            }),
          ),
        ],
        const SectionTitle('Pièces reçues'),
        _LinesEditor(lines: lines, withCost: true, source: order?.id, onChanged: (l) => setState(() => lines = l)),
        const InfoNote(
            text: 'Les quantités et les coûts d’achat mettent à jour le stock et le coût de revient. '
                'Corrigez-les si la facture est différente de la commande.'),
        if (lines.isNotEmpty && missingCost)
          const InfoNote(text: 'Indiquez le coût d’achat de chaque pièce.', tone: Tone.warning),
        FilledButton(
          onPressed: busy || lines.isEmpty || missingCost
              ? null
              : () {
                  runOffline(
                    context,
                    () => ref.read(repositoryProvider).createStockEntry(
                          shopId: me.shopId!,
                          uid: me.id,
                          lines: lines,
                          supplierOrderId: order?.id,
                        ),
                    success: 'Entrée de stock enregistrée.',
                  );
                  context.go('/stock');
                },
          child: const Text('Valider l’entrée'),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Transfert vers une autre boutique
// ---------------------------------------------------------------------------

class TransferScreen extends ConsumerStatefulWidget {
  const TransferScreen({super.key});

  @override
  ConsumerState<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends ConsumerState<TransferScreen> {
  String? toShopId;
  List<QtyLine> lines = [];

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final shops = (ref.watch(shopsProvider).valueOrNull ?? const <Shop>[]).where((s) => s.id != me.shopId).toList();
    final names = ref.watch(shopNamesProvider);
    return Scaffold(
      appBar: appBar('Transfert', subtitle: 'Depuis ${names[me.shopId] ?? ''}'),
      body: PageBody(maxWidth: 760, children: [
        DropdownButtonFormField<String>(
          value: toShopId,
          decoration: const InputDecoration(labelText: 'Vers la boutique'),
          items: [for (final s in shops) DropdownMenuItem(value: s.id, child: Text(s.name))],
          onChanged: (v) => setState(() => toShopId = v),
        ),
        const SectionTitle('Pièces envoyées'),
        _LinesEditor(lines: lines, onChanged: (l) => setState(() => lines = l)),
        const InfoNote(text: 'La boutique d’arrivée confirme la réception : le stock bouge alors dans les deux boutiques.'),
        FilledButton(
          onPressed: toShopId == null || lines.isEmpty
              ? null
              : () {
                  runOffline(
                    context,
                    () => ref.read(repositoryProvider).createTransfer(
                          fromShopId: me.shopId!,
                          toShopId: toShopId!,
                          uid: me.id,
                          lines: lines,
                        ),
                    success: 'Transfert envoyé.',
                  );
                  context.go('/stock');
                },
          child: const Text('Envoyer le transfert'),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Pièce abîmée
// ---------------------------------------------------------------------------

class DamagedScreen extends ConsumerStatefulWidget {
  const DamagedScreen({super.key});

  @override
  ConsumerState<DamagedScreen> createState() => _DamagedScreenState();
}

class _DamagedScreenState extends ConsumerState<DamagedScreen> {
  Product? product;
  int qty = 1;
  String reason = 'Cassée';
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: appBar('Pièce abîmée'),
      body: PageBody(maxWidth: 560, children: [
        OutlinedButton(
          onPressed: () async {
            final p = await pickProduct(context);
            if (p != null) setState(() => product = p);
          },
          child: Text(product?.name ?? 'Choisir la pièce'),
        ),
        Row(children: [
          const Text('Quantité'),
          const Spacer(),
          IconButton(onPressed: qty > 1 ? () => setState(() => qty--) : null, icon: const Icon(Icons.remove_circle_outline)),
          Text('$qty', style: const TextStyle(fontWeight: FontWeight.w700)),
          IconButton(onPressed: () => setState(() => qty++), icon: const Icon(Icons.add_circle_outline)),
        ]),
        const SectionTitle('Motif'),
        ChoiceRow<String>(
          options: const ['Cassée', 'Défaut d’usine', 'Rouillée', 'Autre'],
          selected: reason,
          label: (s) => s,
          onSelected: (s) => setState(() => reason = s),
        ),
        TextField(controller: _note, decoration: const InputDecoration(labelText: 'Précision (facultatif)')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.white),
          onPressed: product == null
              ? null
              : () {
                  runOffline(
                    context,
                    () => ref.read(repositoryProvider).createDamage(
                          shopId: me.shopId!,
                          uid: me.id,
                          productId: product!.id,
                          qty: qty,
                          reason: _note.text.trim().isEmpty ? reason : '$reason · ${_note.text.trim()}',
                        ),
                    success: 'Pièce retirée du stock.',
                  );
                  context.go('/stock');
                },
          child: const Text('Retirer du stock'),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Fonctions déléguées au gérant
// ---------------------------------------------------------------------------

class ProposeProductScreen extends ConsumerStatefulWidget {
  const ProposeProductScreen({super.key});

  @override
  ConsumerState<ProposeProductScreen> createState() => _ProposeProductScreenState();
}

class _ProposeProductScreenState extends ConsumerState<ProposeProductScreen> {
  final _name = TextEditingController();
  final _ref = TextEditingController();
  final _price = TextEditingController();
  String? engine;
  String? brand;
  String? category;

  @override
  void dispose() {
    _name.dispose();
    _ref.dispose();
    _price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    if (!me.can(ManagerPermission.createProduct)) {
      return Scaffold(appBar: appBar('Proposer un produit'), body: const EmptyState('Fonction non autorisée par le propriétaire.'));
    }
    final catalog = ref.watch(catalogProvider).valueOrNull ?? const Catalog(engines: [], brands: [], categories: []);
    final price = parseAmount(_price.text) ?? 0;
    final ready = engine != null && brand != null && category != null && _name.text.trim().isNotEmpty && price > 0;

    return Scaffold(
      appBar: appBar('Proposer un produit', subtitle: 'Validé par le propriétaire'),
      body: PageBody(maxWidth: 640, children: [
        const InfoNote(text: 'Votre proposition part chez le propriétaire et ne s’applique qu’après sa validation.', tone: Tone.warning),
        const SectionTitle('Engin'),
        ChoiceRow<String>(options: catalog.engines, selected: engine, label: (s) => s, onSelected: (s) => setState(() => engine = s)),
        const SectionTitle('Marque'),
        ChoiceRow<String>(options: catalog.brands, selected: brand, label: (s) => s, onSelected: (s) => setState(() => brand = s)),
        const SectionTitle('Catégorie'),
        ChoiceRow<String>(
            options: catalog.categories, selected: category, label: (s) => s, onSelected: (s) => setState(() => category = s)),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom du produit'), onChanged: (_) => setState(() {})),
        TextField(controller: _ref, decoration: const InputDecoration(labelText: 'Référence')),
        TextField(
          controller: _price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Prix proposé (toutes boutiques)', suffixText: 'USD'),
          onChanged: (_) => setState(() {}),
        ),
        FilledButton(
          onPressed: !ready
              ? null
              : () {
                  final p = Product(
                    id: '',
                    name: _name.text.trim(),
                    reference: _ref.text.trim(),
                    engine: engine!,
                    brand: brand!,
                    category: category!,
                    price: price,
                    avgCost: 0,
                    totalQty: 0,
                  );
                  runOffline(
                    context,
                    () => ref.read(repositoryProvider).createRequest(
                          by: me,
                          type: 'manager_change',
                          summary: 'Nouveau produit : ${p.name}',
                          payload: {'action': 'createProduct', 'permission': ManagerPermission.createProduct, 'product': p.toProposal()},
                        ),
                    success: 'Proposition envoyée au propriétaire.',
                  );
                  context.go('/stock');
                },
          child: const Text('Envoyer pour validation'),
        ),
      ]),
    );
  }
}

class ManagerDashboardScreen extends ConsumerWidget {
  const ManagerDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    return Scaffold(
      appBar: appBar('Tableau de bord', subtitle: names[me.shopId]),
      body: me.can(ManagerPermission.dashboard)
          ? DashboardView(lockedShopId: me.shopId)
          : const EmptyState('Fonction non autorisée par le propriétaire.'),
    );
  }
}
