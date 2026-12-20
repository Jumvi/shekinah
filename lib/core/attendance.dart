import 'dart:convert';

import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../models/models.dart';

/// Les boutiques sont à UTC+2 toute l'année. Même valeur dans functions/src/attendance.ts.
const _shopOffset = Duration(hours: 2);

/// Durée d'affichage d'un QR. Même valeur dans functions/src/attendance.ts.
const qrStepSeconds = 30;

// ---------------------------------------------------------------------------
// Signatures : mêmes messages que functions/src/attendance.ts
// ---------------------------------------------------------------------------

String signMessage(String secret, String message) =>
    Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(message)).toString().substring(0, 32);

/// QR affiché par la tablette à l'instant [now] ; il change toutes les 30 secondes.
String tabletQr(String tabletId, String secret, DateTime now) {
  final step = now.millisecondsSinceEpoch ~/ (qrStepSeconds * 1000);
  return 'GB1.$tabletId.$step.${signMessage(secret, '$tabletId.$step')}';
}

/// [proof] : le QR scanné (téléphone) ou l'identifiant de la tablette.
String signPunch(String secret, {required String uid, required PunchType type, required DateTime at, required String proof}) =>
    signMessage(secret, '$uid.${type.key}.${at.millisecondsSinceEpoch}.$proof');

// ---------------------------------------------------------------------------
// Jours et heures de la boutique
// ---------------------------------------------------------------------------

String _two(int n) => n.toString().padLeft(2, '0');

/// Clé d'un jour : 2026-12-15.
String dayKey(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

/// Jour de la boutique à cet instant, quel que soit le fuseau de l'appareil.
String shopDay(DateTime instant) => dayKey(instant.toUtc().add(_shopOffset));

/// Heure de la boutique : « 08:05 ».
String shopTime(DateTime? instant) {
  if (instant == null) return '—';
  final d = instant.toUtc().add(_shopOffset);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

/// Instant correspondant à une heure de la boutique (« 08:05 »).
DateTime shopInstant(String day, String time) => DateTime.parse('${day}T$time:00Z').subtract(_shopOffset);

/// 7 h 45
String duration(Duration d) => '${d.inMinutes ~/ 60} h ${_two(d.inMinutes % 60)}';

/// Même règle que lateMinutes (functions/src/attendance.ts).
int lateMinutes(DateTime checkIn, AttendanceSettings settings, String shopId) {
  final day = shopDay(checkIn);
  final schedule = settings.scheduleFor(shopId);
  if (!settings.isWorkingDay(day, shopId)) return 0;
  final late = checkIn.difference(shopInstant(day, schedule.open)).inMinutes;
  return late > schedule.tolerance ? late : 0;
}

// ---------------------------------------------------------------------------
// Résumé d'une période
// ---------------------------------------------------------------------------

class AttendanceSummary {
  const AttendanceSummary({
    this.present = 0,
    this.absent = 0,
    this.justified = 0,
    this.late = 0,
    this.lateMinutes = 0,
    this.incomplete = 0,
    this.toReview = 0,
    this.worked = Duration.zero,
    this.absentDays = const [],
  });

  final int present;
  final int absent;
  final int justified;

  /// Nombre de retards et total des minutes.
  final int late;
  final int lateMinutes;

  /// Jours passés sans départ (ou sans arrivée) : leurs heures ne sont pas comptées.
  final int incomplete;
  final int toReview;
  final Duration worked;
  final List<String> absentDays;
}

/// Résume les présences d'une personne de [from] inclus à [to] exclu.
///
/// Une absence est un jour travaillé, terminé et sans pointage, à partir de la mise en service et de
/// la création du compte. Un compte suspendu garde ses pointages mais n'a plus d'absences.
AttendanceSummary summarizeAttendance({
  required UserProfile user,
  required List<Attendance> records,
  required AttendanceSettings settings,
  required DateTime from,
  required DateTime to,
  DateTime? now,
}) {
  final today = shopDay(now ?? DateTime.now());
  final first = dayKey(from), end = dayKey(to);
  final mine = {
    for (final r in records)
      if (r.uid == user.id && r.day.compareTo(first) >= 0 && r.day.compareTo(end) < 0) r.day: r,
  };

  var present = 0, justified = 0, late = 0, minutes = 0, incomplete = 0, toReview = 0;
  var worked = Duration.zero;
  final absentDays = <String>[];
  for (final r in mine.values) {
    if (r.needsReview) toReview++;
    switch (r.status) {
      case AttendanceStatus.justified:
        justified++;
      case AttendanceStatus.absent:
        absentDays.add(r.day);
      case AttendanceStatus.present:
        present++;
        if (r.lateMinutes > 0) {
          late++;
          minutes += r.lateMinutes;
        }
        if (r.worked != null) {
          worked += r.worked!;
        } else if (r.day != today) {
          incomplete++;
        }
    }
  }

  final start = settings.startDay;
  final shopId = user.homeShopId;
  if (start != null && user.active && shopId != null) {
    final created = user.createdAt == null ? '' : shopDay(user.createdAt!);
    for (var d = DateTime.utc(from.year, from.month, from.day);; d = d.add(const Duration(days: 1))) {
      final key = dayKey(d);
      if (key.compareTo(end) >= 0 || key.compareTo(today) >= 0) break;
      if (key.compareTo(start) < 0 || key.compareTo(created) < 0) continue;
      if (!mine.containsKey(key) && settings.isWorkingDay(key, shopId)) absentDays.add(key);
    }
  }

  return AttendanceSummary(
    present: present,
    absent: absentDays.length,
    justified: justified,
    late: late,
    lateMinutes: minutes,
    incomplete: incomplete,
    toReview: toReview,
    worked: worked,
    absentDays: absentDays..sort(),
  );
}

// ---------------------------------------------------------------------------
// Périmètre : même règle que punchFlags et punchRefusal dans functions/src/attendance.ts
// ---------------------------------------------------------------------------

/// Marge maximale accordée pour l'imprécision du GPS, en mètres.
const _maxAccuracyMargin = 100.0;

double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  double rad(double d) => d * math.pi / 180;
  final h = math.pow(math.sin(rad(lat2 - lat1) / 2), 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(rad(lng2 - lng1) / 2), 2);
  return 2 * 6371000 * math.asin(math.sqrt(h));
}

/// Depuis son propre appareil : au-delà de cette précision, en mètres, la position est « imprécise »
/// (MAX_BROWSER_ACCURACY dans functions/src/attendance.ts).
const maxOwnDeviceAccuracy = 150.0;

/// Ce que le responsable devra vérifier pour un pointage depuis son propre appareil : même liste que
/// punchFlags côté serveur. Rien n'y bloque le pointage, sauf une position simulée ([positionRefusal]).
List<String> ownDevicePunchFlags(Shop? shop, PunchPosition? p, {required bool hasPhoto}) => [
      if (p == null)
        'noGps'
      else if (shop != null &&
          shop.hasLocation &&
          distanceMeters(p.lat, p.lng, shop.lat!, shop.lng!) - p.accuracy.clamp(0, _maxAccuracyMargin) > shop.radius)
        'far',
      if (p != null && p.accuracy > maxOwnDeviceAccuracy) 'imprecise',
      if (p?.mocked ?? false) 'mocked',
      if (!hasPhoto) 'noPhoto',
    ];

/// Pourquoi ce pointage serait refusé, ou null s'il est permis.
/// Une boutique pas encore placée sur la carte ne contrôle pas la position.
String? positionRefusal(Shop? shop, PunchPosition? p) {
  // Le serveur refuse une position simulée même si la boutique n'est pas encore sur la carte.
  if (p?.mocked ?? false) return 'Position simulée : désactivez toute application de fausse localisation.';
  if (shop == null || !shop.hasLocation) return null;
  if (p == null) return 'Position GPS introuvable : activez la localisation et réessayez dans la boutique.';
  final margin = p.accuracy.clamp(0, _maxAccuracyMargin);
  if (distanceMeters(p.lat, p.lng, shop.lat!, shop.lng!) - margin > shop.radius) {
    return 'Vous êtes hors du périmètre de la boutique : pointez sur place.';
  }
  return null;
}
