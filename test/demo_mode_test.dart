import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/app/app_root.dart';
import 'package:gestion_boutiques/app/router.dart';
import 'package:gestion_boutiques/core/period.dart';
import 'package:gestion_boutiques/core/discount.dart';
import 'package:gestion_boutiques/core/format.dart';
import 'package:gestion_boutiques/core/widgets.dart';
import 'package:gestion_boutiques/data/demo_repository.dart';
import 'package:gestion_boutiques/data/providers.dart';
import 'package:gestion_boutiques/features/seller/pos_screens.dart';
import 'package:gestion_boutiques/main.dart';
import 'package:gestion_boutiques/models/models.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show Intl;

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

    setUp(() => r = DemoRepository());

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
      const other = UserProfile(
          id: 'autre', name: 'Autre', email: '', phone: '', role: Role.seller, shopId: 'kananga', active: true, permissions: []);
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
      final today = await r.myDebtPaymentsSince('kananga', 'autre', DateTime.now().subtract(const Duration(hours: 1))).first;
      expect(today.where((p) => !p.isRejected).map((p) => p.amount), [20, 50]);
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

      // Vendeur : prix réduit, motif obligatoire.
      await demo.setView(demoUserId, Role.seller, 'kolwezi-centre');
      await tester.pumpAndSettle();
      checkErrors();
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
      expect(find.widgetWithText(ValueRow, usd(50)), findsOneWidget);
      expect(find.widgetWithText(ValueRow, usd(20)), findsOneWidget);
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
