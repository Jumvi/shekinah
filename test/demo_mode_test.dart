import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:gestion_boutiques/app/app_root.dart';
import 'package:gestion_boutiques/app/router.dart';
import 'package:gestion_boutiques/core/period.dart';
import 'package:gestion_boutiques/core/discount.dart';
import 'package:gestion_boutiques/core/format.dart';
import 'package:gestion_boutiques/core/widgets.dart';
import 'package:gestion_boutiques/data/demo_repository.dart';
import 'package:gestion_boutiques/data/providers.dart';
import 'package:gestion_boutiques/core/attendance.dart';
import 'package:gestion_boutiques/features/owner/shop_location_screen.dart';
import 'package:gestion_boutiques/features/seller/cash_gate.dart';
import 'package:gestion_boutiques/features/seller/pos_screens.dart';
import 'package:gestion_boutiques/main.dart';
import 'package:gestion_boutiques/models/models.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show Intl;

/// Heures de caisse de toute la journée, pour que les tests ne dépendent pas de l'heure.
Future<void> allDayTill(DemoRepository r) async {
  final s = await r.attendanceSettings().first;
  await r.saveAttendanceSettings(AttendanceSettings(
      startDay: s.startDay,
      general: const WorkSchedule(cashOpen: '00:00', cashClose: '23:59'),
      shops: const {},
      closedDays: s.closedDays));
}

/// Pointe l'arrivée sur la tablette (code du mode test) puis ouvre la caisse du jour.
Future<void> punchAndOpen(DemoRepository r, UserProfile u, {PunchPosition? at}) async {
  await allDayTill(r);
  r.declarePunch(
      Punch(
          uid: u.id,
          shopId: u.shopId!,
          type: PunchType.arrival,
          at: DateTime.now(),
          signature: '',
          tabletId: 'demo',
          code: demoPunchCode,
          position: at),
      by: u.id);
  await Future<void>.delayed(Duration.zero);
  await r.openCashSession(u);
}

const _owner = UserProfile(
    id: 'p', name: 'Propriétaire', email: '', phone: '', role: Role.owner, shopId: null, active: true, permissions: []);

void main() {
  setUpAll(() {
    Intl.defaultLocale = 'fr_FR';
    return initializeDateFormatting('fr_FR');
  });

  Future<ProfitReport> report(DemoRepository r, DateTime now, PeriodKind kind, {String? shopId}) {
    final p = Period.of(kind, now: now);
    return r.profitReport(from: p.start, to: p.end, shopId: shopId);
  }

  // Le 1er du mois à l'aube est le pire cas : presque rien n'a encore été vendu.
  for (final now in [DateTime(2026, 12, 15, 14), DateTime(2027, 1, 1, 0, 5), DateTime(2026, 3, 1, 7)]) {
    test('chaque période a des chiffres le $now', () async {
      final r = DemoRepository(now: now);
      for (final kind in [PeriodKind.day, PeriodKind.week, PeriodKind.month]) {
        final p = await report(r, now, kind);
        expect(p.revenue, greaterThan(0));
        expect(p.pieces, greaterThan(0));
        expect(p.stockValue, greaterThan(0));
        expect(p.expenses, greaterThan(0));
        expect(p.byShop.fold<double>(0, (s, x) => s + x.realProfit), closeTo(p.realProfit, 0.001));
        for (final shop in p.byShop) {
          expect((await report(r, now, kind, shopId: shop.shopId)).revenue, closeTo(shop.revenue, 0.001));
        }
      }
      expect(await r.stockAlerts().first, isNotEmpty);
    });
  }

  group('effets du serveur', () {
    late DemoRepository r;
    const seller = UserProfile(
        id: demoUserId, name: 'Test', email: '', phone: '', role: Role.seller, shopId: 'kananga', active: true, permissions: []);
    const line = SaleLine(productId: 'pneu', name: 'Pneu', qty: 2, unitPrice: 35);
    Future<int> qty(String product, [String shop = 'kananga']) async =>
        (await r.stock(shopId: shop).first).firstWhere((s) => s.productId == product).qty;

    setUp(() async {
      r = DemoRepository();
      await punchAndOpen(r, seller);
    });

    test('une vente sort du stock et entre dans le bénéfice', () async {
      final before = await report(r, DateTime.now(), PeriodKind.day);
      final stock = await qty('pneu');
      await r.createSale(seller: seller, lines: [line], mode: PaymentMode.cash);
      final after = await report(r, DateTime.now(), PeriodKind.day);
      expect(await qty('pneu'), stock - 2);
      expect(after.revenue, closeTo(before.revenue + 70, 0.001));
      expect(after.cogs, closeTo(before.cogs + 52, 0.001));
    });

    test('une dette attend le propriétaire', () async {
      final stock = await qty('pneu');
      await r.createSale(seller: seller, lines: [line], mode: PaymentMode.debt);
      expect(await qty('pneu'), stock);
      final request = (await r.pendingRequests().first).firstWhere((x) => x.shopId == 'kananga');
      await r.decideRequest(request.id, approve: true);
      expect(await qty('pneu'), stock - 2);
    });

    test('une dette confirmée se retrouve et se rembourse en plusieurs fois', () async {
      // Un autre vendeur de Kananga, avec sa propre caisse.
      final other = (await r.users().first).firstWhere((u) => u.role == Role.seller && u.shopId == 'kananga');
      await punchAndOpen(r, other);
      final today = Period.of(PeriodKind.day);
      Future<DebtSummary> debts() async =>
          (await r.profitReport(from: today.start, to: today.end, shopId: 'kananga')).debts;
      final before = await debts();
      await r.createSale(
          seller: seller, lines: [line], mode: PaymentMode.debt, customerName: 'Garage Ilunga', customerPhone: '0812345678');
      expect(await r.openDebts('kananga').first, isEmpty);
      final request = (await r.pendingRequests().first).firstWhere((x) => x.shopId == 'kananga');
      await r.decideRequest(request.id, approve: true);

      // Un autre vendeur de la boutique la retrouve ; une autre boutique ne la voit pas.
      final debt = (await r.openDebts('kananga').first).single;
      expect(debt.customerName, 'Garage Ilunga');
      expect(debt.debt!.remaining, 70);
      expect((await r.openDebts('kolwezi-manika').first).where((s) => s.id == debt.id), isEmpty);

      await r.payDebt(seller: other, sale: debt, amount: 20, mode: PaymentMode.cash);
      expect((await r.sale(debt.id).first)!.debt!.remaining, 50);
      await r.payDebt(seller: other, sale: debt, amount: 60, mode: PaymentMode.cash);
      expect((await r.debtPayments('kananga', debt.id).first).last.isRejected, isTrue);
      await r.payDebt(seller: other, sale: debt, amount: 50, mode: PaymentMode.mobileMoney);

      final settled = (await r.sale(debt.id).first)!;
      expect(settled.debt!.status, 'paid');
      expect(settled.debt!.remaining, 0);
      expect(await r.openDebts('kananga').first, isEmpty);
      final mine = await r.myDebtPaymentsSince('kananga', other.id, DateTime.now().subtract(const Duration(hours: 1))).first;
      expect(mine.where((p) => !p.isRejected).map((p) => p.amount), [20, 50]);

      // Soldée, elle reste dans l'historique, avec tous ses versements.
      final history = await r.debtSales(today.start, today.end, shopId: 'kananga').first;
      expect(history.where((s) => s.id == debt.id).single.debt!.status, 'paid');
      final received = await r.debtPaymentsBetween(today.start, today.end, shopId: 'kananga').first;
      expect(received.where((p) => p.saleId == debt.id).length, 3); // dont le versement refusé

      // Tableau de bord du jour : accordée 70, payée 70, plus rien de dû.
      final after = await debts();
      expect(after.granted - before.granted, closeTo(70, 0.001));
      expect(after.repaid - before.repaid, closeTo(70, 0.001));
      expect(after.unpaid - before.unpaid, closeTo(0, 0.001));
      expect(after.settledCount - before.settledCount, 1);
      expect(after.outstanding - before.outstanding, closeTo(0, 0.001));
    });

    test('le jeu d’essai a une dette ouverte, en retard, déjà entamée', () async {
      final debt = (await r.openDebts('kolwezi-centre').first).single;
      expect(debt.isOverdue, isTrue);
      expect(debt.debt!.paid, 20);
      expect((await r.debtPayments('kolwezi-centre', debt.id).first).single.amount, 20);
    });

    test('une réduction parvient au propriétaire et garde le bénéfice juste', () async {
      final before = await report(r, DateTime.now(), PeriodKind.day);
      const reduced = SaleLine(productId: 'pneu', name: 'Pneu', qty: 2, unitPrice: 32, listPrice: 35);
      await r.createSale(seller: seller, lines: [reduced], mode: PaymentMode.cash, discountReason: 'Grande quantité');
      final s = (await r.discountedSales().first).first;
      expect((s.discountTotal, s.discountReason, s.discountUndeclared, s.total), (6, 'Grande quantité', false, 64));
      expect((await report(r, DateTime.now(), PeriodKind.day)).revenue, closeTo(before.revenue + 64, 0.001));
      // Prix baissé sans être signalé : repéré quand même, y compris pour une dette.
      await r.createSale(
          seller: seller, lines: [const SaleLine(productId: 'pneu', name: 'Pneu', qty: 1, unitPrice: 30)], mode: PaymentMode.debt);
      expect((await r.discountedSales().first).first.discountUndeclared, isTrue);
    });

    test('corriger une quantité garde le coût et laisse une trace', () async {
      final stock = await qty('pneu');
      final p = (await r.product('pneu').first)!;
      Future<void> adjust(int expected) =>
          r.adjustStock(shopId: 'kananga', productId: 'pneu', expectedQty: expected, newQty: stock - 4, reason: 'Inventaire');
      await expectLater(adjust(stock + 1), throwsA(contains('a changé')));
      await adjust(stock);
      expect(await qty('pneu'), stock - 4);
      final after = (await r.product('pneu').first)!;
      expect((after.totalQty, after.avgCost), (p.totalQty - 4, p.avgCost));
      final m = (await r.stockCorrections().first).first;
      expect((m.before, m.after, m.reason), (stock, stock - 4, 'Inventaire'));
    });

    test('toutes les demandes de départ peuvent être validées ou rejetées', () async {
      for (final approve in [true, false]) {
        final repo = DemoRepository();
        final pending = await repo.pendingRequests().first;
        expect(pending.map((x) => x.type).toSet(), {'return', 'exchange', 'debt', 'manager_change'});
        for (final x in pending) {
          await repo.decideRequest(x.id, approve: approve);
        }
        expect(await repo.pendingRequests().first, isEmpty);
      }
    });

    test('une entrée recalcule le coût moyen, un transfert garde le total', () async {
      final p = (await r.product('pneu').first)!;
      await r.createStockEntry(
          shopId: 'kananga', uid: '', lines: [QtyLine(productId: 'pneu', name: '', qty: p.totalQty, unitCost: 30)]);
      expect((await r.product('pneu').first)!.avgCost, closeTo(28, 0.001));

      final here = await qty('pneu');
      await r.createTransfer(fromShopId: 'kananga', toShopId: 'kolwezi-centre', uid: '', lines: const [QtyLine(productId: 'pneu', name: '', qty: 3)]);
      expect(await qty('pneu'), here - 3);
      final t = (await r.incomingTransfers('kolwezi-centre').first).firstWhere((t) => t.fromShopId == 'kananga');
      await r.receiveTransfer(t.id, '');
      expect((await r.product('pneu').first)!.totalQty, p.totalQty * 2);
    });
  });

  group('caisse du vendeur', () {
    const seller = UserProfile(
        id: demoUserId, name: 'Test', email: '', phone: '', role: Role.seller, shopId: 'kananga', active: true, permissions: []);
    const line = SaleLine(productId: 'pneu', name: 'Pneu', qty: 1, unitPrice: 35);
    Future<void> sell(DemoRepository r) => r.createSale(seller: seller, lines: [line], mode: PaymentMode.cash);
    Future<void> spend(DemoRepository r, UserProfile by) => r.addExpense(
        by: by, amount: 3, category: 'Transport', shopId: by.shopId, note: '', date: DateTime.now());

    test('pointage, ouverture, fermeture jusqu’au lendemain, réouverture par le propriétaire', () async {
      final r = DemoRepository();
      await allDayTill(r);
      final today = shopDay(DateTime.now());

      // Sans caisse : ni vente, ni dépense, ni ouverture avant le pointage.
      await expectLater(sell(r), throwsA(contains('Caisse fermée')));
      await expectLater(spend(r, seller), throwsA(contains('Caisse fermée')));
      await expectLater(r.openCashSession(seller), throwsA(contains('Pointez')));

      // Pointage puis ouverture ; une seule ouverture par jour.
      await punchAndOpen(r, seller);
      await expectLater(r.openCashSession(seller), throwsA(contains('déjà')));
      final open = (await r.cashSession(seller.id, today).first)!;
      expect(open.isOpen, isTrue);
      await sell(r);
      await spend(r, seller);

      // Fermée : tout est refusé, même rouvrir soi-même.
      await r.closeCashSession(session: open, salesCash: 35, salesMobile: 0, expensesCash: 3, counted: 30);
      final closed = (await r.cashSession(seller.id, today).first)!;
      expect((closed.isOpen, closed.expected, closed.gap), (false, 32, -2));
      await expectLater(sell(r), throwsA(contains('Caisse fermée')));
      await expectLater(spend(r, seller), throwsA(contains('Caisse fermée')));
      await expectLater(r.openCashSession(seller), throwsA(contains('déjà')));
      final debt = (await r.openDebts('kolwezi-centre').first).single;
      await expectLater(r.payDebt(seller: seller, sale: debt, amount: 5, mode: PaymentMode.cash), throwsA(contains('Caisse fermée')));

      // Le propriétaire rouvre : la vente repasse, la réouverture est comptée.
      await r.reopenCashSession(closed, _owner);
      await sell(r);
      expect((await r.cashSession(seller.id, today).first)!.reopenCount, 1);
      expect((await r.cashSessionsOn(today).first).map((c) => c.uid), [seller.id]);

      // Un gérant ou un magasinier n'a pas de caisse.
      await spend(r, const UserProfile(
          id: 'g', name: 'G', email: '', phone: '', role: Role.manager, shopId: 'kananga', active: true, permissions: []));
    });

    test('hors des heures de caisse, l’ouverture est refusée', () async {
      final r = DemoRepository();
      final s = await r.attendanceSettings().first;
      // Intervalle vide : aucune heure n'est permise.
      await r.saveAttendanceSettings(AttendanceSettings(
          startDay: s.startDay, general: const WorkSchedule(cashOpen: '23:59', cashClose: '23:59')));
      r.declarePunch(
          Punch(uid: seller.id, shopId: 'kananga', type: PunchType.arrival, at: DateTime.now(), signature: '', tabletId: 'demo', code: demoPunchCode),
          by: seller.id);
      await Future<void>.delayed(Duration.zero);
      await expectLater(r.openCashSession(seller), throwsA(contains('La caisse s’ouvre entre 23:59 et 23:59')));
    });

    test('étapes affichées au vendeur', () {
      const schedule = WorkSchedule(cashOpen: '08:00', cashClose: '17:00');
      final morning = DateTime.utc(2026, 12, 15, 7); // 09:00 à la boutique
      final night = DateTime.utc(2026, 12, 15, 16); // 18:00 à la boutique
      final punched = Attendance(uid: 'u', userName: '', shopId: 'k', day: '2026-12-15', checkIn: morning);
      TillStep step(CashSession? s, Attendance? a, DateTime now) =>
          tillStep(session: s, today: a, schedule: schedule, now: now);
      expect(step(null, null, morning), TillStep.needPunch);
      expect(step(null, punched, night), TillStep.outsideHours);
      expect(step(null, punched, morning), TillStep.canOpen);
      const s = CashSession(id: 'u_2026-12-15', uid: 'u', shopId: 'k', sellerName: '', day: '2026-12-15', isOpen: true);
      expect(step(s, punched, night), TillStep.open);
      expect(step(s.close(at: night, salesCash: 0, salesMobile: 0, expensesCash: 0, debtCash: 0, debtMobile: 0, counted: 0), punched, morning),
          TillStep.closed);
      // Par défaut, les heures de caisse sont celles de la boutique.
      expect((const WorkSchedule(open: '07:30', close: '18:00').cashOpen, const WorkSchedule().cashAllowedAt('17:00')), ('07:30', false));
    });
  });

  testWidgets('écrans de la caisse : pointer, ouvrir, fermer, rouvrir par le propriétaire', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    final demo = container.read(repositoryProvider) as DemoRepository;
    void ignoreOverflow() {
      for (Object? e = tester.takeException(); e != null; e = tester.takeException()) {
        expect('$e', anyOf(contains('overflowed'), contains('Multiple exceptions')));
      }
    }

    Future<void> open(String path) async {
      container.read(routerProvider).go(path);
      await tester.pumpAndSettle();
      ignoreOverflow();
    }

    await tester.runAsync(() => allDayTill(demo));
    await demo.setView(demoUserId, Role.seller, 'kolwezi-centre');
    await tester.pumpAndSettle();
    await open('/seller');
    expect(find.text('Pointez votre arrivée'), findsOneWidget);
    await open('/seller/expense');
    expect(find.text('Pointez votre arrivée'), findsOneWidget);

    // Arrivée pointée : le bouton d'ouverture apparaît.
    demo.declarePunch(
        Punch(
            uid: demoUserId,
            shopId: 'kolwezi-centre',
            type: PunchType.arrival,
            at: DateTime.now(),
            signature: '',
            tabletId: 'demo',
            code: demoPunchCode,
            position: const PunchPosition(lat: -10.7167, lng: 25.4667, accuracy: 8)),
        by: demoUserId);
    await tester.pumpAndSettle();
    await open('/seller');
    await tester.tap(find.widgetWithText(FilledButton, 'Ouvrir ma caisse'));
    await tester.pumpAndSettle();
    ignoreOverflow();
    expect(find.text('Pointez votre arrivée'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Ouvrir ma caisse'), findsNothing);

    // Fermeture avec confirmation.
    await open('/seller/cash');
    expect(find.textContaining('Caisse ouverte depuis'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Montant compté dans le tiroir'), '0');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Fermer la caisse'));
    await tester.pumpAndSettle();
    expect(find.text('Fermer la caisse ?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Fermer la caisse'));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('Caisse fermée à'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Fermer la caisse'), findsNothing);
    await open('/seller');
    expect(find.text('Caisse fermée'), findsOneWidget);
    await open('/seller/checkout');
    expect(find.text('Caisse fermée'), findsOneWidget);

    // Le vendeur demande la réouverture (désordre, fermeture par erreur).
    await tester.tap(find.widgetWithText(OutlinedButton, 'Demander la réouverture'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Caisse fermée par erreur'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Envoyer la demande'));
    await tester.pumpAndSettle();
    ignoreOverflow();
    expect(find.textContaining('en attente du propriétaire ou du gérant'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Demander la réouverture'), findsNothing);

    // Le propriétaire valide la demande : la caisse se rouvre.
    await demo.setView(demoUserId, Role.owner, null);
    await tester.pumpAndSettle();
    await open('/owner/requests');
    expect(find.text('CAISSE'), findsWidgets);
    expect(find.textContaining('Caisse fermée par erreur'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Valider').first);
    await tester.pumpAndSettle();
    ignoreOverflow();
    await open('/owner/cash');
    expect(find.text('Ouverte'), findsOneWidget);
    expect(find.text('CAISSE PAS OUVERTE'), findsOneWidget); // les autres vendeurs n'ont pas ouvert
    expect(find.text('Joël Kabeya'), findsOneWidget);

    await demo.setView(demoUserId, Role.seller, 'kolwezi-centre');
    await tester.pumpAndSettle();
    await open('/seller/cash');
    expect(find.textContaining('rouverte à'), findsOneWidget);

    // Refermée, le propriétaire peut aussi la rouvrir directement depuis « Caisses ».
    await tester.enterText(find.widgetWithText(TextField, 'Montant compté dans le tiroir'), '0');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Fermer la caisse'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Fermer la caisse'));
    await tester.pumpAndSettle();
    ignoreOverflow();
    await demo.setView(demoUserId, Role.owner, null);
    await tester.pumpAndSettle();
    await open('/owner/cash');
    await tester.tap(find.widgetWithText(TextButton, 'Rouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Rouvrir').last);
    await tester.pumpAndSettle();
    ignoreOverflow();
    expect(find.text('Ouverte'), findsOneWidget);
  });

  testWidgets('adresse d’une boutique : listes préremplies, ville connue sans province', (tester) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    container.read(routerProvider).go('/owner/shops');
    await tester.pumpAndSettle();
    expect(find.textContaining('N° 12, avenue Lumumba, quartier Centre-ville, commune Dilala, Kolwezi, Lualaba'), findsOneWidget);
    await tester.tap(find.byTooltip('Adresse et emplacement').at(1)); // Kolwezi Centre
    await tester.pumpAndSettle();
    expect(find.text('Lualaba'), findsOneWidget);
    expect(find.text('Ville de Kolwezi'), findsOneWidget);
    expect(find.text('Dilala'), findsOneWidget);
    expect(find.text('Je suis sur place : ma position'), findsOneWidget);
    tester.takeException(); // tuiles de la carte : pas de réseau dans les tests
  });

  testWidgets('horaires dans Boutiques, et après la création d’une boutique', (tester) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    final demo = container.read(repositoryProvider) as DemoRepository;
    container.read(routerProvider).go('/owner/shops');
    await tester.pumpAndSettle();
    expect(find.textContaining('Ouverte 08:00 – 17:00 · caisse 08:00 – 17:00'), findsNWidgets(3));

    // L'horloge ouvre les horaires de la boutique ; enregistrer les rend propres à celle-ci.
    await tester.tap(find.byTooltip('Horaires et caisse').first); // Kananga
    await tester.pumpAndSettle();
    expect(find.text('Horaires de Kananga'), findsOneWidget);
    expect(find.text('Ouverture de la caisse dès'), findsOneWidget);
    final toleranceField = find.widgetWithText(TextField, 'Tolérance avant retard');
    await tester.ensureVisible(toleranceField);
    await tester.pumpAndSettle();
    await tester.enterText(toleranceField, '5');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    final saved = (await tester.runAsync(() => demo.attendanceSettings().first))!;
    expect(saved.shops['kananga']?.tolerance, 5);
    expect(saved.shops.containsKey('kolwezi-centre'), isFalse);

    // Nouvelle boutique : nom, puis emplacement, puis horaires.
    await tester.tap(find.text('Ajouter'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Nom de la boutique'), 'Likasi');
    await tester.tap(find.widgetWithText(TextButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Adresse et emplacement'), findsWidgets);
    // Quitter l'emplacement sans l'enregistrer.
    Navigator.of(tester.element(find.byType(ShopLocationScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Horaires de Likasi'), findsOneWidget);
    // Débordements dus à la police des tests, tuiles de la carte sans réseau.
    while (tester.takeException() != null) {}
  });

  testWidgets('« Je suis sur place » place le point avec sa précision', (tester) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    container.read(routerProvider).go('/owner/shops');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Adresse et emplacement').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Je suis sur place : ma position'));
    // Recherche de l'adresse : pas de réseau dans les tests, elle répond vite par un échec.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    // Le point est placé avec sa précision ; sans réseau dans les tests, l'adresse reste à saisir.
    expect(find.textContaining('Point placé (position à 8 m près)'), findsOneWidget);
    expect(find.text('Je suis sur place : ma position'), findsOneWidget); // mesure terminée
    while (tester.takeException() != null) {}
  });

  testWidgets('« Je suis sur place » dans une autre province : la province suit la ville', (tester) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Réponse réelle d'OpenStreetMap pour un point de Kolwezi.
    final kolwezi = MockClient((_) async => http.Response.bytes(
        utf8.encode(jsonEncode({
          'display_name': 'Avenue Lusanga, Kolwezi, Mutshatsha, Lualaba, République démocratique du Congo',
          'address': {
            'road': 'Avenue Lusanga',
            'city': 'Kolwezi',
            'county': 'Mutshatsha',
            'state': 'Lualaba',
            'ISO3166-2-lvl4': 'CD-LU',
            'country_code': 'cd',
          },
        })),
        200));
    await http.runWithClient(() async {
      await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
      container.read(routerProvider).go('/owner/shops');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Adresse et emplacement').first); // Kananga, Kasaï-Central
      await tester.pumpAndSettle();
      await tester.tap(find.text('Je suis sur place : ma position'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }, () => kolwezi);
    expect(find.textContaining('Rempli : province, ville, avenue'), findsOneWidget);
    expect(find.text('Lualaba'), findsOneWidget);
    expect(find.text('Kasaï-Central'), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('dettes : bilan au tableau de bord (jour à année) et historique', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));

    // Tableau de bord : le bloc des dettes, et le choix « Année ».
    expect(find.text('DETTES CLIENTS'), findsOneWidget);
    expect(find.text('Dettes accordées'), findsOneWidget);
    expect(find.text('Dettes payées'), findsOneWidget);
    expect(find.text('Dettes non payées'), findsOneWidget);
    expect(find.text('Reste dû au total'), findsOneWidget);
    await tester.tap(find.text('Année').first);
    await tester.pumpAndSettle();
    expect(container.read(periodProvider).kind, PeriodKind.year);
    expect(find.textContaining('Année ${DateTime.now().year}'), findsWidgets);

    // Historique : la dette du jeu d'essai (ouverte, entamée) et son versement.
    await tester.tap(find.text('Dettes accordées'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Historique'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dettes accordées ('), findsOneWidget);
    expect(find.text('VERSEMENTS REÇUS'), findsOneWidget);
    expect(find.text('Aucun versement sur cette période.'), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('catalogue de départ : importer depuis Stock, prix à fixer et icônes', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    container.read(routerProvider).go('/owner/stock');
    await tester.pumpAndSettle();
    final before = container.read(productsProvider).value!.length;
    expect(find.textContaining('Catalogue presque vide'), findsOneWidget);
    await tester.tap(find.textContaining('Catalogue presque vide'));
    await tester.pumpAndSettle();
    expect(find.text('Catalogue de départ'), findsWidgets);
    expect(find.text('Bajaj RE'), findsOneWidget);

    // Par défaut : Bajaj RE, SK et les roulements standard, relevés du cahier.
    await tester.tap(find.textContaining('Importer '));
    await tester.pumpAndSettle();
    final after = container.read(productsProvider).value!;
    expect(after.length, greaterThan(before + 100));
    expect(after.any((p) => p.brand == 'SK' && p.name == 'Triangle avant'), isTrue);

    // Retour au stock : les pièces sans prix sont signalées.
    expect(find.text('Prix à fixer'), findsWidgets);
    while (tester.takeException() != null) {}
  });

  testWidgets('accueil : chacun choisit francs ou dollars, francs par défaut', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    container.read(routerProvider).go('/owner');
    await tester.pumpAndSettle();

    expect(container.read(meProvider).showsDollars, isFalse);
    expect(find.textContaining(' FC'), findsWidgets);
    expect(find.textContaining(RegExp(r'\d \$$')), findsNothing);

    await tester.tap(find.text('\$'));
    await tester.pumpAndSettle();
    expect(container.read(meProvider).showsDollars, isTrue);
    expect(find.textContaining(RegExp(r'\d \$$')), findsWidgets);

    await tester.tap(find.text('FC'));
    await tester.pumpAndSettle();
    expect(container.read(meProvider).showsDollars, isFalse);
    while (tester.takeException() != null) {}
  });

  testWidgets('tous les rôles s’affichent', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    expect(find.text('Tableau de bord'), findsOneWidget);
    expect(find.textContaining('Mode test'), findsWidgets);

    ProviderContainer container() => ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    final demo = container().read(repositoryProvider);
    for (final role in Role.values) {
      await demo.setView(demoUserId, role, 'kolwezi-centre');
      await tester.pumpAndSettle();
      // La police des tests est plus large que la vraie : on ne juge pas les débordements ici.
      final error = tester.takeException();
      expect(error == null || '$error'.contains('overflowed'), isTrue, reason: '${role.name} : $error');
    }
  });

  test('réductions et boutique ouverte : mêmes règles que le serveur', () {
    final d = saleDiscount(const [
      SaleLine(productId: 'pneu', name: '', qty: 10, unitPrice: 32, listPrice: 35),
      SaleLine(productId: 'bougie', name: '', qty: 1, unitPrice: 2),
    ], (id) => id == 'pneu' ? 35 : 3);
    expect((d.total, d.undeclared, d.lines.last.listPrice), (31, true, 3));

    String? shop(String? view) =>
        activeShop(realRole: Role.manager, shopId: 'a', shopIds: const ['a', 'b'], viewShopId: view);
    expect([shop(null), shop('b'), shop('c')], ['a', 'b', 'a']);
    expect(activeShop(realRole: Role.seller, shopId: 'a', viewShopId: 'b'), 'a');
  });

  for (final width in [390.0, 1400.0]) {
    testWidgets('vente réduite puis correction, vues par le propriétaire en ${width.toInt()} px', (tester) async {
      tester.view.physicalSize = Size(width, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
      final demo = container.read(repositoryProvider);
      void checkErrors() {
        for (Object? e = tester.takeException(); e != null; e = tester.takeException()) {
          expect('$e', anyOf(contains('overflowed'), contains('Multiple exceptions')));
        }
      }

      Future<void> open(String path) async {
        container.read(routerProvider).go(path);
        await tester.pumpAndSettle();
        checkErrors();
      }

      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
        checkErrors();
      }

      // Vendeur : prix réduit, motif obligatoire. Il pointe et ouvre sa caisse d'abord.
      await demo.setView(demoUserId, Role.seller, 'kolwezi-centre');
      await tester.pumpAndSettle();
      checkErrors();
      await tester.runAsync(() => punchAndOpen(demo as DemoRepository, container.read(meProvider),
          at: const PunchPosition(lat: -10.7167, lng: 25.4667, accuracy: 8)));
      await tester.pumpAndSettle();
      container.read(cartProvider.notifier).add(container.read(productsProvider).value!.firstWhere((p) => p.id == 'piston'));
      await open('/seller/checkout');
      FilledButton confirm() => tester.widget(find.widgetWithText(FilledButton, 'Valider la vente'));
      expect(confirm().onPressed, isNotNull);
      await tap(find.text('Kit piston et segments').last);
      await tester.enterText(find.widgetWithText(TextField, 'Prix par pièce'), '41');
      await tester.pumpAndSettle();
      expect(find.text('Pas plus que le prix catalogue'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Prix par pièce'), '36,5');
      await tester.pumpAndSettle();
      await tap(find.text('Appliquer'));
      expect(confirm().onPressed, isNull);
      await tap(find.text('Client fidèle'));
      await tap(find.text('Valider la vente'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Vendeur : retrouve la dette d'un client et encaisse une partie.
      await open('/seller/menu');
      await tap(find.text('Dettes clients'));
      expect(find.text('En retard'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Nom ou téléphone du client'), 'inconnu');
      await tester.pumpAndSettle();
      expect(find.text('Moto-taxi Kasongo'), findsNothing);
      await tester.enterText(find.widgetWithText(TextField, 'Nom ou téléphone du client'), 'kasongo');
      await tester.pumpAndSettle();
      await tap(find.text('Moto-taxi Kasongo'));
      expect(find.widgetWithText(TextField, '50'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Montant reçu du client'), '30');
      await tester.pumpAndSettle();
      await tap(find.text('Encaisser'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      // 70 $ : 20 versés au départ, puis 30 : il reste 20.
      expect(find.widgetWithText(ValueRow, money(50)), findsOneWidget);
      expect(find.widgetWithText(ValueRow, money(20)), findsOneWidget);
      await open('/seller/cash');
      expect(find.text('Dettes encaissées (espèces)'), findsOneWidget);

      // Gérant (super admin en vue gérant : toutes les autorisations) : corrige sa boutique seulement.
      await demo.setView(demoUserId, Role.manager, 'kolwezi-centre');
      await tester.pumpAndSettle();
      await open('/stock/product/piston');
      expect(find.text('Coût de revient'), findsOneWidget);
      expect(find.text('Ajouter une photo'), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      await tap(find.byIcon(Icons.edit_outlined));
      await tester.enterText(find.widgetWithText(TextField, 'Quantité comptée'), '7');
      await tester.enterText(find.widgetWithText(TextField, 'Motif (obligatoire)'), 'Inventaire test');
      await tester.pumpAndSettle();
      await tap(find.text('Enregistrer'));

      // Magasinier : consulte.
      await demo.setView(demoUserId, Role.storekeeper, 'kolwezi-centre');
      await tester.pumpAndSettle();
      await open('/stock/product/piston');
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.text('Modifier la fiche'), findsNothing);

      // Propriétaire : modifie toute la fiche du produit depuis un seul formulaire.
      await demo.setView(demoUserId, Role.owner, null);
      await tester.pumpAndSettle();
      await open('/owner/stock/product/piston');
      await tap(find.text('Modifier la fiche'));
      expect(find.text('Enregistrer les modifications'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, 'Nom du produit'), 'Piston renforcé');
      await tester.enterText(find.widgetWithText(TextFormField, 'Référence (facultatif)'), 'PR-150');
      await tester.pumpAndSettle();
      await tap(find.text('Enregistrer les modifications'));
      expect(find.text('Piston renforcé'), findsWidgets);
      expect(find.textContaining('réf. PR-150'), findsOneWidget);

      // Propriétaire : tout est là, puis le compteur revient à zéro.
      await demo.setView(demoUserId, Role.owner, null);
      await tester.pumpAndSettle();
      // Réduction, correction, réduction et correction du jeu d'essai, deux versements de dette.
      expect(container.read(newNoticesProvider), 6);
      await open('/owner/notices');
      expect(find.text('Motif : Client fidèle'), findsOneWidget);
      await tap(find.text('Corrections de stock'));
      expect(find.text('Motif : Inventaire test'), findsOneWidget);
      await tap(find.text('Remboursements'));
      expect(find.text('Dette remboursée : Moto-taxi Kasongo'), findsNWidgets(2));
      expect(container.read(newNoticesProvider), 0);
    });
  }

  testWidgets('un gérant reçoit plusieurs boutiques ; le code du mode test est marqué fictif', (tester) async {
    tester.view.physicalSize = const Size(1600, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    container.read(routerProvider).go('/owner/users/new');
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Nom complet'), 'Aline Test');
    await tester.enterText(find.widgetWithText(TextFormField, 'E-mail de connexion'), 'aline@exemple.com');
    await tester.tap(find.text('Gérant'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Kolwezi Manika'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Kananga'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Créer le compte'));
    await tester.tap(find.text('Créer le compte'));
    await tester.pumpAndSettle();
    expect(find.textContaining('code fictif'), findsOneWidget);
    expect(find.text('WhatsApp'), findsNothing);
    final users = (await tester.runAsync(() => container.read(repositoryProvider).users().first))!;
    final u = users.firstWhere((u) => u.name == 'Aline Test');
    expect((u.shopId, u.shopIds.join(',')), ('kolwezi-manika', 'kolwezi-manika,kananga'));
    tester.takeException();
  });

  testWidgets('créer une boutique depuis le formulaire d’utilisateur la sélectionne', (tester) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    container.read(routerProvider).go('/owner/users/new');
    await tester.pumpAndSettle();
    // La police des tests est plus large que la vraie : on ne juge pas les débordements ici.
    final error = tester.takeException();
    expect(error == null || '$error'.contains('overflowed'), isTrue, reason: '$error');

    await tester.tap(find.text('Nouvelle boutique'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Nom de la boutique'), 'kananga');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Une boutique porte déjà ce nom'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Nom de la boutique'), 'Likasi');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Nouvelle boutique'), findsOneWidget); // le dialogue est fermé
    expect(find.text('Likasi'), findsOneWidget);

    container.read(routerProvider).go('/owner/shops');
    await tester.pumpAndSettle();
    expect(find.text('Likasi'), findsOneWidget);
  });

  testWidgets('le super admin supprime un compte après confirmation', (tester) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const AppRoot(startInDemo: true, child: GestionBoutiquesApp()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(GestionBoutiquesApp)));
    await container.read(repositoryProvider).setView(demoUserId, Role.admin, null);
    await tester.pumpAndSettle();
    container.read(routerProvider).go('/admin/users');
    await tester.pumpAndSettle();
    final before = container.read(usersProvider).value!.length;

    Future<void> askDelete() async {
      await tester.ensureVisible(find.byTooltip('Actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Supprimer'));
      await tester.pumpAndSettle();
    }

    await askDelete();
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(container.read(usersProvider).value!.length, before);

    await askDelete();
    await tester.tap(find.text('Supprimer définitivement'));
    await tester.pumpAndSettle();
    expect(container.read(usersProvider).value!.length, before - 1);
    expect(container.read(usersProvider).value!.any((u) => u.id == demoUserId), isTrue);
    final error = tester.takeException();
    expect(error == null || '$error'.contains('overflowed'), isTrue, reason: '$error');
  });

  testWidgets('changer de mode vide le panier et ne touche pas à la session', (tester) async {
    await tester.pumpWidget(AppRoot(
      child: Consumer(
        builder: (_, ref, __) => Text(ref.watch(isDemoProvider) ? 'test' : 'réel', textDirection: TextDirection.ltr),
      ),
    ));
    expect(find.text('réel'), findsOneWidget);
    ProviderContainer container() => ProviderScope.containerOf(tester.element(find.byType(Text)));
    container().read(setDemoModeProvider)(true);
    await tester.pump();
    expect(find.text('test'), findsOneWidget);
    final repository = container().read(repositoryProvider);
    expect(repository, isA<DemoRepository>());

    container().read(cartProvider.notifier).add((await tester.runAsync<Product?>(() => repository.product('pneu').first))!);
    expect(container().read(cartProvider), isNotEmpty);

    // Se déconnecter en mode test ramène aux vraies données sans toucher à Firebase.
    await container().read(signOutProvider)();
    await tester.pump();
    expect(find.text('réel'), findsOneWidget);
    expect(container().read(isDemoProvider), isFalse);
    expect(container().read(cartProvider), isEmpty);
  });
}
