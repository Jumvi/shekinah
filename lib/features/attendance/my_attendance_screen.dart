import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/format.dart';
import '../../core/period.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import 'browser_punch.dart';
import 'punch.dart';

/// « Ma présence » : pointer, et voir son mois.
class MyAttendanceScreen extends ConsumerStatefulWidget {
  const MyAttendanceScreen({super.key});

  @override
  ConsumerState<MyAttendanceScreen> createState() => _MyAttendanceScreenState();
}

class _MyAttendanceScreenState extends ConsumerState<MyAttendanceScreen> {
  Period month = Period.of(PeriodKind.month);

  String get _home => GoRouterState.of(context).uri.path.startsWith('/seller') ? '/seller' : '/stock';

  @override
  void initState() {
    super.initState();
    // La position est cherchée dès l'ouverture : elle est en général prête au moment de pointer.
    if (ref.read(meProvider).isStaff) warmUpPunchPosition(ref);
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final demo = ref.watch(isDemoProvider);
    final settings = ref.watch(attendanceSettingsProvider).valueOrNull ?? const AttendanceSettings();
    final records = ref.watch(attendanceProvider(attendanceQuery(month, uid: me.id)));
    final current = ref.watch(attendanceProvider(attendanceQuery(Period.of(PeriodKind.month), uid: me.id))).valueOrNull;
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
              else ...[
                // Une touche ici, puis « Confirmer ».
                FilledButton.icon(
                  onPressed: () => showBrowserPunch(context, next),
                  icon: const Icon(Icons.how_to_reg),
                  label: Text('Pointer mon ${next.label.toLowerCase()}'),
                ),
                // Arrivée oubliée, ou pointée sur la tablette et pas encore envoyée.
                if (next == PunchType.arrival)
                  TextButton(
                    onPressed: () => showBrowserPunch(context, PunchType.departure),
                    child: const Text('Pointer mon départ'),
                  ),
                const Text(
                  'Votre position, et une photo si possible, sont jointes au pointage.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ],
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
