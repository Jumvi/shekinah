import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

/// Propriétaire : caisse de chaque vendeur pour un jour, et réouverture d'une caisse fermée par erreur.
class CashSessionsScreen extends ConsumerStatefulWidget {
  const CashSessionsScreen({super.key});

  @override
  ConsumerState<CashSessionsScreen> createState() => _CashSessionsScreenState();
}

class _CashSessionsScreenState extends ConsumerState<CashSessionsScreen> {
  DateTime date = DateTime.now();

  Future<void> _reopen(CashSession s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Rouvrir la caisse de ${s.sellerName} ?'),
        content: const Text('Le vendeur pourra de nouveau vendre, dépenser et encaisser aujourd’hui, '
            'puis devra refermer sa caisse. La réouverture reste inscrite.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Rouvrir')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await runAction(context, () => ref.read(repositoryProvider).reopenCashSession(s, ref.read(meProvider)),
        success: 'Caisse rouverte.');
  }

  @override
  Widget build(BuildContext context) {
    final key = shopDay(date);
    final today = key == shopDay(DateTime.now());
    final names = ref.watch(shopNamesProvider);
    final sessions = ref.watch(cashSessionsOnProvider(key));
    final sellers = (ref.watch(usersProvider).valueOrNull ?? const <UserProfile>[])
        .where((u) => u.active && u.role == Role.seller)
        .toList();

    return Scaffold(
      appBar: appBar('Caisses', subtitle: today ? 'Aujourd’hui' : day(date), actions: [
        IconButton(
          tooltip: 'Choisir le jour',
          icon: const Icon(Icons.calendar_month_outlined),
          onPressed: () async {
            final d = await showDatePicker(
                context: context, initialDate: date, firstDate: DateTime(2025), lastDate: DateTime.now());
            if (d != null) setState(() => date = DateTime(d.year, d.month, d.day, 12));
          },
        ),
      ]),
      body: AsyncView(
        value: sessions,
        builder: (list) {
          final byUid = {for (final s in list) s.uid: s};
          final missing = sellers.where((u) => !byUid.containsKey(u.id)).toList();
          return PageBody(maxWidth: 760, children: [
            const InfoNote(
              text: 'Un vendeur ouvre sa caisse après son pointage d’arrivée, dans les heures de caisse '
                  '(Présences › Horaires). Fermée, elle le reste jusqu’au lendemain : vous seul pouvez la rouvrir.',
            ),
            if (list.isEmpty && missing.isEmpty) const EmptyState('Aucun vendeur.'),
            if (list.isNotEmpty)
              Card(
                child: Column(children: [
                  for (final s in list) ...[
                    if (s != list.first) const Divider(),
                    ListTile(
                      leading: Icon(s.isOpen ? Icons.lock_open : Icons.lock_outline,
                          color: s.isOpen ? AppColors.success : AppColors.navy),
                      title: Text('${s.sellerName} · ${names[s.shopId] ?? ''}',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text([
                        'Ouverte à ${shopTime(s.openedAt)}',
                        if (s.isClosed) 'fermée à ${shopTime(s.closedAt)}',
                        if (s.isClosed) 'compté ${money(s.counted)} · attendu ${money(s.expected)}',
                        if (s.reopenCount > 0) 'rouverte ${s.reopenCount} fois',
                      ].join(' · ')),
                      trailing: s.isClosed
                          ? Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                              if (s.gap.abs() >= 0.01) Tag('Écart ${money(s.gap)}', tone: Tone.danger),
                              if (today) TextButton(onPressed: () => _reopen(s), child: const Text('Rouvrir')),
                            ])
                          : const Tag('Ouverte', tone: Tone.success),
                    ),
                  ],
                ]),
              ),
            if (missing.isNotEmpty) ...[
              const SectionTitle('Caisse pas ouverte'),
              Card(
                child: Column(children: [
                  for (final u in missing)
                    ListTile(
                      leading: const Icon(Icons.remove_circle_outline, color: AppColors.muted),
                      title: Text(u.name),
                      subtitle: Text(names[u.shopId] ?? ''),
                    ),
                ]),
              ),
            ],
          ]);
        },
      ),
    );
  }
}
