import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/format.dart';
import '../../core/product_picker.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../owner/requests_screen.dart' show requestTone;
import 'cash_gate.dart' show CashReopenRequest;
import '../../core/currency.dart';

// ---------------------------------------------------------------------------
// Menu de la caisse
// ---------------------------------------------------------------------------

class SellerMenuScreen extends ConsumerWidget {
  const SellerMenuScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    Widget item(String title, String subtitle, IconData icon, String path) => ListTile(
          leading: Icon(icon, color: AppColors.navy),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(path),
        );
    return Scaffold(
      appBar: appBar('Menu de la caisse',
          subtitle: '${me.name} · ${names[me.shopId] ?? ''}', actions: const [CurrencyToggle()]),
      body: PageBody(maxWidth: 680, children: [
        Card(
          child: Column(children: [
            item('Enregistrer une dépense', 'Transport, carburant, manutention', Icons.receipt_long_outlined, '/seller/expense'),
            const Divider(),
            item('Produit demandé absent', 'Noter une pièce que le client cherche', Icons.search_off, '/seller/demanded'),
            const Divider(),
            item('Commande d’un client', 'Pièce réservée ou à commander', Icons.bookmark_add_outlined, '/seller/customer-order'),
            const Divider(),
            item('Dettes clients', 'Retrouver une dette et encaisser un paiement', Icons.account_balance_wallet_outlined,
                '/seller/debts'),
            const Divider(),
            item('Retour ou échange', 'Validé par le propriétaire', Icons.assignment_return_outlined, '/seller/return'),
            const Divider(),
            item('Mes demandes', 'Retours, échanges et dettes envoyés', Icons.fact_check_outlined, '/seller/requests'),
            const Divider(),
            item('Mon profil', 'Photo, code de pointage et téléphone', Icons.person_outline, '/seller/profile'),
          ]),
        ),
        const InfoNote(
          text: 'Pour accorder une dette, choisissez « Dette » au moment du paiement. '
              'Quand le client revient payer, ouvrez « Dettes clients » et cherchez son nom.',
        ),
        OutlinedButton.icon(
          onPressed: ref.watch(signOutProvider),
          icon: const Icon(Icons.logout),
          label: const Text('Se déconnecter'),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Ma caisse et fermeture
// ---------------------------------------------------------------------------

class CashRegisterScreen extends ConsumerStatefulWidget {
  const CashRegisterScreen({super.key});

  @override
  ConsumerState<CashRegisterScreen> createState() => _CashRegisterScreenState();
}

class _CashRegisterScreenState extends ConsumerState<CashRegisterScreen> {
  final _counted = TextEditingController();

  @override
  void dispose() {
    _counted.dispose();
    super.dispose();
  }

  Future<void> _close(CashSession session, UserProfile me, _Totals t, double counted) async {
    final gap = counted - t.expected;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fermer la caisse ?'),
        content: Text('Attendu ${money(t.expected)} · compté ${money(counted)}'
            '${gap.abs() >= 0.01 ? ' · écart ${money(gap)}' : ''}.\n\n'
            'Après la fermeture, plus aucune vente, dépense ni encaissement aujourd’hui : '
            'si elle doit être rouverte aujourd’hui, faites une demande au propriétaire ou au gérant.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Fermer la caisse')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    runOffline(
      context,
      () => ref.read(repositoryProvider).closeCashSession(
            session: session,
            salesCash: t.salesCash,
            salesMobile: t.salesMobile,
            expensesCash: t.expensesCash,
            counted: counted,
            debtCash: t.debtCash,
            debtMobile: t.debtMobile,
          ),
      success: 'Caisse fermée.',
    );
    _counted.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final session = ref.watch(myCashSessionProvider).valueOrNull;
    final sales = ref.watch(mySalesTodayProvider).valueOrNull ?? const <Sale>[];
    final expenses = ref.watch(myExpensesTodayProvider).valueOrNull ?? const <Expense>[];
    final requests = ref.watch(myRequestsProvider).valueOrNull ?? const <AppRequest>[];
    final debtPayments = (ref.watch(myDebtPaymentsTodayProvider).valueOrNull ?? const <DebtPayment>[])
        .where((p) => !p.isRejected);
    final t = _Totals.of(sales, expenses, debtPayments);
    final pendingDebts = sales.where((s) => s.status == 'pending_debt').length;
    final counted = parseAmount(_counted.text);
    final pending = requests.where((r) => r.status == 'pending').toList();
    final closed = session != null && session.isClosed;

    return Scaffold(
      appBar: appBar('Ma caisse', subtitle: 'Aujourd’hui · ${day(DateTime.now())}'),
      body: PageBody(maxWidth: 640, children: [
        if (session != null)
          InfoNote(
            text: closed
                ? 'Caisse fermée à ${shopTime(session.closedAt)} : compté ${money(session.counted)}, '
                    'écart ${money(session.gap)}. Elle s’ouvrira demain après votre pointage.'
                : 'Caisse ouverte depuis ${shopTime(session.openedAt)}'
                    '${session.reopenCount > 0 ? ' (rouverte à ${shopTime(session.reopenedAt)})' : ''}.',
            tone: closed ? Tone.warning : Tone.success,
          ),
        if (session != null && closed) CashReopenRequest(session: session),
        AppCard(
          child: Column(children: [
            ValueRow('Ventes en espèces', money(t.salesCash)),
            ValueRow('Ventes Mobile Money', money(t.salesMobile)),
            if (t.debtCash > 0) ValueRow('Dettes encaissées (espèces)', money(t.debtCash)),
            if (t.debtMobile > 0) ValueRow('Dettes encaissées (Mobile Money)', money(t.debtMobile)),
            ValueRow('Dépenses de caisse', money(-t.expensesCash), valueColor: AppColors.muted),
            const Divider(),
            ValueRow('Attendu dans le tiroir', money(t.expected), bold: true),
          ]),
        ),
        const Text('Le Mobile Money n’entre pas dans le tiroir : il est compté à part.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        if (pendingDebts > 0) InfoNote(text: '$pendingDebts dette(s) en attente de confirmation du propriétaire.', tone: Tone.warning),
        if (pending.isNotEmpty) ...[
          const SectionTitle('En attente de validation'),
          AppCard(
            child: Column(children: [
              for (final r in pending) ValueRow('${r.typeLabel} · ${r.summary}', r.statusLabel, valueColor: AppColors.warning),
            ]),
          ),
        ],
        if (session != null && session.isOpen) ...[
          TextField(
            controller: _counted,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Montant compté dans le tiroir', suffixText: 'USD'),
            onChanged: (_) => setState(() {}),
          ),
          if (counted != null && (counted - t.expected).abs() >= 0.01)
            InfoNote(
              text: 'Écart de ${money(counted - t.expected)} : il sera signalé au propriétaire.',
              tone: Tone.danger,
            ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.navy, foregroundColor: Colors.white),
            onPressed: counted == null ? null : () => _close(session, me, t, counted),
            child: const Text('Fermer la caisse'),
          ),
        ],
      ]),
    );
  }
}

/// Montants du jour d'un vendeur.
class _Totals {
  const _Totals(this.salesCash, this.salesMobile, this.expensesCash, this.debtCash, this.debtMobile);

  factory _Totals.of(List<Sale> sales, List<Expense> expenses, Iterable<DebtPayment> payments) {
    final completed = sales.where((s) => s.isCompleted);
    double sum(Iterable<Sale> s) => s.fold(0, (a, x) => a + x.total);
    double paid(String mode) => payments.where((p) => p.paymentMode == mode).fold(0, (a, p) => a + p.amount);
    return _Totals(
      sum(completed.where((s) => s.paymentMode == 'cash')),
      sum(completed.where((s) => s.paymentMode == 'mobile_money')),
      expenses.where((e) => e.source == 'cash').fold<double>(0, (a, e) => a + e.amount),
      paid('cash'),
      paid('mobile_money'),
    );
  }

  final double salesCash;
  final double salesMobile;
  final double expensesCash;
  final double debtCash;
  final double debtMobile;

  double get expected => salesCash + debtCash - expensesCash;
}

// ---------------------------------------------------------------------------
// Retour ou échange (validé par le propriétaire)
// ---------------------------------------------------------------------------

class ReturnExchangeScreen extends ConsumerStatefulWidget {
  const ReturnExchangeScreen({super.key});

  @override
  ConsumerState<ReturnExchangeScreen> createState() => _ReturnExchangeScreenState();
}

class _ReturnExchangeScreenState extends ConsumerState<ReturnExchangeScreen> {
  bool exchange = false;
  Product? returned;
  Product? given;
  int returnedQty = 1;
  int givenQty = 1;
  final _receipt = TextEditingController();

  /// Prix payé par pièce : plus bas que le catalogue si la vente avait une réduction.
  final _paid = TextEditingController();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _receipt.dispose();
    _paid.dispose();
    _reason.dispose();
    super.dispose();
  }

  Widget _productField(String label, Product? value, ValueChanged<Product> onPick, int qty, ValueChanged<int> onQty) {
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(label, style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w500, fontSize: 12)),
        const SizedBox(height: 6),
        OutlinedButton(
          onPressed: () async {
            final p = await pickProduct(context);
            if (p != null) onPick(p);
          },
          child: Text(value == null ? 'Choisir la pièce' : '${value.name} · ${money(value.price)}'),
        ),
        Row(children: [
          const Text('Quantité'),
          const Spacer(),
          IconButton(onPressed: qty > 1 ? () => onQty(qty - 1) : null, icon: const Icon(Icons.remove_circle_outline)),
          Text('$qty', style: const TextStyle(fontWeight: FontWeight.w700)),
          IconButton(onPressed: () => onQty(qty + 1), icon: const Icon(Icons.add_circle_outline)),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final paid = parseAmount(_paid.text) ?? 0;
    final ready = returned != null && paid > 0 && (!exchange || given != null) && _reason.text.trim().isNotEmpty;
    final diff = exchange && returned != null && given != null ? given!.price * givenQty - paid * returnedQty : 0.0;

    return Scaffold(
      appBar: appBar('Retour ou échange', subtitle: 'Validé par le propriétaire'),
      body: PageBody(maxWidth: 640, children: [
        ChoiceRow<bool>(
          options: const [false, true],
          selected: exchange,
          label: (e) => e ? 'Échange' : 'Retour',
          onSelected: (e) => setState(() => exchange = e),
        ),
        TextField(controller: _receipt, decoration: const InputDecoration(labelText: 'Reçu ou vente concernée')),
        _productField('Pièce rendue par le client', returned, (p) => setState(() {
              returned = p;
              _paid.text = amountInput(p.price);
            }), returnedQty, (q) => setState(() => returnedQty = q)),
        if (returned != null)
          TextField(
            controller: _paid,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Prix payé par pièce',
              suffixText: 'USD',
              helperText: 'Si le client avait eu une réduction, saisissez le prix réduit.',
            ),
            onChanged: (_) => setState(() {}),
          ),
        if (exchange)
          _productField('Pièce donnée en échange', given, (p) => setState(() => given = p), givenQty,
              (q) => setState(() => givenQty = q)),
        if (exchange && returned != null && given != null)
          ValueRow('Différence à payer par le client', money(diff), bold: true),
        TextField(
          controller: _reason,
          decoration: const InputDecoration(labelText: 'Motif'),
          onChanged: (_) => setState(() {}),
        ),
        const InfoNote(
          text: 'La demande part chez le propriétaire. Le stock et la caisse ne changent qu’après sa validation.',
          tone: Tone.warning,
        ),
        FilledButton(
          onPressed: !ready
              ? null
              : () {
                  final r = returned!;
                  final summary = exchange
                      ? '${r.name} contre ${given!.name}'
                      : '${r.name} × $returnedQty · ${money(paid * returnedQty)}';
                  final payload = exchange
                      ? {
                          'inProductId': r.id,
                          'inName': r.name,
                          'inQty': returnedQty,
                          'inPrice': paid,
                          'outProductId': given!.id,
                          'outName': given!.name,
                          'outQty': givenQty,
                          'outPrice': given!.price,
                          'receipt': _receipt.text.trim(),
                          'reason': _reason.text.trim(),
                        }
                      : {
                          'productId': r.id,
                          'productName': r.name,
                          'qty': returnedQty,
                          'unitPrice': paid,
                          'receipt': _receipt.text.trim(),
                          'reason': _reason.text.trim(),
                        };
                  runOffline(
                    context,
                    () => ref.read(repositoryProvider).createRequest(
                          by: me,
                          type: exchange ? 'exchange' : 'return',
                          summary: summary,
                          payload: payload,
                        ),
                    success: 'Demande envoyée au propriétaire.',
                  );
                  context.go('/seller');
                },
          child: const Text('Envoyer au propriétaire'),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Produit demandé absent et commande d'un client
// ---------------------------------------------------------------------------

class DemandedProductScreen extends ConsumerStatefulWidget {
  const DemandedProductScreen({super.key});

  @override
  ConsumerState<DemandedProductScreen> createState() => _DemandedProductScreenState();
}

class _DemandedProductScreenState extends ConsumerState<DemandedProductScreen> {
  final _name = TextEditingController();
  final _details = TextEditingController();
  final _customer = TextEditingController();
  int qty = 1;
  bool initialized = false;

  @override
  void dispose() {
    _name.dispose();
    _details.dispose();
    _customer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!initialized) {
      initialized = true;
      final extra = GoRouterState.of(context).extra;
      if (extra is String) _name.text = extra;
    }
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: appBar('Produit demandé absent'),
      body: PageBody(maxWidth: 560, children: [
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Pièce demandée'), onChanged: (_) => setState(() {})),
        TextField(controller: _details, decoration: const InputDecoration(labelText: 'Engin et marque (ex. Moto · Haojue)')),
        Row(children: [
          const Text('Quantité'),
          const Spacer(),
          IconButton(onPressed: qty > 1 ? () => setState(() => qty--) : null, icon: const Icon(Icons.remove_circle_outline)),
          Text('$qty', style: const TextStyle(fontWeight: FontWeight.w700)),
          IconButton(onPressed: () => setState(() => qty++), icon: const Icon(Icons.add_circle_outline)),
        ]),
        TextField(controller: _customer, decoration: const InputDecoration(labelText: 'Client (facultatif)')),
        const InfoNote(text: 'Le propriétaire voit cette demande quand il prépare la commande.'),
        FilledButton(
          onPressed: _name.text.trim().isEmpty
              ? null
              : () {
                  runOffline(
                    context,
                    () => ref.read(repositoryProvider).addDemandedProduct(
                          by: me,
                          name: _name.text.trim(),
                          details: _details.text.trim(),
                          qty: qty,
                          customer: _customer.text.trim(),
                        ),
                    success: 'Demande notée.',
                  );
                  context.pop();
                },
          child: const Text('Enregistrer'),
        ),
      ]),
    );
  }
}

class CustomerOrderScreen extends ConsumerStatefulWidget {
  const CustomerOrderScreen({super.key});

  @override
  ConsumerState<CustomerOrderScreen> createState() => _CustomerOrderScreenState();
}

class _CustomerOrderScreenState extends ConsumerState<CustomerOrderScreen> {
  final _item = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _deposit = TextEditingController();
  int qty = 1;

  @override
  void dispose() {
    for (final c in [_item, _name, _phone, _deposit]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final ready = _item.text.trim().isNotEmpty && _name.text.trim().isNotEmpty;
    return Scaffold(
      appBar: appBar('Commande d’un client'),
      body: PageBody(maxWidth: 560, children: [
        TextField(controller: _item, decoration: const InputDecoration(labelText: 'Pièce commandée'), onChanged: (_) => setState(() {})),
        Row(children: [
          const Text('Quantité'),
          const Spacer(),
          IconButton(onPressed: qty > 1 ? () => setState(() => qty--) : null, icon: const Icon(Icons.remove_circle_outline)),
          Text('$qty', style: const TextStyle(fontWeight: FontWeight.w700)),
          IconButton(onPressed: () => setState(() => qty++), icon: const Icon(Icons.add_circle_outline)),
        ]),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom du client'), onChanged: (_) => setState(() {})),
        TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone')),
        TextField(
          controller: _deposit,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Acompte versé', suffixText: 'USD'),
        ),
        FilledButton(
          onPressed: !ready
              ? null
              : () {
                  runOffline(
                    context,
                    () => ref.read(repositoryProvider).addCustomerOrder(
                          by: me,
                          item: _item.text.trim(),
                          qty: qty,
                          customerName: _name.text.trim(),
                          customerPhone: _phone.text.trim(),
                          deposit: parseAmount(_deposit.text) ?? 0,
                        ),
                    success: 'Commande du client notée.',
                  );
                  context.pop();
                },
          child: const Text('Enregistrer'),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Mes demandes (vendeur, gérant)
// ---------------------------------------------------------------------------

class MyRequestsScreen extends ConsumerWidget {
  const MyRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final requests = ref.watch(myRequestsProvider);
    return Scaffold(
      appBar: appBar('Mes demandes'),
      body: AsyncView(
        value: requests,
        builder: (list) => PageBody(maxWidth: 760, children: [
          if (list.isEmpty) const EmptyState('Aucune demande envoyée.'),
          for (final r in list)
            AppCard(
              child: Row(children: [
                Tag(r.typeLabel, tone: requestTone(r.type)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.summary, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(dayTime(r.createdAt), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                  ]),
                ),
                Tag(
                  r.statusLabel,
                  tone: switch (r.status) { 'approved' => Tone.success, 'rejected' => Tone.danger, _ => Tone.warning },
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}
