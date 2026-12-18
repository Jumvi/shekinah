import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/core/order_profit.dart';
import 'package:gestion_boutiques/data/demo_repository.dart';
import 'package:gestion_boutiques/data/providers.dart';
import 'package:gestion_boutiques/features/owner/order_screens.dart';
import 'package:gestion_boutiques/models/models.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show Intl;

void main() {
  setUpAll(() {
    Intl.defaultLocale = 'fr_FR';
    return initializeDateFormatting('fr_FR');
  });

  OrderEstimateLine line(int qty, double cost, double price) =>
      OrderEstimateLine(name: 'Pièce', qty: qty, unitCost: cost, salePrice: price);

  group('calcul', () {
    test('les charges sont réparties selon le poids de la commande', () {
      final r = computeOrderProfit(lines: [line(100, 10, 15)], fixedCharges: 1100, stockValue: 9786);
      expect(r.profit, 500);
      expect(r.chargesShare, closeTo(101.98, 0.01));
      expect(r.afterCharges, closeTo(398.02, 0.01));
    });

    test('les frais de commande s’ajoutent aux charges', () {
      final r = computeOrderProfit(lines: [line(100, 10, 15)], fees: 50, fixedCharges: 1100, stockValue: 9786);
      expect(r.profit, 500);
      expect(r.afterCharges, closeTo(348.02, 0.01));
    });

    test('sans stock, la commande porte toutes les charges du mois', () {
      expect(computeOrderProfit(lines: [line(1, 10, 15)], fixedCharges: 1100).chargesShare, 1100);
    });

    test('sans charge ni frais, les deux bénéfices sont égaux', () {
      final r = computeOrderProfit(lines: [line(2, 10, 15), line(1, 4, 5)], stockValue: 100);
      expect(r.profit, 11);
      expect(r.afterCharges, 11);
    });

    test('une vente à perte donne un bénéfice négatif', () {
      expect(computeOrderProfit(lines: [line(3, 10, 8)]).profit, -6);
    });

    test('une commande vide ne porte aucune charge', () {
      expect(computeOrderProfit(lines: const [], fixedCharges: 1100).afterCharges, 0);
    });
  });

  const newProduct = Product(
      id: '', name: 'Carburateur PZ27', reference: '', engine: 'Moto', brand: 'Haojue', category: 'Moteur', price: 30, avgCost: 0, totalQty: 0);

  test('commande mêlant un produit connu et un nouveau, jusqu’à la réception', () async {
    final r = DemoRepository();
    final known = (await r.product('pneu').first)!;
    final demand = (await r.openDemandedProducts().first).firstWhere((d) => d.name == 'Carburateur PZ27');
    await r.createSupplierOrder(
      supplier: 'Test',
      destShopIds: ['kananga'],
      lines: [
        OrderDraftLine(product: known, qty: 10, unitCost: 25),
        OrderDraftLine(product: newProduct, qty: 4, unitCost: 20, demandedIds: {demand.id}),
      ],
      fees: 15,
      fixedCharges: 1000,
      stockValue: 5000,
      uid: demoUserId,
    );

    final created = (await r.products().first).firstWhere((p) => p.name == 'Carburateur PZ27');
    expect((created.price, created.avgCost, created.totalQty), (30, 0, 0));
    expect((await r.openDemandedProducts().first).any((d) => d.id == demand.id), isFalse);

    final order = (await r.supplierOrders().first).firstWhere((o) => o.supplier == 'Test');
    expect(order.lines.map((l) => l.unitCost), [25, 20]);
    expect(order.lines.last.productId, created.id);

    // Un prix changé après coup ne touche pas l'estimation.
    await r.setPrice('pneu', 99);
    final e = (await r.supplierOrderEstimates().first)[order.id]!;
    final profit = computeOrderProfit(lines: e.lines, fees: e.fees, fixedCharges: e.fixedCharges, stockValue: e.stockValue);
    expect(profit.profit, 10 * (known.price - 25) + 4 * 10);
    expect(e.fees, 15);

    await r.createStockEntry(shopId: 'kananga', uid: '', lines: order.lines, supplierOrderId: order.id);
    final received = (await r.product(created.id).first)!;
    expect((received.avgCost, received.totalQty), (20, 4));
    expect((await r.supplierOrders().first).firstWhere((o) => o.id == order.id).status, 'received');
  });

  test('commande répartie : chaque boutique reçoit sa part, puis la commande est reçue', () async {
    final r = DemoRepository();
    final known = (await r.product('pneu').first)!;
    Future<int> qty(String shop) async =>
        (await r.stock(shopId: shop).first).firstWhere((s) => s.productId == 'pneu').qty;
    await r.createSupplierOrder(
      supplier: 'Réparti',
      destShopIds: ['kolwezi-centre', 'kananga'],
      lines: [OrderDraftLine(product: known, qty: 0, unitCost: 25).withSplit({'kolwezi-centre': 3, 'kananga': 2})],
      fees: 0,
      fixedCharges: 1000,
      stockValue: 5000,
      uid: demoUserId,
    );
    final order = (await r.supplierOrders().first).firstWhere((o) => o.supplier == 'Réparti');
    expect(order.lines.single.qty, 5);
    expect(order.linesFor('kananga').single.qty, 2);
    expect(order.linesFor('kolwezi-manika'), isEmpty);
    expect((await r.pendingOrdersFor('kananga').first).map((o) => o.id), contains(order.id));
    expect((await r.pendingOrdersFor('kolwezi-manika').first).map((o) => o.id), isNot(contains(order.id)));

    final before = await qty('kananga');
    await r.createStockEntry(shopId: 'kananga', uid: '', lines: order.linesFor('kananga'), supplierOrderId: order.id);
    expect(await qty('kananga'), before + 2);
    var now = (await r.supplierOrders().first).firstWhere((o) => o.id == order.id);
    expect(now.status, 'sent');
    expect(now.pendingShopIds, ['kolwezi-centre']);
    expect((await r.pendingOrdersFor('kananga').first).map((o) => o.id), isNot(contains(order.id)));

    await r.createStockEntry(
        shopId: 'kolwezi-centre', uid: '', lines: order.linesFor('kolwezi-centre'), supplierOrderId: order.id);
    now = (await r.supplierOrders().first).firstWhere((o) => o.id == order.id);
    expect(now.status, 'received');
  });

  for (final width in [360.0, 1280.0]) {
    testWidgets('préparer et envoyer une commande, écran de $width', (tester) async {
      tester.view.physicalSize = Size(width, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final r = DemoRepository();
      await tester.pumpWidget(ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(r)],
        child: const MaterialApp(home: SupplierOrderScreen()),
      ));
      await tester.pumpAndSettle();

      FilledButton send() => tester.widget(find.widgetWithText(FilledButton, 'Envoyer la commande'));
      expect(find.text('Bénéfice prévu après charges'), findsOneWidget);
      expect(send().onPressed, isNull, reason: 'aucune boutique choisie');

      Future<void> chip(String shop) async {
        await tester.ensureVisible(find.widgetWithText(FilterChip, shop));
        await tester.tap(find.widgetWithText(FilterChip, shop));
        await tester.pumpAndSettle();
      }

      // Deux boutiques : tout va d'abord à la première, puis on répartit.
      await chip('Kananga');
      expect(send().onPressed, isNotNull);
      await chip('Kolwezi Manika');
      expect(find.text('Kolwezi Manika'), findsWidgets);
      expect(find.byTooltip('Plus pour Kolwezi Manika'), findsWidgets);
      await chip('Kolwezi Manika');
      expect(find.byTooltip('Plus pour Kolwezi Manika'), findsNothing);
      expect(send().onPressed, isNotNull);

      // Sans prix d'achat, la commande ne part pas.
      final cost = find.widgetWithText(TextFormField, 'Prix d’achat').first;
      await tester.enterText(cost, '');
      await tester.pumpAndSettle();
      expect(send().onPressed, isNull);
      await tester.enterText(cost, '1000');
      await tester.pumpAndSettle();
      expect(find.textContaining('Perte'), findsOneWidget);
      expect(send().onPressed, isNotNull);

      // Nouveau produit prérempli depuis une demande de client.
      await tester.tap(find.text('Ajouter').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nouveau produit').last);
      await tester.pumpAndSettle();
      expect(find.text('Carburateur PZ27'), findsOneWidget);
      for (final choice in ['Moto', 'Haojue', 'Moteur']) {
        await tester.tap(find.text(choice).last);
        await tester.pumpAndSettle();
      }
      await tester.enterText(find.widgetWithText(TextFormField, 'Prix d’achat (par pièce)'), '20');
      await tester.enterText(find.widgetWithText(TextFormField, 'Prix de vente (toutes boutiques)'), '30');
      await tester.pumpAndSettle();
      expect(find.text('Bénéfice prévu pour 2'), findsOneWidget);
      await tester.tap(find.text('Mettre dans la commande'));
      await tester.pumpAndSettle();
      expect(find.text('Nouveau'), findsOneWidget);
      expect(find.text('Carburateur PZ27 × 2'), findsNothing, reason: 'la demande est servie');
      expect(tester.takeException(), isNull);
    });
  }
}
