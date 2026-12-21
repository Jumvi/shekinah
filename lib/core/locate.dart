import 'dart:async';

import '../models/models.dart';

/// Pourquoi la position n'est pas disponible.
enum LocationIssue {
  /// Localisation de l'appareil éteinte.
  serviceOff,

  /// Refusée cette fois-ci (ou demande restée sans réponse) : on peut redemander.
  denied,

  /// Refusée pour de bon : à rétablir dans les réglages du navigateur ou du téléphone.
  blocked,
}

/// Ce dont la recherche a besoin ; l'appareil le fournit avec le GPS, les tests avec de fausses valeurs.
abstract class PositionSource {
  /// Localisation allumée et autorisée (demandée si besoin) ; null si tout va bien.
  Future<LocationIssue?> access();

  /// Dernière position gardée par le téléphone, avec son heure.
  Future<({PunchPosition position, DateTime at})?> lastKnown();

  /// Positions successives du GPS, de plus en plus précises.
  Stream<PunchPosition> fixes();

  /// Position approximative par le réseau (wifi, antennes).
  Future<PunchPosition?> rough();
}

/// Délais de la recherche. En production ~20 s au plus une fois l'accès donné.
class LocateTimings {
  const LocateTimings({
    this.access = const Duration(seconds: 30),
    this.firstFix = const Duration(seconds: 10),
    this.settle = const Duration(seconds: 4),
    this.total = const Duration(seconds: 15),
    this.fallback = const Duration(seconds: 6),
    this.maxAge = const Duration(minutes: 2),
    this.goodEnough = 30,
  });

  /// Temps laissé pour répondre à la demande d'autorisation.
  final Duration access;

  /// Sans aucune position du GPS au bout de ce temps, on passe aux secours.
  final Duration firstFix;

  /// Après une position, on attend ce temps une meilleure avant de s'arrêter.
  final Duration settle;

  /// Durée maximale d'écoute du GPS.
  final Duration total;

  /// Durée maximale de chaque secours (dernière position, réseau).
  final Duration fallback;

  /// Une dernière position plus vieille que cela est ignorée.
  final Duration maxAge;

  /// Précision (m) suffisante pour s'arrêter tout de suite.
  final double goodEnough;
}

/// Résultat : la position (ou null), le problème d'accès éventuel, et si l'on a abandonné faute de réponse.
typedef LocateResult = ({PunchPosition? position, LocationIssue? issue, bool timedOut});

/// Cherche la position pour un pointage. Revient toujours, quoi que fassent le GPS et les autorisations :
/// au pire avec une position null, et le pointage est alors signalé « sans GPS » par le serveur.
Future<LocateResult> locatePosition(
  PositionSource source, {
  LocateTimings timings = const LocateTimings(),
  void Function(PunchPosition)? onProgress,
  DateTime Function() now = DateTime.now,
}) async {
  final t = timings;
  final LocationIssue? issue;
  try {
    issue = await source.access().timeout(t.access);
  } on TimeoutException {
    return (position: null, issue: LocationIssue.denied, timedOut: true);
  } catch (_) {
    return (position: null, issue: LocationIssue.denied, timedOut: false);
  }
  if (issue != null) return (position: null, issue: issue, timedOut: false);

  // La dernière position connue est lue en même temps : elle sert si le GPS ne répond pas.
  final started = now();
  final last = _bounded(source.lastKnown(), t.fallback);

  PunchPosition? best;
  final done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  var wait = Timer(t.firstFix, finish);
  final limit = Timer(t.total, finish);
  StreamSubscription<PunchPosition>? sub;
  try {
    sub = source.fixes().listen(
      (p) {
        if (done.isCompleted || (best != null && p.accuracy >= best!.accuracy)) return;
        best = p;
        onProgress?.call(p);
        if (p.accuracy <= t.goodEnough) return finish();
        wait.cancel();
        wait = Timer(t.settle, finish);
      },
      onError: (Object _) => finish(),
      onDone: finish,
      cancelOnError: true,
    );
  } catch (_) {
    finish();
  }
  await done.future;
  wait.cancel();
  limit.cancel();
  if (sub != null) unawaited(sub.cancel().catchError((Object _) {}));

  final found = best;
  if (found != null) return (position: found, issue: null, timedOut: false);

  final known = await last;
  if (known != null && started.difference(known.at) <= t.maxAge) {
    onProgress?.call(known.position);
    return (position: known.position, issue: null, timedOut: false);
  }
  final network = await _bounded(source.rough(), t.fallback);
  if (network != null) onProgress?.call(network);
  return (position: network, issue: null, timedOut: network == null);
}

/// Attend au plus [limit] ; une erreur ou un dépassement donnent null.
Future<T?> _bounded<T>(Future<T?> future, Duration limit) =>
    future.timeout(limit, onTimeout: () => null).catchError((Object _) => null);

/// Explication à afficher, et quoi faire.
String locationIssueText(LocationIssue issue, {String retry = 'Réessayez', bool web = false}) => switch (issue) {
      LocationIssue.serviceOff =>
        'La localisation de l’appareil est éteinte. Activez-la (« Position » dans les réglages rapides), puis réessayez.',
      LocationIssue.denied => 'L’accès à la position n’a pas été donné. $retry et choisissez « Autoriser ».',
      LocationIssue.blocked => web
          ? 'La position est bloquée pour ce site. Touchez le cadenas (ou ⓘ) à gauche de l’adresse du site, '
              'mettez « Position » sur « Autoriser », rechargez la page, puis réessayez.'
          : 'La position est bloquée pour l’application. Ouvrez Réglages › Applications › La Shekinah GFS › '
              'Autorisations › Position › « Autoriser », puis réessayez.',
    };
