import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../../core/area.dart';

enum _Tab { discounts, corrections, debtPayments }

/// Ce que l'équipe a fait sans attendre le propriétaire : prix réduits, quantités corrigées, dettes encaissées.
class NoticesScreen extends ConsumerStatefulWidget {
  const NoticesScreen({super.key});

  @override
  ConsumerState<NoticesScreen> createState() => _NoticesScreenState();
}

class _NoticesScreenState extends ConsumerState<NoticesScreen> {
  _Tab tab = _Tab.discounts;

  /// Dernière visite avant celle-ci : ce qui est arrivé depuis reste marqué « Nouveau ».
  late final DateTime? lastVisit;

  @override
  void initState() {
    super.initState();
    final me = ref.read(meProvider);
    lastVisit = me.noticesSeenAt;
    // Sans attendre : hors ligne, l'écriture part au retour du réseau.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(repositoryProvider).markNoticesSeen(me.id).catchError((Object _) {});
    });
  }

  bool _isNew(DateTime? d) => d != null && (lastVisit == null || d.isAfter(lastVisit!));

  Widget _header(String title, DateTime? date) => Row(children: [
        Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
        if (_isNew(date)) const Tag('Nouveau', tone: Tone.info),
      ]);

  @override
  Widget build(BuildContext context) {
    final names = ref.watch(shopNamesProvider);

    Widget sale(Sale s) => AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header('Réduction de ${money(s.discountTotal)}', s.createdAt),
            Text('${names[s.shopId] ?? ''} · ${s.sellerName} · ${dayTime(s.createdAt)}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            const SizedBox(height: 8),
            for (final l in s.lines.where((l) => l.discount > 0)) ...[
              ValueRow('${l.name} × ${l.qty}', '${money(l.listPrice!)} → ${money(l.unitPrice)}'),
              if (l.unitCost != null && l.unitPrice < l.unitCost!)
                Text('Vendu sous le coût de revient (${money(l.unitCost!)})',
                    style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600)),
            ],
            const Divider(),
            ValueRow('Total payé', money(s.total), bold: true),
            if (s.discountUndeclared)
              const InfoNote(
                text: 'Prix sous le catalogue, non signalé par le vendeur. Le prix a aussi pu changer juste avant la vente.',
                tone: Tone.danger,
              )
            else
              Text('Motif : ${s.discountReason}'),
            if (s.status == 'pending_debt') const Text('Dette en attente de votre décision.'),
            if (s.status == 'rejected') const Text('Dette rejetée : vente non appliquée.'),
          ]),
        );

    Widget correction(Movement m) => AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(m.productName, m.createdAt),
            Text('${names[m.shopId] ?? ''} · ${m.userName} · ${dayTime(m.createdAt)}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            const SizedBox(height: 8),
            ValueRow('Quantité', '${m.before} → ${m.after} (${m.qty > 0 ? '+' : '−'}${m.qty.abs()})',
                bold: true, valueColor: m.qty > 0 ? AppColors.success : AppColors.danger),
            Text('Motif : ${m.reason}'),
          ]),
        );

    Widget payment(DebtPayment p) => AppCard(
          onTap: () => context.push('${areaOf(context)}/debts/${p.saleId}'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header('Dette remboursée : ${p.customerName.isEmpty ? 'Client' : p.customerName}', p.createdAt),
            Text('${names[p.shopId] ?? ''} · ${p.sellerName} · ${dayTime(p.createdAt)}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            const SizedBox(height: 8),
            ValueRow('Versement (${p.modeLabel})', money(p.amount),
                bold: true, valueColor: p.isRejected ? AppColors.muted : AppColors.success),
            if (p.isRejected) Text('Refusé : ${p.reason}', style: const TextStyle(color: AppColors.danger)),
          ]),
        );

    Widget list<T>(AsyncValue<List<T>> value, Widget Function(T) card, String empty) => AsyncView(
          value: value,
          builder: (items) => PageBody(children: [
            ChoiceRow<_Tab>(
              options: _Tab.values,
              selected: tab,
              label: (t) => switch (t) {
                _Tab.discounts => 'Réductions',
                _Tab.corrections => 'Corrections de stock',
                _Tab.debtPayments => 'Remboursements',
              },
              onSelected: (t) => setState(() => tab = t),
            ),
            if (items.isEmpty) EmptyState(empty),
            if (context.isPhone)
              ...items.map(card)
            else
              AdaptiveGrid(minItemWidth: 340, maxColumns: 2, children: [...items.map(card)]),
          ]),
        );

    return Scaffold(
      appBar: appBar('Réductions, corrections et remboursements', subtitle: 'Les 100 derniers de chaque sorte'),
      body: switch (tab) {
        _Tab.discounts => list(ref.watch(discountedSalesProvider), sale, 'Aucune réduction.'),
        _Tab.corrections => list(ref.watch(stockCorrectionsProvider), correction, 'Aucune correction de stock.'),
        _Tab.debtPayments => list(ref.watch(recentDebtPaymentsProvider), payment, 'Aucun remboursement de dette.'),
      },
    );
  }
}
