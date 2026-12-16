import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/attendance.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

/// Envoie un pointage et attend la réponse du serveur. Sans réponse (hors ligne), le pointage reste
/// enregistré sur l'appareil et partira au retour du réseau : `accepted` est alors null.
Future<PunchResult> submitPunch(WidgetRef ref, Punch punch, {Uint8List? photo}) async {
  final repository = ref.read(repositoryProvider);
  final refused = Completer<PunchResult>();
  final id = repository.declarePunch(
    punch,
    by: ref.read(meProvider).id,
    photo: photo,
    onError: (e) {
      if (!refused.isCompleted) refused.complete(PunchResult(accepted: false, reason: 'Envoi refusé : $e'));
    },
  );
  final answer = repository
      .punchResult(id)
      .firstWhere((r) => r.accepted != null)
      .timeout(const Duration(seconds: 10), onTimeout: () => const PunchResult())
      .catchError((Object _) => const PunchResult());
  return Future.any([refused.future, answer]);
}

/// Message affiché après un pointage.
class PunchResultView extends StatelessWidget {
  const PunchResultView({super.key, required this.result, required this.type, required this.at, required this.name});

  final PunchResult result;
  final PunchType type;
  final DateTime at;
  final String name;

  @override
  Widget build(BuildContext context) {
    final (tone, icon, title, text) = switch (result.accepted) {
      true => (
          Tone.success,
          Icons.check_circle,
          '${type.label} enregistré${type == PunchType.arrival ? 'e' : ''} à ${shopTime(at)}',
          result.flags.isEmpty ? name : '$name · à vérifier par le responsable : ${result.flags.map(punchFlagLabel).join(', ')}',
        ),
      false => (Tone.danger, Icons.cancel, 'Pointage refusé', result.reason),
      null => (
          Tone.warning,
          Icons.cloud_off,
          'Gardé sur l’appareil à ${shopTime(at)}',
          '$name · il sera envoyé et vérifié au retour du réseau.',
        ),
    };
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 72, color: toneColor(tone)),
      const SizedBox(height: 12),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(text, textAlign: TextAlign.center),
    ]);
  }
}

/// Étiquettes d'une journée : statut, retard, points à vérifier.
List<Widget> attendanceTags(Attendance a) => [
      if (a.status != AttendanceStatus.present)
        Tag(a.status.label, tone: a.status == AttendanceStatus.absent ? Tone.danger : Tone.info),
      if (a.lateMinutes > 0) Tag('Retard ${a.lateMinutes} min', tone: Tone.warning),
      if (a.needsReview)
        for (final f in a.flags) Tag(punchFlagLabel(f), tone: Tone.danger),
      if (a.corrections.isNotEmpty) const Tag('Corrigé', tone: Tone.info),
    ];
