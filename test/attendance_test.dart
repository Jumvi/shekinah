import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/app/app_root.dart';
import 'package:gestion_boutiques/app/router.dart';
import 'package:gestion_boutiques/core/attendance.dart';
import 'package:gestion_boutiques/data/demo_repository.dart';
import 'package:gestion_boutiques/data/providers.dart';
import 'package:gestion_boutiques/data/punch_device.dart';
import 'package:gestion_boutiques/features/attendance/browser_punch.dart';
import 'package:gestion_boutiques/main.dart';
import 'package:gestion_boutiques/models/models.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show Intl;

void main() {
  setUpAll(() {
    Intl.defaultLocale = 'fr_FR';
    return initializeDateFormatting('fr_FR');
  });

  // Même valeur dans functions/src/attendance.test.ts : les deux langages doivent signer pareil.
  test('signature identique à celle du serveur', () {
    expect(signMessage('secret', 'tab1.59000000'), 'b7ba72e35aa2603b066bf20ba908ca7d');
    final at = DateTime.fromMillisecondsSinceEpoch(59000000 * 30000);
    expect(tabletQr('tab1', 'secret', at), 'GB1.tab1.59000000.b7ba72e35aa2603b066bf20ba908ca7d');
    expect(tabletQr('tab1', 'secret', at.add(const Duration(seconds: 30))), isNot(tabletQr('tab1', 'secret', at)));
  });

  test('heure de la boutique, quel que soit le fuseau', () {
    expect(shopDay(DateTime.utc(2026, 12, 15, 21, 59)), '2026-12-15');
    expect(shopDay(DateTime.utc(2026, 12, 15, 22)), '2026-12-16');
    expect(shopTime(shopInstant('2026-12-15', '08:05')), '08:05');
  });

  group('résumé du mois', () {
    const settings = AttendanceSettings(startDay: '2026-12-07', closedDays: ['2026-12-10']);
    UserProfile user({bool active = true, DateTime? createdAt}) => UserProfile(
        id: 'u', name: 'U', email: '', phone: '', role: Role.seller, shopId: 'k', homeShopId: 'k', active: active,
        permissions: const [], createdAt: createdAt);
    Attendance worked(String day, {String? out = '17:00', int late = 0}) => Attendance(
        uid: 'u', userName: 'U', shopId: 'k', day: day, lateMinutes: late,
        checkIn: shopInstant(day, '08:00'), checkOut: out == null ? null : shopInstant(day, out));
    AttendanceSummary sum(List<Attendance> records, {UserProfile? u}) => summarizeAttendance(
        user: u ?? user(), records: records, settings: settings,
        from: DateTime(2026, 12), to: DateTime(2027, 1), now: shopInstant('2026-12-15', '10:00'));

    test('absences : mise en service, jour fermé, dimanche et jour en cours exclus', () {
      expect(sum([]).absentDays, ['2026-12-07', '2026-12-08', '2026-12-09', '2026-12-11', '2026-12-12', '2026-12-14']);
      expect(sum([], u: user(createdAt: DateTime.utc(2026, 12, 11, 9))).absentDays, ['2026-12-11', '2026-12-12', '2026-12-14']);
      expect(sum([], u: user(active: false)).absent, 0);
    });

    test('heures, retards, départ oublié', () {
      final s = sum([worked('2026-12-07'), worked('2026-12-08', late: 20), worked('2026-12-09', out: null), worked('2026-12-15', out: null)]);
      expect(s.present, 4);
      expect(s.worked, const Duration(hours: 18));
      expect((s.late, s.lateMinutes), (1, 20));
      expect(s.incomplete, 1, reason: 'la journée en cours n’est pas incomplète');
      expect(s.absent, 3);
    });

    test('absence justifiée et absence décidée par un responsable', () {
      final s = sum(const [
        Attendance(uid: 'u', userName: 'U', shopId: 'k', day: '2026-12-07', status: AttendanceStatus.justified),
        Attendance(uid: 'u', userName: 'U', shopId: 'k', day: '2026-12-08', status: AttendanceStatus.absent),
      ]);
      expect((s.present, s.justified, s.absent), (0, 1, 5));
    });

    test('retard : même règle que le serveur', () {
      expect(lateMinutes(shopInstant('2026-12-15', '08:15'), settings, 'k'), 0);
      expect(lateMinutes(shopInstant('2026-12-15', '08:16'), settings, 'k'), 16);
      expect(lateMinutes(shopInstant('2026-12-20', '10:00'), settings, 'k'), 0);
      expect(lateMinutes(shopInstant('2026-12-10', '10:00'), settings, 'k'), 0);
    });
  });

  test('mode test : arrivée, doublon, code faux, correction', () async {
    final r = DemoRepository();
    final at = DateTime.now();
    const inShop = PunchPosition(lat: -10.7167, lng: 25.4667, accuracy: 8);
    Punch punch({PunchType type = PunchType.arrival, String code = demoPunchCode, PunchPosition? position = inShop}) =>
        Punch(
            uid: demoUserId,
            shopId: 'kolwezi-centre',
            type: type,
            at: at,
            signature: '',
            tabletId: 'demo',
            code: code,
            position: position);
    Future<PunchResult> send(Punch p) => r.punchResult(r.declarePunch(p, by: demoUserId)).first;
    Future<Attendance> today() async =>
        (await r.attendance(shopDay(at), '9999', uid: demoUserId).first).single;

    // La boutique est placée sur la carte : hors du rayon ou sans GPS, refusé.
    expect((await send(punch(position: null))).reason, contains('GPS'));
    expect((await send(punch(position: const PunchPosition(lat: -10.7267, lng: 25.4667, accuracy: 20)))).reason,
        contains('périmètre'));
    expect((await send(punch(position: const PunchPosition(lat: -10.7167, lng: 25.4667, mocked: true)))).reason,
        contains('simulée'));
    expect((await send(punch(code: '0000'))).accepted, isFalse);
    expect((await send(punch())).accepted, isTrue);
    expect((await today()).needsReview, isTrue);
    expect((await send(punch())).reason, contains('déjà'));
    await r.correctAttendance(
        uid: (await r.shopUsers('kananga').first).first.id, day: shopDay(at), status: AttendanceStatus.justified, reason: 'Malade');
    final fixed = (await r.attendance(shopDay(at), '9999', shopId: 'kananga').first).single;
    expect(fixed.status, AttendanceStatus.justified);
    expect(fixed.corrections.last.reason, 'Malade');
  });

  test('son propre appareil : accepté puis vérifié, validé ou refusé par le responsable', () async {
    final at = DateTime.now();
    // Données fictives arrêtées avant aujourd'hui : personne n'a encore pointé, quel que soit le jour.
    final r = DemoRepository(now: shopInstant(shopDay(at), '00:00'));
    final seller = (await r.shopUsers('kolwezi-centre').first).first;
    final shop = (await r.shops().first).firstWhere((s) => s.id == 'kolwezi-centre');
    Punch punch(PunchPosition? position, {PunchType type = PunchType.arrival}) => Punch(
        uid: seller.id, shopId: 'kolwezi-centre', type: type, at: at, signature: '', browser: true, position: position);
    Future<PunchResult> send(Punch p) => r.punchResult(r.declarePunch(p, by: seller.id)).first;

    // Position simulée : toujours refusée.
    expect((await send(punch(PunchPosition(lat: shop.lat!, lng: shop.lng!, mocked: true)))).reason, contains('simulée'));
    // Sans code et sans position : accepté, à vérifier.
    final noGps = await send(punch(null));
    expect(noGps.accepted, isTrue);
    expect(noGps.flags, ['noGps']);
    // Ordinateur : à 3 km près, loin de la boutique.
    final far = PunchPosition(lat: shop.lat! + 0.01, lng: shop.lng!, accuracy: 3000);
    expect(ownDevicePunchFlags(shop, far), ['far', 'imprecise']);
    final departure = await send(punch(far, type: PunchType.departure));
    expect(departure.accepted, isTrue);
    expect(departure.flags, ['far', 'imprecise']);

    final day = (await r.attendance(shopDay(at), '9999', uid: seller.id).first).single;
    expect(day.needsReview, isTrue);
    await r.correctAttendance(
        uid: seller.id, day: shopDay(at), status: AttendanceStatus.absent, reason: 'Pointage refusé après vérification');
    final refused = (await r.attendance(shopDay(at), '9999', uid: seller.id).first).single;
    expect(refused.status, AttendanceStatus.absent);
    expect(refused.needsReview, isFalse);
  });

  test('mode test : le nouveau code remplace l’ancien', () async {
    final r = DemoRepository();
    await r.setPunchCode('7305');
    Future<bool?> send(String code) async => (await r
            .punchResult(r.declarePunch(
                Punch(uid: demoUserId, shopId: 'kananga', type: PunchType.arrival, at: DateTime.now(), signature: '',
                    tabletId: 'demo', code: code),
                by: demoUserId))
            .first)
        .accepted;
    expect(await send(demoPunchCode), isFalse);
    expect(await send('7305'), isTrue);
    expect((await r.tabletTeam('demo', 'demo')).any((m) => m.uid == demoUserId), isTrue);
  });

  test('mode test : les données montrent des absences, des retards et des points à vérifier', () async {
    final now = DateTime(2026, 12, 15, 14);
    final r = DemoRepository(now: now);
    final settings = await r.attendanceSettings().first;
    final records = await r.attendance('2026-11-01', '2026-12-16').first;
    final sums = [
      for (final u in (await r.users().first).where((u) => u.isStaff))
        summarizeAttendance(
            user: u, records: records, settings: settings, from: DateTime(2026, 11), to: DateTime(2026, 12, 16), now: now),
    ];
    expect(sums.any((s) => s.absent > 0), isTrue);
    expect(sums.any((s) => s.justified > 0), isTrue);
    expect(sums.any((s) => s.late > 0), isTrue);
    expect(sums.any((s) => s.toReview > 0), isTrue);
  });

  testWidgets('son propre appareil : « Pointer mon arrivée », « Confirmer », arrivée enregistrée', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pump(const Duration(milliseconds: 500));
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    await container.read(repositoryProvider).setView(demoUserId, Role.seller, 'kolwezi-centre');
    await tester.pump(const Duration(milliseconds: 500));
    container.read(routerProvider).go('/seller/attendance');
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    tester.takeException();
    await tester.tap(find.text('Pointer mon arrivée'));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    // Pas de code à taper : la position est déjà là, « Confirmer » suffit.
    expect(find.text('Position trouvée.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Confirmer'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.textContaining('Arrivée enregistrée'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Pointer mon départ'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('position qui ne répond pas : le pointage part quand même, à l’heure du clic', (tester) async {
    final repository = _RecordingRepository();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        isDemoProvider.overrideWithValue(true),
        repositoryProvider.overrideWithValue(repository),
        punchDeviceProvider.overrideWithValue(_SilentDevice()),
        meProvider.overrideWithValue(const UserProfile(
            id: demoUserId, name: 'U', email: '', phone: '', role: Role.seller, shopId: 'kolwezi-centre',
            homeShopId: 'kolwezi-centre', active: true, permissions: [])),
      ],
      child: const MaterialApp(home: BrowserPunchDialog(type: PunchType.arrival)),
    ));
    await tester.pump();
    final before = DateTime.now();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirmer'));
    final after = DateTime.now();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(seconds: 2));
    expect(repository.sent, isNull);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(repository.sent, isNotNull, reason: 'trois secondes d’attente au plus');
    expect(repository.sent!.position, isNull);
    expect(repository.sent!.at.isBefore(before) || repository.sent!.at.isAfter(after), isFalse);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(400, 850), const Size(820, 1180), const Size(1400, 1000)]) {
    testWidgets('les écrans de présence s’ouvrent en ${size.width.round()} px', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
      await tester.pump(const Duration(milliseconds: 500));
      final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));

      Future<void> open(Role role, String path, String expected) async {
        await container.read(repositoryProvider).setView(demoUserId, role, 'kolwezi-centre');
        await tester.pump(const Duration(milliseconds: 500));
        container.read(routerProvider).go(path);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 400));
        }
        final error = tester.takeException();
        expect(error == null || '$error'.contains('overflowed'), isTrue, reason: '$path : $error');
        expect(find.textContaining(expected), findsWidgets, reason: path);
      }

      await open(Role.seller, '/seller/attendance', 'Pointer mon arrivée');
      await tester.tap(find.text('Pointer mon arrivée'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Arrivée enregistrée'), findsNothing); // rien avant « Confirmer »
      await tester.tap(find.widgetWithText(FilledButton, 'Confirmer'));
      for (var i = 0; i < 4; i++) {
        // La réponse passe par un flux qui se ferme hors de l'horloge simulée.
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(find.textContaining('Arrivée enregistrée'), findsOneWidget);
      await tester.tap(find.text('Fermer'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Pointer mon départ'), findsOneWidget);

      await open(Role.seller, '/seller/profile', 'Code personnel choisi');
      await open(Role.seller, '/seller/tablet', 'Joël Kabeya');
      await open(Role.manager, '/stock/team', 'Sarah Kalenga');
      await open(Role.owner, '/owner/attendance/settings', 'Horaire général');
      await open(Role.owner, '/owner/attendance', 'présents sur');
      await tester.tap(find.text('Rapport du mois'));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(find.text('5 employés'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

/// Demande d'accès à la position restée sans réponse.
class _SilentDevice extends DemoPunchDevice {
  _SilentDevice() : super(const {});

  @override
  Future<LocationProblem?> locationAccess() => Completer<LocationProblem?>().future;
}

class _RecordingRepository extends DemoRepository {
  Punch? sent;

  @override
  String declarePunch(Punch p, {required String by, Uint8List? photo, void Function(Object error)? onError}) {
    sent = p;
    return super.declarePunch(p, by: by, photo: photo, onError: onError);
  }
}
