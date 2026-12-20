import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/data_table_card.dart';
import '../../core/format.dart';
import '../../core/period.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../profile/profile_screen.dart';
import 'my_attendance_screen.dart';
import 'punch.dart';

/// Présences de l'équipe : le propriétaire voit toutes les boutiques, un gérant autorisé la sienne.
class TeamAttendanceScreen extends ConsumerStatefulWidget {
  const TeamAttendanceScreen({super.key});

  @override
  ConsumerState<TeamAttendanceScreen> createState() => _TeamAttendanceScreenState();
}

class _TeamAttendanceScreenState extends ConsumerState<TeamAttendanceScreen> {
  bool report = false;
  DateTime selectedDay = startOfToday();
  Period month = Period.of(PeriodKind.month);
  String? shopFilter;

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    if (!me.can(ManagerPermission.attendance)) {
      return Scaffold(
          appBar: appBar('Présences'), body: const EmptyState('Fonction non autorisée par le propriétaire.'));
    }
    final settings = ref.watch(attendanceSettingsProvider).valueOrNull ?? const AttendanceSettings();
    final team = [
      for (final u in ref.watch(teamProvider).valueOrNull ?? const <UserProfile>[])
        if (shopFilter == null || u.homeShopId == shopFilter) u,
    ];
    final period = report ? month : Period.custom(selectedDay, selectedDay);
    final records = ref.watch(attendanceProvider(attendanceQuery(period, shopId: me.isOwner ? null : me.shopId)));
    final rejected = [
      for (final r in ref.watch(rejectedPunchesProvider).valueOrNull ?? const <RejectedPunch>[])
        if (shopFilter == null || r.shopId == shopFilter) r,
    ];

    return Scaffold(
      appBar: appBar('Présences', subtitle: me.isOwner ? 'Toutes les boutiques' : names[me.shopId], actions: [
        if (me.isOwner)
          IconButton(
            tooltip: 'Horaires et emplacements',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/owner/attendance/settings'),
          ),
      ]),
      body: PageBody(children: [
        if (settings.startDay == null)
          InfoNote(
            text: me.isOwner
                ? 'Réglez les horaires et les emplacements pour mettre les présences en service.'
                : 'Le propriétaire n’a pas encore réglé les horaires : les absences ne sont pas comptées.',
            tone: Tone.warning,
            onTap: me.isOwner ? () => context.push('/owner/attendance/settings') : null,
          ),
        ChoiceRow<bool>(
          options: const [false, true],
          selected: report,
          label: (r) => r ? 'Rapport du mois' : 'Jour',
          onSelected: (r) => setState(() => report = r),
        ),
        if (me.isOwner)
          ChoiceRow<String?>(
            options: [null, ...names.keys],
            selected: shopFilter,
            label: (id) => id == null ? 'Toutes' : names[id] ?? '',
            onSelected: (id) => setState(() => shopFilter = id),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: report
              ? MonthPicker(month: month, onChanged: (m) => setState(() => month = m))
              : _DayPicker(day: selectedDay, onChanged: (d) => setState(() => selectedDay = d)),
        ),
        AsyncView(
          value: records,
          builder: (list) => report ? _report(team, list, settings, names) : _day(me, team, list, settings, names),
        ),
        if (rejected.isNotEmpty) ...[
          const SectionTitle('Pointages refusés (7 derniers jours)'),
          for (final r in rejected)
            AppCard(
              onTap: r.photoId == null ? null : () => _showPhoto(context, r.photoId!),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.userName, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(r.reason),
                    Text('${dayTime(r.at)} · ${names[r.shopId] ?? ''}',
                        style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                  ]),
                ),
                if (r.photoId != null) const Icon(Icons.photo_camera_outlined, color: AppColors.muted),
              ]),
            ),
        ],
      ]),
    );
  }

  Widget _day(UserProfile me, List<UserProfile> team, List<Attendance> records, AttendanceSettings settings,
      Map<String, String> names) {
    final key = dayKey(selectedDay);
    final today = shopDay(DateTime.now());
    final byUser = {for (final a in records) a.uid: a};
    // Un compte suspendu n'apparaît que s'il a pointé ce jour-là.
    final people = [for (final u in team) if (u.active || byUser.containsKey(u.id)) u];
    if (people.isEmpty) return const EmptyState('Aucun employé.');

    ({String text, Tone tone}) missing(UserProfile u) {
      if (!settings.isWorkingDay(key, u.homeShopId ?? '')) return (text: 'Jour de repos', tone: Tone.info);
      if (key == today) return (text: 'Pas encore pointé', tone: Tone.warning);
      final start = settings.startDay;
      if (start == null || key.compareTo(start) < 0) return (text: 'Pas de pointage', tone: Tone.info);
      if (u.createdAt != null && key.compareTo(shopDay(u.createdAt!)) < 0) return (text: 'Pas encore employé', tone: Tone.info);
      return (text: 'Absent', tone: Tone.danger);
    }

    final present = people.where((u) => byUser[u.id]?.status == AttendanceStatus.present).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('$present présents sur ${people.length}', style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      for (final u in people)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Builder(builder: (context) {
            final a = byUser[u.id];
            final none = missing(u);
            return AppCard(
              onTap: () => showDialog<void>(
                context: context,
                builder: (_) => _DayDialog(user: u, dayKey: key, record: a, canCorrect: u.id != me.id, canReview: !me.isOwner && u.id != me.id),
              ),
              child: Row(children: [
                UserAvatar(uid: u.id, name: u.name),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(u.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${roleLabel(u.realRole)} · ${names[u.homeShopId] ?? ''}',
                        style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: a == null ? [Tag(none.text, tone: none.tone)] : attendanceTags(a)),
                  ]),
                ),
                if (a?.status == AttendanceStatus.present)
                  Text('${shopTime(a!.checkIn)} – ${shopTime(a.checkOut)}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
              ]),
            );
          }),
        ),
    ]);
  }

  Widget _report(List<UserProfile> team, List<Attendance> records, AttendanceSettings settings, Map<String, String> names) {
    final rows = [
      for (final u in team)
        (
          user: u,
          sum: summarizeAttendance(user: u, records: records, settings: settings, from: month.start, to: month.end),
        ),
    ].where((r) => r.user.active || r.sum.present + r.sum.absent + r.sum.justified > 0).toList();

    return DataTableCard<({UserProfile user, AttendanceSummary sum})>(
      rows: rows,
      initialSort: 0,
      emptyText: 'Aucun employé.',
      countLabel: (n) => '$n employés',
      columns: [
        TableCol('Employé', (r) => Text(r.user.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            sortKey: (r) => r.user.name.toLowerCase()),
        TableCol('Boutique', (r) => Text(names[r.user.homeShopId] ?? '—'), sortKey: (r) => names[r.user.homeShopId] ?? ''),
        TableCol('Présent', (r) => Text('${r.sum.present} j'), sortKey: (r) => r.sum.present, numeric: true),
        TableCol('Absent', (r) => Text('${r.sum.absent} j${r.sum.justified == 0 ? '' : ' + ${r.sum.justified} justifié'}'),
            sortKey: (r) => r.sum.absent, numeric: true),
        TableCol('Retards', (r) => Text(r.sum.late == 0 ? '0' : '${r.sum.late} (${r.sum.lateMinutes} min)'),
            sortKey: (r) => r.sum.lateMinutes, numeric: true),
        TableCol('Heures', (r) => Text(duration(r.sum.worked)), sortKey: (r) => r.sum.worked.inMinutes, numeric: true),
        TableCol('À vérifier', (r) => Text('${r.sum.toReview + r.sum.incomplete}'),
            sortKey: (r) => r.sum.toReview + r.sum.incomplete, numeric: true),
      ],
      onTap: (r) => _showPerson(r.user, records, r.sum),
      mobileTile: (r) => AppCard(
        onTap: () => _showPerson(r.user, records, r.sum),
        child: Column(children: [
          ValueRow(r.user.name, duration(r.sum.worked), bold: true),
          ValueRow('Présent · absent · justifié', '${r.sum.present} · ${r.sum.absent} · ${r.sum.justified} j'),
          ValueRow('Retards', r.sum.late == 0 ? '0' : '${r.sum.late} · ${r.sum.lateMinutes} min'),
          if (r.sum.toReview + r.sum.incomplete > 0)
            ValueRow('À vérifier', '${r.sum.toReview + r.sum.incomplete}', valueColor: AppColors.danger),
        ]),
      ),
    );
  }

  /// Le mois d'une personne : toucher un jour ouvre ce jour dans la liste.
  void _showPerson(UserProfile u, List<Attendance> records, AttendanceSummary sum) {
    final days = records.where((a) => a.uid == u.id).toList()..sort((a, b) => b.day.compareTo(a.day));
    showDialog<void>(
      context: context,
      builder: (ctx) {
        void open(String key) {
          Navigator.pop(ctx);
          setState(() {
            report = false;
            selectedDay = DateTime.parse(key);
          });
        }

        return AlertDialog(
          title: Text(u.name),
          scrollable: true,
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (sum.absentDays.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: InfoNote(
                      text: 'Absences : ${sum.absentDays.map((d) => day(DateTime.parse(d))).join(', ')}', tone: Tone.danger),
                ),
              if (days.isEmpty) const EmptyState('Aucun pointage.'),
              for (final a in days)
                Padding(padding: const EdgeInsets.only(bottom: 8), child: DayCard(a, onTap: () => open(a.day))),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))],
        );
      },
    );
  }
}

class _DayPicker extends StatelessWidget {
  const _DayPicker({required this.day, required this.onChanged});

  final DateTime day;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final today = startOfToday();
    void go(int d) => onChanged(DateTime(day.year, day.month, day.day + d));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(tooltip: 'Jour précédent', icon: const Icon(Icons.chevron_left), onPressed: () => go(-1)),
      TextButton(
        onPressed: () async {
          final picked =
              await showDatePicker(context: context, initialDate: day, firstDate: DateTime(2025), lastDate: today);
          if (picked != null) onChanged(picked);
        },
        child: Text(Period.custom(day, day).start == today ? 'Aujourd’hui' : Period.of(PeriodKind.day, now: day).label),
      ),
      IconButton(
          tooltip: 'Jour suivant',
          icon: const Icon(Icons.chevron_right),
          onPressed: day.isBefore(today) ? () => go(1) : null),
    ]);
  }
}

void _showPhoto(BuildContext context, String id) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Photo du pointage'),
        content: SizedBox(
          width: 320,
          height: 260,
          child: Consumer(
            builder: (_, ref, __) => ref.watch(punchPhotoProvider(id)).when(
                  data: (b) => b == null
                      ? const EmptyState('Photo supprimée, ou pas encore envoyée.')
                      : Image.memory(b, fit: BoxFit.contain),
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => EmptyState(errorText(e)),
                ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))],
      ),
    );

/// Détail d'une journée et correction, avec motif obligatoire.
class _DayDialog extends ConsumerStatefulWidget {
  const _DayDialog({
    required this.user,
    required this.dayKey,
    required this.record,
    required this.canCorrect,
    required this.canReview,
  });

  final UserProfile user;
  final String dayKey;
  final Attendance? record;
  final bool canCorrect;

  /// Valider ou refuser un pointage à vérifier : le travail du gérant de la boutique, pas du propriétaire.
  final bool canReview;

  @override
  ConsumerState<_DayDialog> createState() => _DayDialogState();
}

class _DayDialogState extends ConsumerState<_DayDialog> {
  late AttendanceStatus status = widget.record?.status ?? AttendanceStatus.present;
  late String? checkIn = _time(widget.record?.checkIn);
  late String? checkOut = _time(widget.record?.checkOut);
  final _reason = TextEditingController();
  bool busy = false;

  static String? _time(DateTime? d) => d == null ? null : shopTime(d);

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<String?> _pick(String? current, String fallback) async {
    final parts = (current ?? fallback).split(':').map(int.parse).toList();
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: parts[0], minute: parts[1]),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    return t == null
        ? current
        : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _save() => _send(status: status, checkIn: checkIn, checkOut: checkOut, reason: _reason.text.trim());

  Future<void> _send({
    required AttendanceStatus status,
    required String? checkIn,
    required String? checkOut,
    required String reason,
    String success = 'Correction enregistrée.',
  }) async {
    setState(() => busy = true);
    final ok = await runAction(
      context,
      () => ref.read(repositoryProvider).correctAttendance(
            uid: widget.user.id,
            day: widget.dayKey,
            status: status,
            checkIn: checkIn,
            checkOut: checkOut,
            reason: reason,
          ),
      success: success,
    );
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => busy = false);
  }

  /// Pointage à vérifier : le garder tel quel, ou le refuser (journée comptée absente). Le motif est noté.
  Future<void> _review(Attendance a, {required bool accept}) {
    final why = a.flags.map(punchFlagLabel).join(', ');
    return accept
        ? _send(
            status: AttendanceStatus.present,
            checkIn: _time(a.checkIn),
            checkOut: _time(a.checkOut),
            reason: 'Pointage vérifié et validé ($why).',
            success: 'Pointage validé.',
          )
        : _send(
            status: AttendanceStatus.absent,
            checkIn: null,
            checkOut: null,
            reason: 'Pointage refusé après vérification ($why).',
            success: 'Pointage refusé : journée comptée absente.',
          );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.record;
    final schedule = ref.watch(attendanceSettingsProvider).valueOrNull?.scheduleFor(widget.user.homeShopId ?? '') ??
        const WorkSchedule();
    final valid = _reason.text.trim().isNotEmpty && (status != AttendanceStatus.present || checkIn != null);

    Widget punch(String label, PunchDetails? d) => d == null
        ? const SizedBox.shrink()
        : ValueRow(label, d.label, onTap: d.photoId == null ? null : () => _showPhoto(context, d.photoId!));

    return AlertDialog(
      title: Text(widget.user.name),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(day(DateTime.parse(widget.dayKey)), style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 8),
          if (a != null) ...[
            Wrap(spacing: 6, runSpacing: 6, children: attendanceTags(a)),
            punch('Arrivée pointée', a.arrival),
            punch('Départ pointé', a.departure),
            for (final c in a.corrections)
              Text(
                '${dayTime(c.at)} · ${c.byName} : ${c.reason} (avant : ${shopTime(c.checkInBefore)} – ${shopTime(c.checkOutBefore)})',
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            const SizedBox(height: 8),
          ],
          if (!widget.canReview && widget.canCorrect && a != null && a.needsReview) ...[
            InfoNote(
              text: 'À vérifier : ${a.flags.map(punchFlagLabel).join(', ')}. '
                  'Le gérant de la boutique valide ou refuse ce pointage.',
            ),
            const SizedBox(height: 8),
          ],
          if (widget.canReview && a != null && a.needsReview && a.checkIn != null) ...[
            InfoNote(
              text: 'À vérifier : ${a.flags.map(punchFlagLabel).join(', ')}. '
                  'Touchez l’arrivée ou le départ pour voir la photo.',
              tone: Tone.warning,
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
                  onPressed: busy ? null : () => _review(a, accept: false),
                  icon: const Icon(Icons.close),
                  label: const Text('Refuser'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: busy ? null : () => _review(a, accept: true),
                  icon: const Icon(Icons.check),
                  label: const Text('Valider'),
                ),
              ),
            ]),
            const SizedBox(height: 12),
          ],
          if (!widget.canCorrect)
            const InfoNote(text: 'Vos propres pointages sont corrigés par le propriétaire.')
          else ...[
            const SectionTitle('Corriger'),
            const SizedBox(height: 8),
            ChoiceRow<AttendanceStatus>(
              options: AttendanceStatus.values,
              selected: status,
              label: (s) => s.label,
              onSelected: (s) => setState(() => status = s),
            ),
            if (status == AttendanceStatus.present) ...[
              ValueRow('Arrivée', checkIn ?? 'À choisir', onTap: () async {
                final t = await _pick(checkIn, schedule.open);
                if (mounted) setState(() => checkIn = t);
              }),
              ValueRow('Départ', checkOut ?? 'À choisir', onTap: () async {
                final t = await _pick(checkOut, schedule.close);
                if (mounted) setState(() => checkOut = t);
              }),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: _reason,
              decoration: const InputDecoration(labelText: 'Motif (obligatoire)'),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Fermer')),
        if (widget.canCorrect)
          TextButton(onPressed: busy || !valid ? null : _save, child: const Text('Enregistrer la correction')),
      ],
    );
  }
}
