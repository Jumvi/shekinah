import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/format.dart';
import '../../core/locate.dart';
import '../../core/period.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import 'punch.dart';

/// « Ma présence » : pointer, et voir son mois.
class MyAttendanceScreen extends ConsumerStatefulWidget {
  const MyAttendanceScreen({super.key});

  @override
  ConsumerState<MyAttendanceScreen> createState() => _MyAttendanceScreenState();
}

class _MyAttendanceScreenState extends ConsumerState<MyAttendanceScreen> {
  Period month = Period.of(PeriodKind.month);
  bool busy = false;

  String get _home => GoRouterState.of(context).uri.path.startsWith('/seller') ? '/seller' : '/stock';

  /// QR de la tablette, puis empreinte. La position est mesurée pendant ce temps.
  Future<void> _punchWithPhone(UserProfile me, PunchType type) async {
    final device = ref.read(punchDeviceProvider);
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text), backgroundColor: AppColors.danger));

    setState(() => busy = true);
    try {
      // Hors du périmètre, le pointage n'est même pas proposé ; le serveur refuse de toute façon.
      final located = await showDialog<LocateResult>(
        context: context,
        barrierDismissible: false,
        builder: (_) => LocatingDialog(type: type),
      );
      if (located == null || !mounted) return; // annulé
      final position = located.position;
      final shop = (ref.read(shopsProvider).valueOrNull ?? const <Shop>[]).where((s) => s.id == me.shopId).firstOrNull;
      final refusal = positionRefusal(shop, position);
      if (refusal != null) {
        final issue = located.issue;
        return say(issue == null ? refusal : locationIssueText(issue, retry: 'Touchez de nouveau « Pointer »'));
      }
      String? qr;
      if (ref.read(isDemoProvider)) {
        if (!await _explainDemoPunch()) return;
        final tablet = (await device.tablet())!;
        qr = tabletQr(tablet.tabletId, tablet.secret, DateTime.now());
      } else {
        qr = await Navigator.of(context, rootNavigator: true)
            .push<String>(MaterialPageRoute(builder: (_) => const _ScanScreen()));
      }
      if (qr == null) return;
      if (!await device.fingerprint('Posez le doigt pour pointer votre ${type.label.toLowerCase()}')) {
        return say('Empreinte non reconnue : rien n’a été enregistré.');
      }
      final key = await device.phoneKey(me.id);
      if (key == null) return say('Ce téléphone n’est plus lié. Ouvrez « Mon profil ».');
      final at = DateTime.now();
      final result = await submitPunch(
        ref,
        Punch(
          uid: me.id,
          shopId: me.shopId ?? '',
          type: type,
          at: at,
          position: position,
          qr: qr,
          signature: signPunch(key, uid: me.id, type: type, at: at, proof: qr),
        ),
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: PunchResultView(result: result, type: type, at: at, name: me.name),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))],
        ),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// En mode test, ni caméra ni capteur : on montre les étapes que la vraie application impose.
  Future<bool> _explainDemoPunch() async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Mode test : étapes simulées'),
          content: const Text('Dans la vraie application, il faut :\n\n'
              '1. scanner le QR affiché sur la tablette de la boutique ;\n'
              '2. poser son doigt sur le téléphone lié à son compte.\n\n'
              'L’empreinte remplace le code personnel. Le code à 4 chiffres est demandé sur la tablette.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simuler le scan et l’empreinte')),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final demo = ref.watch(isDemoProvider);
    final settings = ref.watch(attendanceSettingsProvider).valueOrNull ?? const AttendanceSettings();
    final records = ref.watch(attendanceProvider(attendanceQuery(month, uid: me.id)));
    final current = ref.watch(attendanceProvider(attendanceQuery(Period.of(PeriodKind.month), uid: me.id))).valueOrNull;
    final phoneReady = ref.watch(phoneReadyProvider).valueOrNull ?? false;
    final tablet = ref.watch(thisTabletProvider).valueOrNull;
    final todayKey = shopDay(DateTime.now());
    final today = current?.where((a) => a.day == todayKey).firstOrNull;
    final next = today?.checkIn == null ? PunchType.arrival : PunchType.departure;
    final done = today?.checkOut != null;

    return Scaffold(
      appBar: appBar('Ma présence', subtitle: me.name, actions: [
        if (me.can(ManagerPermission.attendance))
          IconButton(
              tooltip: 'Présences de l’équipe',
              icon: const Icon(Icons.groups_outlined),
              onPressed: () => context.push('/stock/team')),
        if (me.isStaff || demo)
          IconButton(
              tooltip: 'Mon profil', icon: const Icon(Icons.person_outline), onPressed: () => context.push('$_home/profile')),
      ]),
      body: PageBody(maxWidth: 720, children: [
        if (tablet != null && tablet.shopId == me.shopId)
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.navy, foregroundColor: Colors.white),
            onPressed: () => context.push('$_home/tablet'),
            icon: const Icon(Icons.tablet_android),
            label: const Text('Ouvrir le pointage sur cette tablette'),
          ),
        if (!me.isStaff && !demo)
          const InfoNote(text: 'Un super admin ne pointe pas : cet écran montre ce que voit un employé.')
        else
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Aujourd’hui, ${day(DateTime.now())}', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              ValueRow('Arrivée', shopTime(today?.checkIn)),
              ValueRow('Départ', shopTime(today?.checkOut)),
              if (today != null && attendanceTags(today).isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 6, runSpacing: 6, children: attendanceTags(today))),
              const SizedBox(height: 12),
              if (done)
                const InfoNote(text: 'Votre journée est complète.', tone: Tone.success)
              else if (phoneReady) ...[
                FilledButton.icon(
                  onPressed: busy ? null : () => _punchWithPhone(me, next),
                  icon: const Icon(Icons.fingerprint),
                  label: Text(busy ? 'Pointage en cours…' : 'Pointer mon ${next.label.toLowerCase()}'),
                ),
                // Arrivée oubliée, ou pointée sur la tablette et pas encore envoyée.
                if (next == PunchType.arrival)
                  TextButton(
                    onPressed: busy ? null : () => _punchWithPhone(me, PunchType.departure),
                    child: const Text('Pointer mon départ'),
                  ),
              ] else
                _HowToPunch(
                  hasCode: me.hasPunchCode,
                  canLinkHere: ref.watch(punchDeviceProvider).supportsPhonePunch,
                  onProfile: () => context.push('$_home/profile'),
                ),
            ]),
          ),
        SectionTitle('Mon mois', trailing: MonthPicker(month: month, onChanged: (m) => setState(() => month = m))),
        AsyncView(
          value: records,
          builder: (list) {
            final s = summarizeAttendance(user: me, records: list, settings: settings, from: month.start, to: month.end);
            final days = [...list]..sort((a, b) => b.day.compareTo(a.day));
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AppCard(
                child: Column(children: [
                  ValueRow('Jours présents', '${s.present}'),
                  ValueRow('Retards', s.late == 0 ? '0' : '${s.late} · ${s.lateMinutes} min'),
                  ValueRow('Absences', '${s.absent}'),
                  if (s.justified > 0) ValueRow('Absences justifiées', '${s.justified}'),
                  ValueRow('Heures', duration(s.worked)),
                  if (s.incomplete > 0)
                    ValueRow('Pointages incomplets', '${s.incomplete}', valueColor: AppColors.danger),
                ]),
              ),
              const SizedBox(height: 12),
              if (days.isEmpty) const EmptyState('Aucun pointage ce mois.'),
              for (final a in days) Padding(padding: const EdgeInsets.only(bottom: 8), child: DayCard(a)),
            ]);
          },
        ),
      ]),
    );
  }
}

/// « Pointer mon arrivée » : recherche de la position, avec la précision qui s'affine.
/// Se ferme seul avec le résultat (toujours en ~20 s au plus) ; « Annuler » renvoie null.
class LocatingDialog extends ConsumerStatefulWidget {
  const LocatingDialog({super.key, required this.type});

  final PunchType type;

  @override
  ConsumerState<LocatingDialog> createState() => _LocatingDialogState();
}

class _LocatingDialogState extends ConsumerState<LocatingDialog> {
  PunchPosition? _best;

  @override
  void initState() {
    super.initState();
    ref.read(punchDeviceProvider).locate(onProgress: (p) {
      if (mounted) setState(() => _best = p);
    }).then((result) {
      if (mounted) Navigator.of(context).pop(result);
    });
  }

  @override
  Widget build(BuildContext context) {
    final best = _best;
    return AlertDialog(
      title: Text('Pointer mon ${widget.type.label.toLowerCase()}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const LinearProgressIndicator(),
        const SizedBox(height: 16),
        const Text('Recherche de votre position… Restez dans la boutique, près d’une fenêtre si possible.'),
        if (best != null) ...[
          const SizedBox(height: 8),
          Text('Position à ${best.accuracy.round()} m près…', style: const TextStyle(color: AppColors.muted)),
        ],
      ]),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler'))],
    );
  }
}

/// Une journée : date, heures, étiquettes.
class DayCard extends StatelessWidget {
  const DayCard(this.a, {super.key, this.title, this.onTap});

  final Attendance a;
  final String? title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tags = attendanceTags(a);
    return AppCard(
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(title ?? day(DateTime.parse(a.day)), style: const TextStyle(fontWeight: FontWeight.w600))),
          if (a.status == AttendanceStatus.present) Text('${shopTime(a.checkIn)} – ${shopTime(a.checkOut)}'),
        ]),
        if (tags.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 6, runSpacing: 6, children: tags)),
      ]),
    );
  }
}

class MonthPicker extends StatelessWidget {
  const MonthPicker({super.key, required this.month, required this.onChanged});

  final Period month;
  final ValueChanged<Period> onChanged;

  @override
  Widget build(BuildContext context) {
    final start = month.start;
    void go(int delta) => onChanged(Period.of(PeriodKind.month, now: DateTime(start.year, start.month + delta)));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(tooltip: 'Mois précédent', icon: const Icon(Icons.chevron_left), onPressed: () => go(-1)),
      Text(month.label, style: const TextStyle(fontWeight: FontWeight.w600)),
      IconButton(
        tooltip: 'Mois suivant',
        icon: const Icon(Icons.chevron_right),
        onPressed: month.end.isAfter(DateTime.now()) ? null : () => go(1),
      ),
    ]);
  }
}

class _ScanScreen extends StatefulWidget {
  const _ScanScreen();

  @override
  State<_ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<_ScanScreen> {
  bool _found = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: appBar('Scanner le QR de la tablette'),
      body: MobileScanner(
        onDetect: (capture) {
          final qr = capture.barcodes.map((b) => b.rawValue ?? '').where((v) => v.startsWith('GB1.')).firstOrNull;
          if (qr == null || _found) return;
          _found = true;
          Navigator.pop(context, qr);
        },
        errorBuilder: (_, __) => const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: InfoNote(
              text: 'Caméra indisponible. Autorisez-la dans les réglages du téléphone, ou pointez sur la tablette.',
              tone: Tone.danger,
            ),
          ),
        ),
      ),
    );
  }
}

/// Pas de téléphone lié : comment pointer, étape par étape.
///
/// Un navigateur ne pointe pas : sa position n'est pas fiable et il n'a pas d'empreinte.
class _HowToPunch extends StatelessWidget {
  const _HowToPunch({required this.hasCode, required this.canLinkHere, required this.onProfile});

  final bool hasCode;
  final bool canLinkHere;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Comment pointer', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(hasCode
          ? '1. Sur la tablette de la boutique : touchez votre nom, puis tapez votre code à 4 chiffres. '
              'La tablette prend votre photo.'
          : '1. Sur la tablette de la boutique, avec un code à 4 chiffres : choisissez-le d’abord dans « Mon profil ».'),
      const SizedBox(height: 4),
      Text(canLinkHere
          ? '2. Ou avec ce téléphone : liez-le dans « Mon profil », puis pointez ici avec votre empreinte.'
          : '2. Ou avec votre téléphone Android : installez l’application, liez le téléphone dans « Mon profil », '
              'puis pointez avec votre empreinte.'),
      if (!canLinkHere) ...[
        const SizedBox(height: 8),
        const InfoNote(
            text: 'On ne pointe pas depuis un navigateur ou un ordinateur : sa position n’est pas fiable.',
            tone: Tone.info),
      ],
      const SizedBox(height: 4),
      const Text(
          'Pas encore de tablette dans la boutique ? Le propriétaire l’enregistre sur la tablette elle-même : '
          'Présences › Horaires et emplacements › « Enregistrer cet appareil comme tablette ».',
          style: TextStyle(color: AppColors.muted, fontSize: 12)),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: onProfile,
          icon: const Icon(Icons.person_outline),
          label: Text(hasCode ? 'Mon profil' : 'Choisir mon code'),
        ),
      ),
    ]);
  }
}
