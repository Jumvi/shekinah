import {test} from 'node:test';
import assert from 'node:assert/strict';
import {computeProfit} from './profit';
import {aggregateLines, newAverageCost, stockAlert} from './stock';

test('bénéfice réel : exemple du document (décembre)', () => {
  const r = computeProfit({
    shops: [
      {shopId: 'a', shopName: 'Kolwezi Centre', revenue: 8200, cogs: 5600, pieces: 550},
      {shopId: 'b', shopName: 'Kolwezi Manika', revenue: 5900, cogs: 4050, pieces: 400},
      {shopId: 'c', shopName: 'Kananga', revenue: 4300, cogs: 2950, pieces: 286},
    ],
    expenses: 2150,
    stockValue: 19400,
  });
  assert.equal(r.revenue, 18400);
  assert.equal(r.cogs, 12600);
  assert.equal(r.pieces, 1236);
  assert.equal(r.allocatedExpenses, 846.56);
  assert.equal(r.expensesLeftOnStock, 1303.44);
  assert.equal(r.realProfit, 4953.44);
  assert.equal(r.simpleResult, 3650);
  const sumShops = r.byShop.reduce((s, x) => s + x.realProfit, 0);
  assert.equal(Math.round(sumShops * 100) / 100, r.realProfit);
});

test('sans stock ni achats, toutes les dépenses pèsent sur la période', () => {
  const r = computeProfit({shops: [{shopId: 'a', shopName: 'A', revenue: 0, cogs: 0, pieces: 0}], expenses: 100, stockValue: 0});
  assert.equal(r.allocatedExpenses, 100);
  assert.equal(r.realProfit, -100);
});

test('coût moyen pondéré après une entrée', () => {
  assert.equal(newAverageCost(10, 8, 10, 10), 9);
  assert.equal(newAverageCost(0, 0, 5, 7.8), 7.8);
  assert.equal(newAverageCost(-2, 5, 4, 6), 6); // un stock négatif ne fausse pas le calcul
  assert.equal(newAverageCost(10, 8, 0, 99), 8);
});

test('regroupement des lignes et coût moyen des entrées', () => {
  const m = aggregateLines([
    {productId: 'p', qty: 10, unitCost: 4},
    {productId: 'p', qty: 10, unitCost: 6},
    {productId: 'q', qty: -3},
    {productId: 'r', qty: 2},
    {productId: 'r', qty: -2},
  ]);
  assert.deepEqual(m.get('p'), {qty: 20, unitCost: 5});
  assert.deepEqual(m.get('q'), {qty: -3, unitCost: undefined});
  assert.equal(m.has('r'), false);
});

test('alertes de rupture', () => {
  assert.deepEqual(stockAlert(0, 0), {level: 'out', daysLeft: 0, avgDaily: 0});
  assert.equal(stockAlert(50, 28), null); // 50 jours de couverture
  const low = stockAlert(3, 21); // 0,75 par jour → 4 jours
  assert.equal(low?.level, 'low');
  assert.equal(low?.daysLeft, 4);
  assert.equal(stockAlert(10, 0), null);
});
