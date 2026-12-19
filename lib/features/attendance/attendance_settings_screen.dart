import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../owner/shop_location_screen.dart';

const _weekdays = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];

/// Horaires d'une boutique (ouverture, fermeture et caisse), réglés par le propriétaire.
/// Rend vrai s'ils ont été enregistrés.
Future<bool> editShopSchedule(BuildContext context, WidgetRef ref, Shop shop) async {
  final repository = ref.read(repositoryProvider);
  // Déjà chargés par l'écran qui appelle ; sinon on les attend.
  final AttendanceSettings s =
      ref.read(attendanceSettingsProvider).valueOrNull ?? await ref.read(attendanceSettingsProvider.future);
  if (!context.mounted) return false;
  final r = await editSchedule(context, s.scheduleFor(shop.id), title: 'Horaires de ${shop.name}');
  if (r == null || !context.mounted) return false;
  return runAction(
    context,
    () => repository.saveAttendanceSettings(AttendanceSettings(
      startDay: s.startDay ?? shopDay(DateTime.now()),
      general: s.general,
      shops: {...s.shops, shop.id: r},
      closedDays: s.closedDays,
    )),
    success: 'Horaires de ${shop.name} enregistrés.',
  );
}

/// « 08:00 – 17:00 · caisse 08:00 – 17:00 »
String shopHoursText(WorkSchedule s) => 'Ouverte ${s.open} – ${s.close} · caisse ${s.cashOpen} – ${s.cashClose}';

String _scheduleText(WorkSchedule s) =>
    '${s.open} – ${s.close} · ${s.days.map((d) => _weekdays[d - 1]).join(' ')} · tolérance ${s.tolerance} min'
    ' · caisse ${s.cashOpen} – ${s.cashClose}';

/// Propriétaire : horaires, jours fermés, emplacement et tablettes de chaque boutique.
class AttendanceSettingsScreen extends ConsumerWidget {
  const AttendanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(attendanceSettingsProvider);
    final me = ref.watch(meProvider);
    final owner = me.isOwner;
    // Un gérant autorisé règle l'emplacement et la tablette de sa boutique ; les horaires restent au propriétaire.
    final shops = [
      for (final s in ref.watch(shopsProvider).valueOrNull ?? const <Shop>[])
        if (owner || s.id == me.shopId) s,
    ];
    final tablets = ref.watch(tabletsProvider).valueOrNull ?? const <AttendanceTablet>[];
    final thisTablet = ref.watch(thisTabletProvider).valueOrNull;
    final repository = ref.watch(repositoryProvider);

    return Scaffold(
      appBar: appBar(owner ? 'Horaires et emplacements' : 'Emplacement et tablette'),
      body: AsyncView(
        value: value,
        builder: (s) {
          // Le premier enregistrement fixe la date de mise en service.
          Future<void> save({WorkSchedule? general, Map<String, WorkSchedule>? own, List<String>? closedDays}) =>
              runAction(
                context,
                () => repository.saveAttendanceSettings(AttendanceSettings(
                  startDay: s.startDay ?? shopDay(DateTime.now()),
                  general: general ?? s.general,
                  shops: own ?? s.shops,
                  closedDays: closedDays ?? s.closedDays,
                )),
                success: 'Réglages enregistrés.',
              );

          Future<void> addClosedDay() async {
            final now = DateTime.now();
            final d = await showDatePicker(
                context: context,
                initialDate: now,
                firstDate: DateTime(now.year - 1),
                lastDate: DateTime(now.year + 2));
            if (d != null && !s.closedDays.contains(dayKey(d))) await save(closedDays: [...s.closedDays, dayKey(d)]);
          }

          return PageBody(maxWidth: 760, children: [
            if (owner) ...[
              if (s.startDay == null)
                const InfoNote(
                  text:
                      'Enregistrez l’horaire général pour commencer : les absences sont comptées à partir de ce jour-là.',
                  tone: Tone.warning,
                )
              else
                Text('En service depuis le ${day(DateTime.parse(s.startDay!))}',
                    style: const TextStyle(color: AppColors.muted)),
              const SectionTitle('Horaire général'),
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(_scheduleText(s.general)),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: () async {
                        final r = await editSchedule(context, s.general, title: 'Horaire général');
                        if (r != null) await save(general: r);
                      },
                      icon: const Icon(Icons.schedule),
                      label: Text(s.startDay == null
                          ? 'Définir les heures d’ouverture et de fermeture'
                          : 'Modifier les heures d’ouverture et de fermeture'),
                    ),
                  ),
                ]),
              ),
              SectionTitle('Jours fermés', trailing: TextButton(onPressed: addClosedDay, child: const Text('Ajouter'))),
              if (s.closedDays.isEmpty)
                const Text('Aucun. Ajoutez les jours fériés : personne n’y est compté absent.',
                    style: TextStyle(color: AppColors.muted))
              else
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final d in s.closedDays)
                    InputChip(
                      label: Text(day(DateTime.parse(d))),
                      onDeleted: () => save(closedDays: [...s.closedDays]..remove(d)),
                    ),
                ]),
            ],
            for (final shop in shops) ...[
              SectionTitle(shop.name),
              Card(
                child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.place_outlined, color: AppColors.navy),
                    title: const Text('Emplacement'),
                    subtitle: Text(shop.hasLocation
                        ? '${shop.address.isEmpty ? '' : '${shop.address} · '}rayon ${shop.radius} m'
                        : 'Non réglé : la position n’est pas contrôlée'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => openShopLocation(context, shop),
                  ),
                  if (owner) ...[
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.schedule, color: AppColors.navy),
                      title: const Text('Heures d’ouverture et de fermeture'),
                      subtitle: Text(s.shops[shop.id] == null ? 'Horaire général' : _scheduleText(s.shops[shop.id]!)),
                      trailing: s.shops[shop.id] == null
                          ? const Icon(Icons.chevron_right)
                          : IconButton(
                              tooltip: 'Revenir à l’horaire général',
                              icon: const Icon(Icons.undo),
                              onPressed: () => save(own: {...s.shops}..remove(shop.id)),
                            ),
                      onTap: () async {
                        final r = await editSchedule(context, s.scheduleFor(shop.id), title: 'Horaires de ${shop.name}');
                        if (r != null) await save(own: {...s.shops, shop.id: r});
                      },
                    ),
                  ],
                  for (final t in tablets.where((t) => t.shopId == shop.id)) ...[
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.tablet_android, color: AppColors.navy),
                      title: Text(t.name),
                      subtitle:
                          Text(t.id == thisTablet?.tabletId ? 'Cet appareil' : 'Enregistrée le ${day(t.createdAt)}'),
                      trailing: TextButton(
                        onPressed: () => _removeTablet(context, ref, t, isThis: t.id == thisTablet?.tabletId),
                        child: const Text('Retirer'),
                      ),
                    ),
                  ],
                  if (!tablets.any((t) => t.shopId == shop.id && t.id == thisTablet?.tabletId)) ...[
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.add_to_home_screen, color: AppColors.accentDark),
                      title: const Text('Enregistrer cet appareil comme tablette de la boutique'),
                      subtitle: const Text('À faire sur la tablette elle-même'),
                      onTap: () => _registerTablet(context, ref, shop),
                    ),
                  ],
                ]),
              ),
            ],
            const InfoNote(
              text:
                  'Après avoir enregistré la tablette, déconnectez-vous et laissez-y un compte de la boutique ouvert. '
                  'Le pointage s’ouvre depuis « Présence ».',
            ),
          ]);
        },
      ),
    );
  }

  Future<void> _registerTablet(BuildContext context, WidgetRef ref, Shop shop) async {
    final controller = TextEditingController(text: 'Tablette ${shop.name}');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enregistrer cet appareil'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              'Il affichera les QR de pointage de ${shop.name}. Ne le faites que sur la tablette qui reste en boutique, '
              'pas sur votre téléphone.'),
          const SizedBox(height: 16),
          TextField(controller: controller, decoration: const InputDecoration(labelText: 'Nom de la tablette')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (name == null || !context.mounted) return;
    await runAction(context, () async {
      final r = await ref.read(repositoryProvider).registerTablet(shop.id, name);
      await ref.read(punchDeviceProvider).saveTablet((tabletId: r.tabletId, secret: r.secret, shopId: shop.id));
      ref.invalidate(thisTabletProvider);
    }, success: 'Tablette enregistrée pour ${shop.name}.');
  }

  Future<void> _removeTablet(BuildContext context, WidgetRef ref, AttendanceTablet t, {required bool isThis}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Retirer « ${t.name} » ?'),
        content: const Text(
            'On ne pourra plus pointer avec cette tablette. Pour la remettre en service, il faudra l’enregistrer de nouveau.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await runAction(context, () async {
      await ref.read(repositoryProvider).disableTablet(t.id);
      if (isThis) {
        await ref.read(punchDeviceProvider).forgetTablet();
        ref.invalidate(thisTabletProvider);
      }
    }, success: 'Tablette retirée.');
  }
}

Future<WorkSchedule?> editSchedule(BuildContext context, WorkSchedule s, {String title = 'Horaire'}) {
  var open = s.open, close = s.close, cashOpen = s.cashOpen, cashClose = s.cashClose;
  final days = {...s.days};
  final tolerance = TextEditingController(text: '${s.tolerance}');
  return showDialog<WorkSchedule>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
      Future<String> pick(String current) async {
        final p = current.split(':').map(int.parse).toList();
        final t = await showTimePicker(
          context: ctx,
          initialTime: TimeOfDay(hour: p[0], minute: p[1]),
          builder: (c, child) =>
              MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
        );
        return t == null ? current : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      }

      final minutes = int.tryParse(tolerance.text.trim());
      final valid = days.isNotEmpty &&
          open.compareTo(close) < 0 &&
          cashOpen.compareTo(cashClose) < 0 &&
          minutes != null &&
          minutes >= 0 &&
          minutes <= 120;
      return AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Touchez une heure pour la changer.', style: TextStyle(color: AppColors.muted, fontSize: 12)),
            const Text('Boutique', style: TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w600)),
            _TimeRow('Ouverture', open, () async {
              final t = await pick(open);
              if (ctx.mounted) setState(() => open = t);
            }),
            _TimeRow('Fermeture', close, () async {
              final t = await pick(close);
              if (ctx.mounted) setState(() => close = t);
            }),
            const SizedBox(height: 8),
            const Text('Caisse : ouverture permise seulement entre ces heures',
                style: TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w600)),
            _TimeRow('Ouverture de la caisse dès', cashOpen, () async {
              final t = await pick(cashOpen);
              if (ctx.mounted) setState(() => cashOpen = t);
            }),
            _TimeRow('Ouverture de la caisse jusqu’à', cashClose, () async {
              final t = await pick(cashClose);
              if (ctx.mounted) setState(() => cashClose = t);
            }),
            if (cashOpen.compareTo(cashClose) >= 0)
              const Text('L’heure de fin doit être après l’heure de début.',
                  style: TextStyle(color: AppColors.danger, fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  label: Text(_weekdays[d - 1]),
                  labelStyle: TextStyle(color: days.contains(d) ? Colors.white : AppColors.ink),
                  selected: days.contains(d),
                  onSelected: (on) => setState(() => on ? days.add(d) : days.remove(d)),
                ),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: tolerance,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Tolérance avant retard', suffixText: 'min'),
              onChanged: (_) => setState(() {}),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(
            onPressed: valid
                ? () => Navigator.pop(
                    ctx,
                    WorkSchedule(
                        open: open,
                        close: close,
                        days: days.toList()..sort(),
                        tolerance: minutes,
                        cashOpen: cashOpen,
                        cashClose: cashClose))
                : null,
            child: const Text('Enregistrer'),
          ),
        ],
      );
    }),
  );
}

/// Une heure de l'horaire : un bouton qui ouvre l'horloge.
class _TimeRow extends StatelessWidget {
  const _TimeRow(this.label, this.value, this.onTap);

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label)),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(100, 40)),
            onPressed: onTap,
            icon: const Icon(Icons.access_time, size: 18),
            label: Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ]),
      );
}
