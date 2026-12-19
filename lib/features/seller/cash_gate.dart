import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

/// Où en est la caisse du vendeur aujourd'hui.
enum TillStep { loading, needPunch, outsideHours, canOpen, open, closed }

/// Même ordre que les règles Firestore : arrivée acceptée, heures de caisse, une seule ouverture par jour.
TillStep tillStep({
  required CashSession? session,
  required Attendance? today,
  required WorkSchedule schedule,
  required DateTime now,
}) {
  if (session != null) return session.isOpen ? TillStep.open : TillStep.closed;
  if (today?.checkIn == null) return TillStep.needPunch;
  if (!schedule.cashAllowedAt(shopTime(now))) return TillStep.outsideHours;
  return TillStep.canOpen;
}

/// Ventes, dépenses de caisse et encaissements ne s'affichent que caisse ouverte.
/// Les autres rôles n'ont pas de caisse : [child] s'affiche directement.
class CashGate extends ConsumerWidget {
  const CashGate({super.key, required this.child, this.title = 'Caisse', this.showWhenClosed = false});

  final Widget child;
  final String title;

  /// « Ma caisse » reste visible une fois fermée, pour relire la fermeture.
  final bool showWhenClosed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    if (me.role != Role.seller) return child;
    final session = ref.watch(myCashSessionProvider);
    final today = ref.watch(myAttendanceTodayProvider);
    final settings = ref.watch(attendanceSettingsProvider);
    final step = session.isLoading || today.isLoading
        ? TillStep.loading
        : tillStep(
            session: session.valueOrNull,
            today: today.valueOrNull,
            schedule: (settings.valueOrNull ?? const AttendanceSettings()).scheduleFor(me.shopId ?? ''),
            now: DateTime.now(),
          );
    if (step == TillStep.open || (step == TillStep.closed && showWhenClosed)) return child;
    final schedule = (settings.valueOrNull ?? const AttendanceSettings()).scheduleFor(me.shopId ?? '');

    return Scaffold(
      appBar: appBar(title),
      body: step == TillStep.loading
          ? const Center(child: CircularProgressIndicator())
          : PageBody(maxWidth: 560, children: [
              const SizedBox(height: 24),
              Icon(
                switch (step) {
                  TillStep.closed => Icons.lock_outline,
                  TillStep.canOpen => Icons.lock_open_outlined,
                  TillStep.outsideHours => Icons.schedule,
                  _ => Icons.how_to_reg_outlined,
                },
                size: 72,
                color: step == TillStep.canOpen ? AppColors.success : AppColors.navy,
              ),
              Text(
                switch (step) {
                  TillStep.needPunch => 'Pointez votre arrivée',
                  TillStep.outsideHours => 'Caisse hors horaire',
                  TillStep.canOpen => 'Ouvrir ma caisse',
                  _ => 'Caisse fermée',
                },
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              Text(
                switch (step) {
                  TillStep.needPunch => 'La caisse s’ouvre seulement après votre pointage d’arrivée, accepté par le serveur. '
                      'Si vous venez de pointer sans réseau, attendez le retour de la connexion.',
                  TillStep.outsideHours =>
                    'La caisse ne peut être ouverte qu’entre ${schedule.cashOpen} et ${schedule.cashClose} '
                        '(heure de la boutique). Il est ${shopTime(DateTime.now())}.',
                  TillStep.canOpen => 'Arrivée pointée à ${shopTime(today.valueOrNull?.checkIn)}. '
                      'Une fois fermée, la caisse ne se rouvre que demain.',
                  _ => 'Fermée à ${shopTime(session.valueOrNull?.closedAt)}. Elle s’ouvrira demain après votre pointage. '
                      'Seul le propriétaire peut la rouvrir aujourd’hui.',
                },
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.muted),
              ),
              if (step == TillStep.needPunch)
                FilledButton.icon(
                  onPressed: () => context.go('/seller/attendance'),
                  icon: const Icon(Icons.how_to_reg_outlined),
                  label: const Text('Aller à Ma présence'),
                ),
              if (step == TillStep.canOpen) const _OpenButton(),
            ]),
    );
  }
}

class _OpenButton extends ConsumerStatefulWidget {
  const _OpenButton();

  @override
  ConsumerState<_OpenButton> createState() => _OpenButtonState();
}

class _OpenButtonState extends ConsumerState<_OpenButton> {
  bool busy = false;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: AppColors.success, foregroundColor: Colors.white),
        onPressed: busy
            ? null
            : () async {
                setState(() => busy = true);
                await runAction(context, () => ref.read(repositoryProvider).openCashSession(ref.read(meProvider)),
                    success: 'Caisse ouverte.');
                if (mounted) setState(() => busy = false);
              },
        icon: const Icon(Icons.lock_open),
        label: Text(busy ? 'Ouverture…' : 'Ouvrir ma caisse'),
      );
}
