import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../owner/dashboard_screen.dart' show PeriodFilter;
import '../../models/models.dart';

// ---------------------------------------------------------------------------
// Dettes clients : retrouver une vente à crédit et encaisser un versement
// ---------------------------------------------------------------------------

/// Dettes confirmées pas encore soldées. Le vendeur voit celles de sa boutique,
/// le propriétaire celles de toutes les boutiques.
class DebtsScreen extends ConsumerStatefulWidget {
  const DebtsScreen({super.key, required this.basePath});

  /// `/seller` ou `/owner` : la fiche d'une dette s'ouvre sous ce chemin.
  final String basePath;

  @override
  ConsumerState<DebtsScreen> createState() => _DebtsScreenState();
}

class _DebtsScreenState extends ConsumerState<DebtsScreen> {
  final _search = TextEditingController();
  String? _shop;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(Sale s) {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    final digits = q.replaceAll(RegExp(r'\D'), '');
    return s.customerName.toLowerCase().contains(q) ||
        (digits.isNotEmpty && s.customerPhone.replaceAll(RegExp(r'\D'), '').contains(digits));
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    final debts = ref.watch(openDebtsProvider);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: appBar(
          'Dettes clients',
          subtitle: me.isOwner ? 'Toutes les boutiques' : names[me.shopId] ?? '',
          tabs: const ['En cours', 'Historique'],
        ),
        body: TabBarView(children: [
          AsyncView(
            value: debts,
            builder: (all) {
              final list = all.where((s) => (_shop == null || s.shopId == _shop) && _matches(s)).toList();
              final owed = list.fold<double>(0, (a, s) => a + s.debt!.remaining);
              return PageBody(maxWidth: 760, children: [
                ..._filters(me, names, all),
                if (list.isNotEmpty) ValueRow('${list.length} dette(s) ouverte(s)', 'Reste dû : ${money(owed)}', bold: true),
                if (list.isEmpty)
                  EmptyState(all.isEmpty ? 'Aucune dette ouverte.' : 'Aucune dette ne correspond à cette recherche.'),
                for (final s in list) _DebtTile(sale: s, shopName: me.isOwner ? names[s.shopId] : null, basePath: widget.basePath),
              ]);
            },
          ),
          _history(me, names),
        ]),
      ),
    );
  }

  /// Recherche du client et, pour le propriétaire, choix de la boutique.
  List<Widget> _filters(UserProfile me, Map<String, String> names, List<Sale> all) {
    final shops = {for (final s in all) s.shopId, if (_shop != null) _shop!}.toList()
      ..sort((a, b) => (names[a] ?? a).compareTo(names[b] ?? b));
    return [
      TextField(
        controller: _search,
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Nom ou téléphone du client'),
        onChanged: (_) => setState(() {}),
      ),
      if (me.isOwner && shops.length > 1)
        ChoiceRow<String?>(
          options: [null, ...shops],
          selected: _shop,
          label: (id) => id == null ? 'Toutes' : names[id] ?? id,
          onSelected: (id) => setState(() => _shop = id),
        ),
    ];
  }

  /// Toutes les dettes accordées sur la période, soldées ou non, et les versements reçus.
  Widget _history(UserProfile me, Map<String, String> names) {
    final period = ref.watch(periodProvider);
    final debts = ref.watch(debtHistoryProvider(period));
    final payments = ref.watch(debtPaymentsInProvider(period));
    return AsyncView(
      value: debts,
      builder: (all) {
        final list = all.where((s) => (_shop == null || s.shopId == _shop) && _matches(s)).toList();
        final q = _search.text.trim().toLowerCase();
        final received = (payments.valueOrNull ?? const <DebtPayment>[])
            .where((p) => (_shop == null || p.shopId == _shop) && (q.isEmpty || p.customerName.toLowerCase().contains(q)))
            .toList();
        final applied = received.where((p) => p.status == 'applied');
        double sum(Iterable<Sale> l, double Function(DebtInfo) f) => l.fold(0, (a, s) => a + f(s.debt!));
        final settled = list.where((s) => s.debt!.status == 'paid').length;
        return PageBody(maxWidth: 760, children: [
          const PeriodFilter(),
          Text(period.label, style: const TextStyle(color: AppColors.muted)),
          ..._filters(me, names, all),
          AppCard(
            child: Column(children: [
              ValueRow('Dettes accordées (${list.length})', money(sum(list, (d) => d.amount)), bold: true),
              ValueRow('Déjà payé', money(sum(list, (d) => d.paid)), valueColor: AppColors.success),
              ValueRow('Non payé', money(sum(list, (d) => d.remaining)), valueColor: AppColors.danger),
              ValueRow('Entièrement payées', '$settled sur ${list.length}'),
              const Divider(),
              ValueRow('Versements reçus sur la période (${applied.length})',
                  money(applied.fold<double>(0, (a, p) => a + p.amount)),
                  valueColor: AppColors.success),
            ]),
          ),
          const InfoNote(
              text: 'Les dettes sont celles accordées pendant la période. Les versements reçus comptent aussi '
                  'ceux faits sur des dettes plus anciennes.'),
          const SectionTitle('Dettes accordées'),
          if (list.isEmpty) const EmptyState('Aucune dette accordée sur cette période.'),
          for (final s in list) _DebtTile(sale: s, shopName: me.isOwner ? names[s.shopId] : null, basePath: widget.basePath),
          const SectionTitle('Versements reçus'),
          if (payments.isLoading) const LinearProgressIndicator(),
          if (!payments.isLoading && received.isEmpty) const EmptyState('Aucun versement sur cette période.'),
          if (received.isNotEmpty)
            AppCard(
              child: Column(children: [
                for (final p in received)
                  InkWell(
                    onTap: () => context.push('${widget.basePath}/debts/${p.saleId}'),
                    child: _PaymentRow(payment: p, customer: true, shopName: me.isOwner ? names[p.shopId] : null),
                  ),
              ]),
            ),
        ]);
      },
    );
  }
}

class _DebtTile extends StatelessWidget {
  const _DebtTile({required this.sale, required this.basePath, this.shopName});

  final Sale sale;
  final String basePath;
  final String? shopName;

  @override
  Widget build(BuildContext context) {
    final d = sale.debt!;
    return AppCard(
      onTap: () => context.push('$basePath/debts/${sale.id}'),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(sale.customerName.isEmpty ? 'Client' : sale.customerName,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ),
              if (d.status == 'paid') ...[
                const SizedBox(width: 8),
                Tag(d.paidAt == null ? 'Soldée' : 'Soldée le ${day(d.paidAt)}', tone: Tone.success),
              ] else if (sale.isOverdue) ...[const SizedBox(width: 8), const Tag('En retard', tone: Tone.danger)],
            ]),
            Text(
              [
                if (shopName != null) shopName!,
                'Vente du ${day(sale.createdAt)}',
                if (sale.sellerName.isNotEmpty) sale.sellerName,
                if (sale.customerPhone.isNotEmpty) sale.customerPhone,
              ].join(' · '),
              style: const TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            if (d.paid > 0)
              Text('Payé ${money(d.paid)} sur ${money(d.amount)}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (d.status == 'paid') ...[
            Text(money(d.amount),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: AppColors.success)),
            const Text('payé', style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ] else ...[
            Text(money(d.remaining), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const Text('reste dû', style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ],
        ]),
        const Icon(Icons.chevron_right, color: AppColors.muted),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Fiche d'une dette
// ---------------------------------------------------------------------------

class DebtDetailScreen extends ConsumerStatefulWidget {
  const DebtDetailScreen({super.key, required this.saleId});

  final String saleId;

  @override
  ConsumerState<DebtDetailScreen> createState() => _DebtDetailScreenState();
}

class _DebtDetailScreenState extends ConsumerState<DebtDetailScreen> {
  final _amount = TextEditingController();
  PaymentMode _mode = PaymentMode.cash;

  /// Montant prérempli une seule fois, avec ce qui reste à payer.
  bool _prefilled = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final sale = ref.watch(saleProvider(widget.saleId));
    return Scaffold(
      appBar: appBar('Dette client'),
      body: AsyncView(
        value: sale,
        builder: (s) {
          if (s == null || s.debt == null) return const PageBody(children: [EmptyState('Dette introuvable.')]);
          final d = s.debt!;
          if (!_prefilled && d.status == 'open') {
            _prefilled = true;
            _amount.text = amountInput(d.remaining);
          }
          final payments = ref.watch(debtPaymentsProvider((shopId: s.shopId, saleId: s.id)));
          final amount = parseAmount(_amount.text);
          final tooMuch = amount != null && amount > d.remaining + 0.001;
          final canPay = me.role == Role.seller && d.status == 'open';
          return PageBody(maxWidth: 640, children: [
            AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(
                    child: Text(s.customerName.isEmpty ? 'Client' : s.customerName,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  ),
                  if (d.status == 'paid')
                    const Tag('Soldée', tone: Tone.success)
                  else if (s.isOverdue)
                    const Tag('En retard', tone: Tone.danger)
                  else
                    const Tag('Ouverte', tone: Tone.warning),
                ]),
                Text(
                  [
                    if (s.customerPhone.isNotEmpty) s.customerPhone,
                    'Vente du ${dayTime(s.createdAt)}',
                    if (s.sellerName.isNotEmpty) s.sellerName,
                  ].join(' · '),
                  style: const TextStyle(color: AppColors.muted, fontSize: 12),
                ),
                const Divider(),
                for (final l in s.lines) ValueRow('${l.name} × ${l.qty}', money(l.total)),
                const Divider(),
                ValueRow('Total de la dette', money(d.amount)),
                ValueRow('Déjà payé', money(d.paid), valueColor: AppColors.success),
                ValueRow('Reste à payer', money(d.remaining), bold: true),
                if (s.dueDate != null)
                  ValueRow('Remboursement promis', day(s.dueDate), valueColor: s.isOverdue ? AppColors.danger : null),
              ]),
            ),
            if (canPay) ...[
              const SectionTitle('Encaisser un versement'),
              TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Montant reçu du client',
                  suffixText: 'USD',
                  helperText: 'Le client peut payer une partie ; le reste restera dû.',
                  errorText: tooMuch ? 'Le client ne doit que ${money(d.remaining)}.' : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
              ChoiceRow<PaymentMode>(
                options: const [PaymentMode.cash, PaymentMode.mobileMoney],
                selected: _mode,
                label: paymentModeLabel,
                onSelected: (m) => setState(() => _mode = m),
              ),
              FilledButton(
                onPressed: amount == null || amount <= 0 || tooMuch
                    ? null
                    : () {
                        runOffline(
                          context,
                          () => ref.read(repositoryProvider).payDebt(seller: me, sale: s, amount: amount, mode: _mode),
                          success: amount >= d.remaining - 0.001
                              ? 'Dette soldée : ${money(amount)} encaissés.'
                              : '${money(amount)} encaissés, reste ${money(d.remaining - amount)}.',
                        );
                        _amount.clear();
                        setState(() {});
                      },
                child: const Text('Encaisser'),
              ),
            ],
            const SectionTitle('Versements'),
            AsyncView(
              value: payments,
              builder: (list) => list.isEmpty
                  ? const EmptyState('Aucun versement pour l’instant.')
                  : AppCard(
                      child: Column(children: [
                        for (final p in list) _PaymentRow(payment: p),
                      ]),
                    ),
            ),
          ]);
        },
      ),
    );
  }
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({required this.payment, this.customer = false, this.shopName});

  final DebtPayment payment;

  /// Historique : le nom du client (et de la boutique) s'ajoute à la ligne.
  final bool customer;
  final String? shopName;

  @override
  Widget build(BuildContext context) {
    final p = payment;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${dayTime(p.createdAt)} · ${p.modeLabel}', style: const TextStyle(fontWeight: FontWeight.w600)),
            if (customer) Text(p.customerName.isEmpty ? 'Client' : p.customerName),
            Text([shopName ?? '', p.sellerName].where((x) => x.isNotEmpty).join(' · '),
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            if (p.isRejected) Text('Refusé : ${p.reason}', style: const TextStyle(color: AppColors.danger, fontSize: 12)),
            if (p.status == 'pending')
              const Text('En cours d’enregistrement…', style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ]),
        ),
        Text(
          money(p.amount),
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: p.isRejected ? AppColors.muted : AppColors.success,
            decoration: p.isRejected ? TextDecoration.lineThrough : null,
          ),
        ),
      ]),
    );
  }
}
