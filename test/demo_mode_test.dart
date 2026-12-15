import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/app/app_root.dart';
import 'package:gestion_boutiques/core/period.dart';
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
