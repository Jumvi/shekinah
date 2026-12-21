import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/core/attendance.dart';
import 'package:gestion_boutiques/core/locate.dart';
import 'package:gestion_boutiques/data/punch_device.dart';
import 'package:gestion_boutiques/models/models.dart';

/// Fausse source : chaque réponse peut être donnée, retardée ou ne jamais venir.
class FakeSource implements PositionSource {
  FakeSource({
    Future<LocationIssue?> Function()? access,
    Future<({PunchPosition position, DateTime at})?> Function()? last,
    Future<PunchPosition?> Function()? rough,
  })  : _access = access ?? (() async => null),
        _last = last ?? (() async => null),
        _rough = rough ?? (() async => null);

  // Créées à la demande, comme sur l'appareil.
  final Future<LocationIssue?> Function() _access;
  final Future<({PunchPosition position, DateTime at})?> Function() _last;
  final Future<PunchPosition?> Function() _rough;
  final gps = StreamController<PunchPosition>();
  bool listened = false;
  bool roughAsked = false;

  @override
  Future<LocationIssue?> access() => _access();
  @override
  Future<({PunchPosition position, DateTime at})?> lastKnown() => _last();
  @override
  Stream<PunchPosition> fixes() {
    listened = true;
    return gps.stream;
  }

  @override
  Future<PunchPosition?> rough() {
    roughAsked = true;
    return _rough();
  }
}

PunchPosition at(double accuracy, {bool mocked = false}) =>
    PunchPosition(lat: -10.7167, lng: 25.4667, accuracy: accuracy, mocked: mocked);

/// Délais courts pour les tests, mêmes proportions qu'en production.
const fast = LocateTimings(
  access: Duration(milliseconds: 300),
  firstFix: Duration(milliseconds: 150),
  settle: Duration(milliseconds: 80),
  total: Duration(milliseconds: 400),
  fallback: Duration(milliseconds: 100),
  maxAge: Duration(minutes: 2),
  goodEnough: 30,
);

/// Une future qui ne se termine jamais : le cas qui faisait tourner l'écran à l'infini.
Future<T> never<T>() => Completer<T>().future;

void main() {
  test('position précise reçue : renvoyée tout de suite', () async {
    final s = FakeSource();
    final watch = Stopwatch()..start();
    final r = locatePosition(s, timings: fast);
    s.gps.add(at(12));
    final result = await r;
    expect(result.position?.accuracy, 12);
    expect(result.issue, isNull);
    expect(result.timedOut, isFalse);
    expect(watch.elapsedMilliseconds, lessThan(80));
    expect(s.roughAsked, isFalse);
  });

  test('la position s’affine : la meilleure est gardée, arrêt dès qu’elle suffit', () async {
    final s = FakeSource();
    final seen = <double>[];
    final r = locatePosition(s, timings: fast, onProgress: (p) => seen.add(p.accuracy));
    s.gps
      ..add(at(200))
      ..add(at(80))
      ..add(at(150)) // moins bonne : ignorée
      ..add(at(25))
      ..add(at(5)); // après l'arrêt : ignorée
    final result = await r;
    expect(result.position?.accuracy, 25);
    expect(seen, [200, 80, 25]);
  });

  test('plus d’amélioration : arrêt après le délai d’attente, avec la meilleure', () async {
    final s = FakeSource();
    final watch = Stopwatch()..start();
    final r = locatePosition(s, timings: fast);
    s.gps.add(at(60));
    final result = await r;
    expect(result.position?.accuracy, 60);
    expect(watch.elapsedMilliseconds, inInclusiveRange(70, 300));
  });

  test('positions qui arrivent sans fin : arrêt à la durée maximale', () async {
    final s = FakeSource();
    final feed = Timer.periodic(const Duration(milliseconds: 40), (t) => s.gps.add(at(500.0 - t.tick)));
    final watch = Stopwatch()..start();
    final result = await locatePosition(s, timings: fast);
    feed.cancel();
    expect(result.position, isNotNull);
    expect(watch.elapsedMilliseconds, inInclusiveRange(350, 600));
  });

  test('GPS muet : dernière position connue récente', () async {
    final s = FakeSource(last: () => Future.value((position: at(40), at: DateTime.now())));
    final result = await locatePosition(s, timings: fast);
    expect(result.position?.accuracy, 40);
    expect(s.roughAsked, isFalse);
  });

  test('GPS muet et dernière position trop vieille : position réseau', () async {
    final old = DateTime.now().subtract(const Duration(minutes: 10));
    final s = FakeSource(last: () => Future.value((position: at(5), at: old)), rough: () => Future.value(at(300)));
    final result = await locatePosition(s, timings: fast);
    expect(result.position?.accuracy, 300);
    expect(result.timedOut, isFalse);
  });

  test('rien ne répond jamais : la recherche revient quand même, sans position', () async {
    final s = FakeSource(last: () => never(), rough: () => never());
    final watch = Stopwatch()..start();
    final result = await locatePosition(s, timings: fast);
    expect(result.position, isNull);
    expect(result.issue, isNull);
    expect(result.timedOut, isTrue);
    // premier fix + deux secours, bien avant la limite globale
    expect(watch.elapsedMilliseconds, lessThan(600));
  });

  test('demande d’autorisation sans réponse : abandon, signalé comme refus', () async {
    final s = FakeSource(access: () => never());
    final result = await locatePosition(s, timings: fast);
    expect(result.issue, LocationIssue.denied);
    expect(result.timedOut, isTrue);
    expect(s.listened, isFalse);
  });

  for (final issue in LocationIssue.values) {
    test('accès impossible ($issue) : on ne cherche pas', () async {
      final s = FakeSource(access: () => Future.value(issue));
      final result = await locatePosition(s, timings: fast);
      expect(result.issue, issue);
      expect(result.position, isNull);
      expect(s.listened, isFalse);
      expect(locationProblemText((issue: issue, detail: null)), isNotEmpty);
    });
  }

  test('accès qui plante : traité comme un refus', () async {
    final s = FakeSource(access: () => Future.error(StateError('plugin')));
    final result = await locatePosition(s, timings: fast);
    expect(result.issue, LocationIssue.denied);
  });

  test('erreur du GPS : on passe tout de suite à la position réseau', () async {
    final s = FakeSource(rough: () => Future.value(at(250)));
    final watch = Stopwatch()..start();
    final r = locatePosition(s, timings: fast);
    s.gps.addError(Exception('GPS'));
    final result = await r;
    expect(result.position?.accuracy, 250);
    expect(watch.elapsedMilliseconds, lessThan(100));
  });

  test('secours qui plantent : pas de position, mais une réponse', () async {
    final s = FakeSource(last: () => Future.error(Exception('a')), rough: () => Future.error(Exception('b')));
    final result = await locatePosition(s, timings: fast);
    expect(result.position, isNull);
    expect(result.timedOut, isTrue);
  });

  test('position simulée : gardée telle quelle, puis refusée au pointage', () async {
    final s = FakeSource();
    final r = locatePosition(s, timings: fast);
    s.gps.add(at(10, mocked: true));
    final result = await r;
    expect(result.position?.mocked, isTrue);
    expect(positionRefusal(null, result.position), contains('simulée'));
  });

  test('la position trouvée est envoyée avec le pointage', () async {
    final s = FakeSource();
    final r = locatePosition(s, timings: fast);
    s.gps.add(at(18));
    final p = (await r).position!;
    expect(p.toMap(), {'lat': -10.7167, 'lng': 25.4667, 'accuracy': 18.0, 'mocked': false});
  });

  test('mode test : position de la boutique, tout de suite', () async {
    final result = await DemoPunchDevice({}).locate();
    expect(result.position?.accuracy, 8);
    expect(await DemoPunchDevice({}).position(), isNotNull);
  });

  group('périmètre de la boutique', () {
    const shop = Shop(id: 'k', name: 'Kolwezi', city: 'Kolwezi', lat: -10.7167, lng: 25.4667, radius: 100);

    test('boutique sans emplacement : position facultative', () {
      expect(positionRefusal(const Shop(id: 'k', name: 'K', city: 'Kolwezi'), null), isNull);
    });
    test('boutique placée et pas de position : refusé', () {
      expect(positionRefusal(shop, null), contains('introuvable'));
    });
    test('dans le rayon : accepté', () {
      expect(positionRefusal(shop, const PunchPosition(lat: -10.7170, lng: 25.4667, accuracy: 10)), isNull);
    });
    test('loin : refusé', () {
      expect(positionRefusal(shop, const PunchPosition(lat: -10.73, lng: 25.4667, accuracy: 10)), contains('hors'));
    });
    test('précision large : marge plafonnée à 100 m', () {
      // ~ 330 m de la boutique : 330 - 100 > 100 même avec une précision annoncée de 5 km.
      expect(positionRefusal(shop, const PunchPosition(lat: -10.7197, lng: 25.4667, accuracy: 5000)), contains('hors'));
      // ~ 170 m : accepté grâce à la marge.
      expect(positionRefusal(shop, const PunchPosition(lat: -10.71825, lng: 25.4667, accuracy: 80)), isNull);
    });
  });
}
