import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/format.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

const _weekdays = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];

String _scheduleText(WorkSchedule s) =>
    '${s.open} – ${s.close} · ${s.days.map((d) => _weekdays[d - 1]).join(' ')} · tolérance ${s.tolerance} min';

/// Propriétaire : horaires, jours fermés, emplacement et tablettes de chaque boutique.
class AttendanceSettingsScreen extends ConsumerWidget {
  const AttendanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(attendanceSettingsProvider);
    final shops = ref.watch(shopsProvider).valueOrNull ?? const <Shop>[];
    final tablets = ref.watch(tabletsProvider).valueOrNull ?? const <AttendanceTablet>[];
    final thisTablet = ref.watch(thisTabletProvider).valueOrNull;
    final repository = ref.watch(repositoryProvider);

    return Scaffold(
      appBar: appBar('Horaires et emplacements'),
      body: AsyncView(
        value: value,
        builder: (s) {
          // Le premier enregistrement fixe la date de mise en service.
          Future<void> save({WorkSchedule? general, Map<String, WorkSchedule>? own, List<String>? closedDays}) => runAction(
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
                context: context, initialDate: now, firstDate: DateTime(now.year - 1), lastDate: DateTime(now.year + 2));
            if (d != null && !s.closedDays.contains(dayKey(d))) await save(closedDays: [...s.closedDays, dayKey(d)]);
          }

          return PageBody(maxWidth: 760, children: [
            if (s.startDay == null)
              const InfoNote(
                text: 'Enregistrez l’horaire général pour commencer : les absences sont comptées à partir de ce jour-là.',
                tone: Tone.warning,
              )
            else
              Text('En service depuis le ${day(DateTime.parse(s.startDay!))}', style: const TextStyle(color: AppColors.muted)),
            const SectionTitle('Horaire général'),
            AppCard(
              onTap: () async {
                final r = await _editSchedule(context, s.general);
                if (r != null) await save(general: r);
              },
              child: ValueRow(_scheduleText(s.general), s.startDay == null ? 'Enregistrer' : 'Modifier'),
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
            for (final shop in shops) ...[
              SectionTitle(shop.name),
              Card(
                child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.place_outlined, color: AppColors.navy),
                    title: const Text('Emplacement'),
                    subtitle: Text(shop.hasLocation
                        ? '${shop.lat!.toStringAsFixed(5)}, ${shop.lng!.toStringAsFixed(5)} · rayon ${shop.radius} m'
                        : 'Non réglé : la position n’est pas contrôlée'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showDialog<void>(context: context, builder: (_) => _LocationDialog(shop)),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.schedule, color: AppColors.navy),
                    title: const Text('Horaire'),
                    subtitle: Text(s.shops[shop.id] == null ? 'Horaire général' : _scheduleText(s.shops[shop.id]!)),
                    trailing: s.shops[shop.id] == null
                        ? const Icon(Icons.chevron_right)
                        : IconButton(
                            tooltip: 'Revenir à l’horaire général',
                            icon: const Icon(Icons.undo),
                            onPressed: () => save(own: {...s.shops}..remove(shop.id)),
                          ),
                    onTap: () async {
                      final r = await _editSchedule(context, s.scheduleFor(shop.id));
                      if (r != null) await save(own: {...s.shops, shop.id: r});
                    },
                  ),
                  for (final t in tablets.where((t) => t.shopId == shop.id)) ...[
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.tablet_android, color: AppColors.navy),
                      title: Text(t.name),
                      subtitle: Text(t.id == thisTablet?.tabletId
                          ? 'Cet appareil'
                          : 'Enregistrée le ${day(t.createdAt)}'),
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
              text: 'Après avoir enregistré la tablette, déconnectez-vous et laissez-y un compte de la boutique ouvert. '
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
          Text('Il affichera les QR de pointage de ${shop.name}. Ne le faites que sur la tablette qui reste en boutique, '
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
        content: const Text('On ne pourra plus pointer avec cette tablette. Pour la remettre en service, il faudra l’enregistrer de nouveau.'),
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

/// Emplacement saisi à la main, ou mesuré sur place.
class _LocationDialog extends ConsumerStatefulWidget {
  const _LocationDialog(this.shop);
  final Shop shop;

  @override
  ConsumerState<_LocationDialog> createState() => _LocationDialogState();
}

class _LocationDialogState extends ConsumerState<_LocationDialog> {
  late final _lat = TextEditingController(text: widget.shop.lat?.toString() ?? '');
  late final _lng = TextEditingController(text: widget.shop.lng?.toString() ?? '');
  late final _radius = TextEditingController(text: '${widget.shop.radius}');
  bool busy = false;
  String? message;

  @override
  void dispose() {
    for (final c in [_lat, _lng, _radius]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _locate() async {
    setState(() {
      busy = true;
      message = null;
    });
    final p = await ref.read(punchDeviceProvider).position(timeout: const Duration(seconds: 25));
    if (!mounted) return;
    setState(() {
      busy = false;
      if (p == null) {
        message = 'Position introuvable. Activez la localisation et autorisez l’application, ou saisissez les coordonnées.';
      } else {
        _lat.text = p.lat.toStringAsFixed(6);
        _lng.text = p.lng.toStringAsFixed(6);
        message = 'Précision : ${p.accuracy.round()} m.${p.accuracy > 50 ? ' Réessayez dehors pour plus de précision.' : ''}';
      }
    });
  }

  Future<void> _save() async {
    final lat = parseAmount(_lat.text), lng = parseAmount(_lng.text), radius = int.tryParse(_radius.text.trim());
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
      return setState(() => message = 'Coordonnées invalides. Exemple : -10.7167 et 25.4667.');
    }
    if (radius == null || radius < 20 || radius > 5000) {
      return setState(() => message = 'Rayon entre 20 et 5 000 mètres.');
    }
    final ok = await runAction(
      context,
      () => ref.read(repositoryProvider).setShopLocation(widget.shop.id, lat: lat, lng: lng, radius: radius),
      success: 'Emplacement enregistré.',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    const signed = TextInputType.numberWithOptions(decimal: true, signed: true);
    return AlertDialog(
      title: Text('Emplacement de ${widget.shop.name}'),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          OutlinedButton.icon(
            onPressed: busy ? null : _locate,
            icon: const Icon(Icons.my_location),
            label: Text(busy ? 'Recherche…' : 'Je suis sur place : utiliser ma position'),
          ),
          const SizedBox(height: 12),
          TextField(controller: _lat, keyboardType: signed, decoration: const InputDecoration(labelText: 'Latitude')),
          const SizedBox(height: 12),
          TextField(controller: _lng, keyboardType: signed, decoration: const InputDecoration(labelText: 'Longitude')),
          const SizedBox(height: 12),
          TextField(
            controller: _radius,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
                labelText: 'Rayon autorisé', suffixText: 'm', helperText: 'Au-delà, le pointage est signalé, pas refusé.'),
          ),
          if (message != null) ...[const SizedBox(height: 12), InfoNote(text: message!)],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(onPressed: busy ? null : _save, child: const Text('Enregistrer')),
      ],
    );
  }
}

Future<WorkSchedule?> _editSchedule(BuildContext context, WorkSchedule s) {
  var open = s.open, close = s.close;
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
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
        );
        return t == null ? current : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      }

      final minutes = int.tryParse(tolerance.text.trim());
      final valid = days.isNotEmpty && open.compareTo(close) < 0 && minutes != null && minutes >= 0 && minutes <= 120;
      return AlertDialog(
        title: const Text('Horaire'),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ValueRow('Ouverture', open, onTap: () async {
              final t = await pick(open);
              if (ctx.mounted) setState(() => open = t);
            }),
            ValueRow('Fermeture', close, onTap: () async {
              final t = await pick(close);
              if (ctx.mounted) setState(() => close = t);
            }),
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
                    ctx, WorkSchedule(open: open, close: close, days: days.toList()..sort(), tolerance: minutes))
                : null,
            child: const Text('Enregistrer'),
          ),
        ],
      );
    }),
  );
}
