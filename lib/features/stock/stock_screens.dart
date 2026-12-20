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
import '../owner/shop_location_screen.dart';
import '../owner/admin_screens.dart' show editUsdRate;
import '../../core/currency.dart';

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

    // Fonctions ouvertes par le propriétaire (voir ManagerPermission), sur la boutique ouverte.
    Widget link(String permission, String title, String subtitle, IconData icon, VoidCallback onTap) => ListTile(
          leading: Icon(icon, color: AppColors.navy),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );
    void go(String path) => context.push(path);
    final shop = (ref.watch(shopsProvider).valueOrNull ?? const <Shop>[]).where((s) => s.id == shopId).firstOrNull;
    final pending = ref.watch(pendingRequestsProvider).valueOrNull?.where((r) => r.type != 'manager_change').length ?? 0;
    final authorized = <Widget>[
      if (me.can(ManagerPermission.dashboard))
        link('dashboard', 'Tableau de bord de la boutique', 'Ventes, dépenses et bénéfice', Icons.insights_outlined,
            () => go('/stock/dashboard')),
      if (me.can(ManagerPermission.approveRequests))
        link('approveRequests', 'Demandes à valider', pending == 0 ? 'Aucune en attente' : '$pending en attente',
            Icons.fact_check_outlined, () => go('/stock/approvals')),
      if (me.can(ManagerPermission.debts))
        link('debts', 'Dettes clients', 'Ce que les clients doivent encore', Icons.account_balance_wallet_outlined,
            () => go('/stock/debts')),
      if (me.can(ManagerPermission.notices))
        link('notices', 'Réductions, corrections et remboursements', 'Ce que l’équipe a fait', Icons.sell_outlined,
            () => go('/stock/notices')),
      if (me.can(ManagerPermission.shopExpenses))
        link('shopExpenses', 'Dépenses de la boutique', 'Voir, ajouter, corriger', Icons.receipt_long_outlined,
            () => go('/stock/expenses')),
      if (me.can(ManagerPermission.charges))
        link('charges', 'Salaires et charges fixes', 'Marquer payé ce mois', Icons.payments_outlined, () => go('/stock/charges')),
      if (me.can(ManagerPermission.orders)) ...[
        link('orders', 'Commandes fournisseurs', 'Suivi et réception', Icons.local_shipping_outlined, () => go('/stock/orders')),
        link('orders', 'Ruptures de stock', 'Ce qu’il faut commander', Icons.warning_amber_outlined, () => go('/stock/stock/alerts')),
      ],
      if (me.can(ManagerPermission.createProduct))
        link('createProduct', 'Ajouter un produit', 'Directement au catalogue', Icons.add_box_outlined, () => go('/stock/propose')),
      if (me.can(ManagerPermission.setPrice))
        const ListTile(
          leading: Icon(Icons.sell_outlined, color: AppColors.navy),
          title: Text('Changer un prix'),
          subtitle: Text('Touchez un produit de la liste ci-dessous'),
        ),
      if (me.can(ManagerPermission.team))
        link('team', 'Équipe de la boutique', 'Vendeurs et magasiniers', Icons.people_outline, () => go('/stock/users')),
      if (me.can(ManagerPermission.attendance))
        link('attendance', 'Présences de l’équipe', 'Pointages, retards et corrections', Icons.how_to_reg_outlined,
            () => go('/stock/team')),
      if (me.can(ManagerPermission.shopSettings) && shop != null) ...[
        link('shopSettings', 'Adresse et emplacement', shop.hasLocation ? 'Placée sur la carte' : 'Pas encore placée sur la carte',
            Icons.map_outlined, () => openShopLocation(context, shop)),
        link('shopSettings', 'Tablette de pointage', 'Enregistrer ou retirer', Icons.tablet_android, () => go('/stock/attendance/settings')),
      ],
      if (me.can(ManagerPermission.exchangeRate))
        link('exchangeRate', 'Taux du dollar', '1 USD = ${integer(ref.watch(usdToCdfProvider))} FC', Icons.currency_exchange,
            () => editUsdRate(context, ref)),
    ];

    return Scaffold(
      appBar: appBar('Stock de la boutique', subtitle: '${me.name} · ${roleLabel(me.role)} · ${names[shopId] ?? ''}', actions: [
        const CurrencyToggle(),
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
            text: 'Commande ${o.supplier.isEmpty ? '' : 'de ${o.supplier} '}à réceptionner : '
                '${o.linesFor(shopId).map((l) => '${l.name} × ${l.qty}').join(' · ')}',
            tone: Tone.warning,
            onTap: () => context.push('/stock/entry?order=${o.id}'),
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
          Card(child: Column(children: [for (final w in authorized) ...[if (w != authorized.first) const Divider(height: 1), w]])),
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
  const StockEntryScreen({super.key, this.orderId, this.shopId});

  /// Ouvre directement la réception de cette commande.
  final String? orderId;

  /// Boutique qui reçoit : celle de l'utilisateur, sauf pour le propriétaire.
  final String? shopId;

  @override
  ConsumerState<StockEntryScreen> createState() => _StockEntryScreenState();
}

class _StockEntryScreenState extends ConsumerState<StockEntryScreen> {
  SupplierOrder? order;
  List<QtyLine> lines = [];
  bool busy = false;

  /// La commande demandée n'est choisie qu'une fois, dès qu'elle est chargée.
  bool _preselected = false;

  void _select(SupplierOrder? o, String shopId) {
    order = o;
    lines = o?.linesFor(shopId) ?? [];
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    final shopId = widget.shopId ?? me.shopId ?? '';
    final orders = ref.watch(pendingOrdersForShopProvider(shopId)).valueOrNull ?? const <SupplierOrder>[];
    if (!_preselected && widget.orderId != null) {
      final o = orders.where((o) => o.id == widget.orderId).firstOrNull;
      if (o != null) {
        _preselected = true;
        _select(o, shopId);
      }
    }
    final missingCost = lines.any((l) => (l.unitCost ?? 0) <= 0);

    return Scaffold(
      appBar: appBar('Entrée de stock', subtitle: names[shopId]),
      body: PageBody(maxWidth: 760, children: [
        if (orders.isNotEmpty) ...[
          const SectionTitle('Commande reçue'),
          ChoiceRow<SupplierOrder?>(
            options: [null, ...orders],
            selected: order,
            label: (o) => o == null ? 'Entrée manuelle' : '${o.supplier.isEmpty ? 'Commande' : o.supplier} · ${day(o.createdAt)}',
            onSelected: (o) => setState(() => _select(o, shopId)),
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
                          shopId: shopId,
                          uid: me.id,
                          lines: lines,
                          supplierOrderId: order?.id,
                        ),
                    success: 'Entrée de stock enregistrée.',
                  );
                  context.canPop() ? context.pop() : context.go('/stock');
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
