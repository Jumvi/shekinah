import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/period.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../../core/currency.dart';

/// Tableau de bord du propriétaire : toutes les boutiques, filtres de période et de boutique.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shopId = ref.watch(dashboardShopProvider);
    final shopName = shopId == null ? 'Toutes les boutiques' : (ref.watch(shopNamesProvider)[shopId] ?? '');
    return Scaffold(
      appBar: appBar('Tableau de bord',
          subtitle: '$shopName · ${ref.watch(periodProvider).label}', actions: const [CurrencyToggle()]),
      body: const DashboardView(),
    );
  }
}

/// Contenu du tableau de bord, réutilisé par le gérant (boutique imposée).
class DashboardView extends ConsumerWidget {
  const DashboardView({super.key, this.lockedShopId});

  /// Boutique imposée (gérant) : le filtre de boutique est masqué.
  final String? lockedShopId;

  bool get _isOwnerView => lockedShopId == null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(periodProvider);
    final shopId = lockedShopId ?? ref.watch(dashboardShopProvider);
    final query = (from: period.start, to: period.end, shopId: shopId);
    final report = ref.watch(profitReportProvider(query));

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(profitReportProvider(query)),
      child: PageBody(children: [
        const PeriodFilter(),
        if (_isOwnerView) const ShopFilter(),
        AsyncView(
          value: report,
          builder: (r) => _DashboardContent(report: r, ownerView: _isOwnerView),
        ),
      ]),
    );
  }
}

class _DashboardContent extends ConsumerWidget {
  const _DashboardContent({required this.report, required this.ownerView});

  final ProfitReport report;
  final bool ownerView;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = report;
    final kpis = AdaptiveGrid(minItemWidth: 200, maxColumns: 3, children: [
      KpiCard(
        label: 'Chiffre d’affaires',
        value: money(r.revenue),
        caption: 'Voir par boutique',
        icon: Icons.trending_up,
        tone: Tone.info,
        onTap: () => _showSalesBreakdown(context, r),
      ),
      KpiCard(
        label: 'Ventes',
        value: integer(r.salesCount),
        caption: r.salesCount == 0 ? 'Aucune vente' : 'Panier moyen ${money(r.revenue / r.salesCount)}',
        icon: Icons.shopping_cart_outlined,
        tone: Tone.info,
        onTap: () => _showSalesBreakdown(context, r),
      ),
      KpiCard(
        label: 'Pièces vendues',
        icon: Icons.settings_outlined,
        tone: Tone.warning,
        value: integer(r.pieces),
        caption: 'Voir par boutique',
        onTap: () => _showSalesBreakdown(context, r),
      ),
      KpiCard(
        label: 'Valeur du stock',
        value: money(r.stockValue),
        caption: '${integer(r.stockPieces)} pièces · au coût d’achat',
        icon: Icons.inventory_2_outlined,
        tone: Tone.success,
        onTap: ownerView ? () => context.go('/owner/stock') : null,
      ),
      KpiCard(
        label: 'Dépenses',
        value: money(r.expenses),
        caption: 'Caisse et propriétaire',
        icon: Icons.receipt_long_outlined,
        tone: Tone.danger,
        onTap: ownerView ? () => context.push('/owner/expenses') : null,
      ),
      KpiCard(
        label: 'Bénéfice réel',
        value: money(r.realProfit),
        caption: 'Après les charges',
        icon: Icons.account_balance_wallet_outlined,
        tone: Tone.success,
        captionTone: r.realProfit >= 0 ? Tone.success : Tone.danger,
        onTap: ownerView ? () => context.push('/owner/profit') : null,
      ),
    ]);

    // Dettes clients de la période : accordées, payées, non payées, et ce qui reste dû au total.
    final me = ref.watch(meProvider);
    final debtsPath = ownerView ? '/owner/debts' : (me.can(ManagerPermission.debts) ? '/stock/debts' : null);
    final VoidCallback? openDebts = debtsPath == null ? null : () => context.push(debtsPath);
    final d = r.debts;
    final debts = AdaptiveGrid(minItemWidth: 200, maxColumns: 4, children: [
      KpiCard(
        label: 'Dettes accordées',
        value: money(d.granted),
        caption: d.grantedCount == 0 ? 'Aucune vente à crédit' : '${integer(d.grantedCount)} vente(s) à crédit',
        icon: Icons.handshake_outlined,
        tone: Tone.info,
        onTap: openDebts,
      ),
      KpiCard(
        label: 'Dettes payées',
        value: money(d.repaid),
        caption: '${integer(d.repaidCount)} versement(s) reçu(s)',
        icon: Icons.check_circle_outline,
        tone: Tone.success,
        onTap: openDebts,
      ),
      KpiCard(
        label: 'Dettes non payées',
        value: money(d.unpaid),
        caption: d.grantedCount == 0
            ? 'Sur les dettes de la période'
            : '${integer(d.grantedCount - d.settledCount)} dette(s) de la période pas soldée(s)',
        captionTone: d.unpaid > 0 ? Tone.danger : Tone.neutral,
        icon: Icons.hourglass_bottom,
        tone: Tone.danger,
        onTap: openDebts,
      ),
      KpiCard(
        label: 'Reste dû au total',
        value: money(d.outstanding),
        caption: '${integer(d.outstandingCount)} dette(s) ouverte(s), toutes dates',
        icon: Icons.account_balance_outlined,
        tone: Tone.warning,
        onTap: openDebts,
      ),
    ]);

    final byShop = AppCard(
      padding: const EdgeInsets.all(18),
      child: r.byShop.isEmpty
          ? const EmptyState('Aucune vente sur la période.')
          : BarList(items: [
              for (final s in r.byShop)
                (label: s.shopName, value: s.revenue, display: '${money(s.revenue)} · ${integer(s.pieces)} pièces'),
            ]),
    );

    final watch = ownerView ? const _WatchList() : const SizedBox.shrink();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      kpis,
      if (ownerView) ...[
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => context.push('/owner/expenses/new'),
          icon: const Icon(Icons.add),
          label: const Text('Ajouter une dépense'),
        ),
      ],
      const SectionTitle('Dettes clients'),
      const SizedBox(height: 8),
      debts,
      const SizedBox(height: 12),
      if (context.isDesktop)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const SectionTitle('Ventes par boutique'), const SizedBox(height: 8), byShop])),
          const SizedBox(width: 16),
          Expanded(child: watch),
        ])
      else ...[
        const SectionTitle('Ventes par boutique'),
        const SizedBox(height: 8),
        byShop,
        const SizedBox(height: 12),
        watch,
      ],
    ]);
  }

  void _showSalesBreakdown(BuildContext context, ProfitReport r) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Ventes par boutique', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            for (final s in r.byShop) ...[
              ValueRow(s.shopName, money(s.revenue), bold: true),
              Text('${integer(s.pieces)} pièces vendues', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
              const SizedBox(height: 8),
            ],
          ]),
        ),
      ),
    );
  }
}

class _WatchList extends ConsumerWidget {
  const _WatchList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(pendingRequestsProvider).valueOrNull?.length ?? 0;
    final alerts = ref.watch(stockAlertsProvider).valueOrNull?.length ?? 0;
    final notices = ref.watch(newNoticesProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('À surveiller'),
      const SizedBox(height: 8),
      AppCard(
        child: Column(children: [
          ValueRow('Demandes à valider', '$pending',
              valueColor: pending > 0 ? AppColors.danger : AppColors.muted, onTap: () => context.go('/owner/requests')),
          const Divider(),
          ValueRow('Nouvelles réductions et corrections', '$notices',
              valueColor: notices > 0 ? AppColors.warning : AppColors.muted, onTap: () => context.push('/owner/notices')),
          const Divider(),
          ValueRow('Produits en rupture ou presque', '$alerts',
              valueColor: alerts > 0 ? AppColors.warning : AppColors.muted, onTap: () => context.push('/owner/stock/alerts')),
        ]),
      ),
    ]);
  }
}

/// Filtres jour / semaine / mois / dates.
class PeriodFilter extends ConsumerWidget {
  const PeriodFilter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(periodProvider);
    return ChoiceRow<PeriodKind>(
      options: PeriodKind.values,
      selected: period.kind,
      label: (k) => switch (k) {
        PeriodKind.day => 'Jour',
        PeriodKind.week => 'Semaine',
        PeriodKind.month => 'Mois',
        PeriodKind.year => 'Année',
        PeriodKind.custom => 'Dates',
      },
      onSelected: (k) async {
        if (k != PeriodKind.custom) {
          ref.read(periodProvider.notifier).state = Period.of(k);
          return;
        }
        final now = DateTime.now();
        final range = await showDateRangePicker(
          context: context,
          firstDate: DateTime(now.year - 3),
          lastDate: now,
          initialDateRange: DateTimeRange(start: period.start, end: period.end.subtract(const Duration(days: 1))),
        );
        if (range != null) ref.read(periodProvider.notifier).state = Period.custom(range.start, range.end);
      },
    );
  }
}

/// Filtre de boutique du propriétaire.
class ShopFilter extends ConsumerWidget {
  const ShopFilter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final selected = ref.watch(dashboardShopProvider);
    return ChoiceRow<String?>(
      options: [null, ...shops.map((s) => s.id)],
      selected: selected,
      label: (id) => id == null ? 'Toutes les boutiques' : shops.firstWhere((s) => s.id == id).name,
      onSelected: (id) => ref.read(dashboardShopProvider.notifier).state = id,
    );
  }
}

/// Détail du bénéfice : le calcul complet, ligne par ligne.
class ProfitDetailScreen extends ConsumerWidget {
  const ProfitDetailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(periodProvider);
    final shopId = ref.watch(dashboardShopProvider);
    final report = ref.watch(profitReportProvider((from: period.start, to: period.end, shopId: shopId)));
    return Scaffold(
      appBar: appBar('Détail du bénéfice', subtitle: period.label),
      body: AsyncView(
        value: report,
        builder: (r) => PageBody(maxWidth: 760, children: [
          AppCard(
            child: Column(children: [
              ValueRow('Ventes', money(r.revenue)),
              ValueRow('Coût d’achat des pièces vendues', money(-r.cogs), valueColor: AppColors.muted),
              ValueRow('Part des dépenses portée par ces pièces', money(-r.allocatedExpenses), valueColor: AppColors.muted),
              const Divider(),
              ValueRow('Bénéfice réel', money(r.realProfit),
                  bold: true, valueColor: r.realProfit >= 0 ? AppColors.success : AppColors.danger),
            ]),
          ),
          InfoNote(
            text: 'Les ${money(r.expenses)} de dépenses sont répartis au prorata de la valeur d’achat : '
                '${money(r.cogs)} de pièces vendues et ${money(r.stockValue)} de stock. '
                'Les pièces vendues portent ${percent(r.soldShare)}, soit ${money(r.allocatedExpenses)}.',
          ),
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ValueRow('Dépenses restant sur le stock', money(r.expensesLeftOnStock)),
              const Text('Comptées le jour où ces pièces seront vendues.', style: TextStyle(color: AppColors.muted, fontSize: 13)),
            ]),
          ),
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ValueRow('Résultat simple de la période', money(r.simpleResult)),
              const Text('Ventes − achats des pièces vendues − toutes les dépenses de la période.',
                  style: TextStyle(color: AppColors.muted, fontSize: 13)),
            ]),
          ),
          const SectionTitle('Bénéfice réel par boutique'),
          AppCard(child: Column(children: [for (final s in r.byShop) ValueRow(s.shopName, money(s.realProfit))])),
          const SectionTitle('Dépenses par origine'),
          AppCard(
            child: Column(children: [
              ValueRow('Caisse', money(r.expensesBySource['cash'] ?? 0)),
              ValueRow('Propriétaire', money(r.expensesBySource['owner'] ?? 0)),
              ValueRow('Charges fixes', money(r.expensesBySource['fixed'] ?? 0)),
            ]),
          ),
        ]),
      ),
    );
  }
}
