import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../attendance/browser_punch.dart';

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
    if (step == TillStep.needPunch && browserPunchAvailable) {
      // La position est cherchée dès l'arrivée sur cet écran : elle est prête au moment de pointer.
      final tracker = ref.read(punchDeviceProvider).tracker;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(tracker.start()));
    }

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
                      'Pour la rouvrir aujourd’hui (désordre, fermeture par erreur…), demandez-le au propriétaire ou au gérant.',
                },
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.muted),
              ),
              if (step == TillStep.needPunch && browserPunchAvailable)
                // Sur son propre appareil : cette touche, puis « Confirmer ».
                FilledButton.icon(
                  onPressed: () => showBrowserPunch(context, PunchType.arrival),
                  icon: const Icon(Icons.how_to_reg_outlined),
                  label: const Text('Pointer mon arrivée'),
                )
              else if (step == TillStep.needPunch)
                FilledButton.icon(
                  onPressed: () => context.go('/seller/attendance'),
                  icon: const Icon(Icons.how_to_reg_outlined),
                  label: const Text('Aller à Ma présence'),
                ),
              if (step == TillStep.canOpen) const _OpenButton(),
              if (step == TillStep.closed && session.valueOrNull != null) CashReopenRequest(session: session.valueOrNull!),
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

/// Motifs proposés au vendeur pour rouvrir sa caisse le jour même.
const cashReopenReasons = ['Désordre ou bagarre : boutique fermée', 'Caisse fermée par erreur', 'Autre'];

/// Dernière demande de réouverture faite pour cette caisse (la liste est la plus récente d'abord).
AppRequest? lastReopenRequest(List<AppRequest> mine, CashSession session) =>
    mine.where((r) => r.type == 'cash_reopen' && r.payload['sessionId'] == session.id).firstOrNull;

/// Caisse fermée : le vendeur demande sa réouverture ; le propriétaire ou un gérant autorisé décide.
class CashReopenRequest extends ConsumerStatefulWidget {
  const CashReopenRequest({super.key, required this.session});

  final CashSession session;

  @override
  ConsumerState<CashReopenRequest> createState() => _CashReopenRequestState();
}

class _CashReopenRequestState extends ConsumerState<CashReopenRequest> {
  bool busy = false;

  Future<void> _ask() async {
    final answer = await showDialog<({String reason, String note})>(context: context, builder: (_) => const _ReopenDialog());
    if (answer == null || !mounted) return;
    final (:reason, note: text) = answer;
    final me = ref.read(meProvider);
    setState(() => busy = true);
    await runAction(
      context,
      () => ref.read(repositoryProvider).createRequest(
            by: me,
            type: 'cash_reopen',
            summary: 'Rouvrir la caisse de ${me.name}',
            payload: {'sessionId': widget.session.id, 'day': widget.session.day, 'reason': reason, 'note': text},
          ),
      success: 'Demande envoyée. Votre caisse se rouvrira dès qu’elle sera acceptée.',
    );
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final mine = ref.watch(myRequestsProvider).valueOrNull ?? const <AppRequest>[];
    final last = lastReopenRequest(mine, widget.session);
    final closedAt = widget.session.closedAt;
    // Une demande faite avant la dernière fermeture concerne une réouverture déjà passée.
    final current = last != null && (closedAt == null || last.createdAt == null || !last.createdAt!.isBefore(closedAt));
    if (current && last.status == 'pending') {
      return InfoNote(
        text: 'Demande de réouverture envoyée à ${shopTime(last.createdAt)} : en attente du propriétaire ou du gérant. '
            'Votre caisse se rouvrira ici dès qu’elle sera acceptée.',
        tone: Tone.warning,
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (current && last.status == 'rejected')
        const InfoNote(text: 'Votre demande de réouverture a été refusée. Vous pouvez en refaire une en expliquant mieux.',
            tone: Tone.danger),
      OutlinedButton.icon(
        onPressed: busy ? null : _ask,
        icon: const Icon(Icons.lock_reset),
        label: Text(busy ? 'Envoi…' : 'Demander la réouverture'),
      ),
    ]);
  }
}

/// Motif de la demande ; le dialogue garde son champ jusqu'à la fin de son animation.
class _ReopenDialog extends StatefulWidget {
  const _ReopenDialog();

  @override
  State<_ReopenDialog> createState() => _ReopenDialogState();
}

class _ReopenDialogState extends State<_ReopenDialog> {
  final note = TextEditingController();
  String reason = cashReopenReasons.first;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Demander la réouverture'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Le propriétaire ou le gérant reçoit la demande. S’il l’accepte, votre caisse se rouvre '
                'et vous pourrez vendre de nouveau aujourd’hui.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 8),
            RadioGroup<String>(
              groupValue: reason,
              onChanged: (v) => setState(() => reason = v ?? reason),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final r in cashReopenReasons)
                  RadioListTile<String>(value: r, contentPadding: EdgeInsets.zero, title: Text(r)),
              ]),
            ),
            TextField(
              controller: note,
              maxLines: 2,
              decoration: InputDecoration(labelText: reason == 'Autre' ? 'Expliquez (obligatoire)' : 'Précision (facultatif)'),
              onChanged: (_) => setState(() {}),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
          TextButton(
            onPressed: reason == 'Autre' && note.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, (reason: reason, note: note.text.trim())),
            child: const Text('Envoyer la demande'),
          ),
        ],
      );
}
