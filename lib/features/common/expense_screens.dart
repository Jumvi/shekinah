import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../owner/dashboard_screen.dart' show PeriodFilter;

const expenseCategories = ['Transport', 'Carburant et électricité', 'Manutention', 'Loyer', 'Salaires', 'Communication', 'Autre'];

/// Toutes les dépenses de la période (propriétaire).
class ExpensesScreen extends ConsumerStatefulWidget {
  const ExpensesScreen({super.key});

  @override
  ConsumerState<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends ConsumerState<ExpensesScreen> {
  String? source;

  @override
  Widget build(BuildContext context) {
    final period = ref.watch(periodProvider);
    final expenses = ref.watch(expensesProvider(period));
    final names = ref.watch(shopNamesProvider);
    return Scaffold(
      appBar: appBar('Dépenses', subtitle: period.label, actions: [
        IconButton(tooltip: 'Ajouter une dépense', icon: const Icon(Icons.add), onPressed: () => context.push('/owner/expenses/new')),
      ]),
      body: AsyncView(
        value: expenses,
        builder: (all) {
          final list = source == null ? all : all.where((e) => e.source == source).toList();
          final total = list.fold<double>(0, (s, e) => s + e.amount);
          return PageBody(maxWidth: 900, children: [
            const PeriodFilter(),
            AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Total des dépenses', style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w500)),
                Text(usd(total), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
              ]),
            ),
            ChoiceRow<String?>(
              options: const [null, 'cash', 'owner', 'fixed'],
              selected: source,
              label: (s) => switch (s) { null => 'Toutes', 'cash' => 'Caisse', 'owner' => 'Propriétaire', _ => 'Charges fixes' },
              onSelected: (s) => setState(() => source = s),
            ),
            if (list.isEmpty) const EmptyState('Aucune dépense sur la période.'),
            if (list.isNotEmpty)
              Card(
                child: Column(children: [
                  for (final e in list)
                    ListTile(
                      title: Text(e.note.isEmpty ? e.category : '${e.category} · ${e.note}',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                          '${e.sourceLabel} · ${e.shopId == null ? 'Toutes les boutiques' : (names[e.shopId] ?? '')} · ${e.createdByName} · ${day(e.date)}'),
                      trailing: Text(usd(e.amount), style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}

/// Ajouter une dépense : le propriétaire choisit la boutique, les autres profils
/// enregistrent une dépense de caisse de leur boutique.
class AddExpenseScreen extends ConsumerStatefulWidget {
  const AddExpenseScreen({super.key});

  @override
  ConsumerState<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends ConsumerState<AddExpenseScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String category = expenseCategories.first;
  String? shopId;
  DateTime date = DateTime.now();
  bool busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final names = ref.watch(shopNamesProvider);
    final amount = parseAmount(_amount.text) ?? 0;

    return Scaffold(
      appBar: appBar(me.isOwner ? 'Ajouter une dépense' : 'Dépense de la boutique',
          subtitle: me.isOwner ? 'Comptée dans le bénéfice réel' : names[me.shopId]),
      body: PageBody(maxWidth: 560, children: [
        TextField(
          controller: _amount,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Montant', suffixText: 'USD'),
          onChanged: (_) => setState(() {}),
        ),
        const SectionTitle('Catégorie'),
        ChoiceRow<String>(
          options: expenseCategories,
          selected: category,
          label: (s) => s,
          onSelected: (s) => setState(() => category = s),
        ),
        if (me.isOwner)
          DropdownButtonFormField<String?>(
            value: shopId,
            decoration: const InputDecoration(labelText: 'Boutique'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Toutes les boutiques')),
              for (final s in shops) DropdownMenuItem<String?>(value: s.id, child: Text(s.name)),
            ],
            onChanged: (v) => setState(() => shopId = v),
          ),
        if (me.isOwner)
          OutlinedButton.icon(
            icon: const Icon(Icons.event),
            label: Text('Date : ${day(date)}'),
            onPressed: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: date,
                firstDate: DateTime(date.year - 2),
                lastDate: DateTime.now(),
              );
              if (d != null) setState(() => date = d);
            },
          ),
        TextField(controller: _note, decoration: const InputDecoration(labelText: 'Motif ou note')),
        InfoNote(
          text: me.isOwner
              ? 'Cette dépense sera répartie sur les pièces vendues et sur le stock, au prorata de leur valeur d’achat.'
              : 'Une dépense payée en espèces est déduite du montant attendu en caisse.',
        ),
        FilledButton(
          onPressed: busy || amount <= 0
              ? null
              : () async {
                  setState(() => busy = true);
                  final ok = await runAction(
                    context,
                    () => ref.read(repositoryProvider).addExpense(
                          by: me,
                          amount: amount,
                          category: category,
                          shopId: me.isOwner ? shopId : me.shopId,
                          note: _note.text.trim(),
                          date: me.isOwner ? date : DateTime.now(),
                        ),
                    success: 'Dépense enregistrée.',
                  );
                  if (!mounted) return;
                  setState(() => busy = false);
                  if (ok) context.pop();
                },
          child: const Text('Enregistrer la dépense'),
        ),
      ]),
    );
  }
}
