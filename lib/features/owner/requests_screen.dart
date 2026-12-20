import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

Tone requestTone(String type) => switch (type) {
      'return' => Tone.info,
      'debt' => Tone.warning,
      'exchange' => Tone.neutral,
      'cash_reopen' => Tone.danger,
      _ => Tone.success,
    };

/// Détail lisible d'une demande, à partir de son contenu.
String requestDetail(AppRequest r) {
  final p = r.payload;
  switch (r.type) {
    case 'return':
      return 'Motif : ${p['reason'] ?? 'non précisé'}';
    case 'exchange':
      final diff = ((p['outQty'] ?? 0) as num) * ((p['outPrice'] ?? 0) as num) - ((p['inQty'] ?? 0) as num) * ((p['inPrice'] ?? 0) as num);
      return 'Rend : ${p['inName']} × ${p['inQty']} · Reçoit : ${p['outName']} × ${p['outQty']} · différence ${money(diff)}';
    case 'debt':
      final discount = (p['discountTotal'] as num?) ?? 0;
      return 'Vente à crédit : les pièces ne sortent du stock qu’après votre confirmation.'
          '${discount > 0 ? '\nRéduction de ${money(discount)} · motif : ${p['discountReason'] ?? 'non signalée par le vendeur'}' : ''}';
    case 'manager_change':
      if (p['action'] == 'setPrice') return 'Nouveau prix proposé : ${money((p['price'] as num?) ?? 0)}';
      final prod = (p['product'] as Map?) ?? const {};
      return 'Nouveau produit · ${prod['brand'] ?? ''} · ${prod['category'] ?? ''} · prix proposé ${money((prod['price'] as num?) ?? 0)}';
    case 'cash_reopen':
      final note = '${p['note'] ?? ''}'.trim();
      return 'Motif : ${p['reason'] ?? 'non précisé'}${note.isEmpty ? '' : ' · $note'}\n'
          'Valider rouvre la caisse du vendeur pour aujourd’hui ; il devra la refermer et la recompter.';
    default:
      return '';
  }
}

/// Page Demandes du propriétaire : rien ne s'applique avant sa validation.
class RequestsScreen extends ConsumerStatefulWidget {
  const RequestsScreen({super.key});

  @override
  ConsumerState<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends ConsumerState<RequestsScreen> {
  String? type;
  final Set<String> busy = {};

  Future<void> _decide(AppRequest r, bool approve) async {
    setState(() => busy.add(r.id));
    await runAction(
      context,
      () => ref.read(repositoryProvider).decideRequest(r.id, approve: approve),
      success: approve ? 'Demande validée : elle est appliquée.' : 'Demande rejetée.',
    );
    if (mounted) setState(() => busy.remove(r.id));
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    // Un gérant ne valide ni les changements de gérant, ni ses propres demandes.
    final requests = ref.watch(pendingRequestsProvider).whenData((all) => me.isOwner
        ? all
        : all.where((r) => r.type != 'manager_change' && r.createdBy != me.id).toList());
    final names = ref.watch(shopNamesProvider);
    return Scaffold(
      appBar: appBar('Demandes', subtitle: '${requests.valueOrNull?.length ?? 0} en attente de votre décision'),
      body: AsyncView(
        value: requests,
        builder: (all) {
          final list = type == null ? all : all.where((r) => r.type == type).toList();
          final cards = [
            for (final r in list)
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Tag(r.typeLabel, tone: requestTone(r.type)),
                  const SizedBox(height: 8),
                  Text(r.summary, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  Text('${names[r.shopId] ?? ''} · ${r.createdByName} · ${dayTime(r.createdAt)}',
                      style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                  const SizedBox(height: 6),
                  Text(requestDetail(r)),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.danger,
                          side: const BorderSide(color: AppColors.danger),
                        ),
                        onPressed: busy.contains(r.id) ? null : () => _decide(r, false),
                        child: const Text('Rejeter'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: AppColors.success, foregroundColor: Colors.white),
                        onPressed: busy.contains(r.id) ? null : () => _decide(r, true),
                        child: const Text('Valider'),
                      ),
                    ),
                  ]),
                ]),
              ),
          ];
          return PageBody(children: [
            ChoiceRow<String?>(
              options: [null, 'cash_reopen', 'return', 'debt', 'exchange', if (me.isOwner) 'manager_change'],
              selected: type,
              label: (t) => switch (t) {
                null => 'Toutes',
                'return' => 'Retours',
                'debt' => 'Dettes',
                'exchange' => 'Échanges',
                'cash_reopen' => 'Caisses',
                _ => 'Gérant',
              },
              onSelected: (t) => setState(() => type = t),
            ),
            if (cards.isEmpty) const EmptyState('Aucune demande en attente.'),
            if (context.isPhone) ...cards else AdaptiveGrid(minItemWidth: 340, maxColumns: 2, children: cards),
          ]);
        },
      ),
    );
  }
}
