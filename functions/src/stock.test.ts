import {test} from 'node:test';
import assert from 'node:assert/strict';
import {activeShop, assignedShops, saleDiscount, stockCorrection} from './stock';

const catalog = new Map([['pneu', 35], ['bougie', 3]]);

test('réduction signalée : total par ligne, au prix catalogue', () => {
  const d = saleDiscount([
    {productId: 'pneu', qty: 10, unitPrice: 32, listPrice: 35},
    {productId: 'bougie', qty: 4, unitPrice: 3, listPrice: 3},
  ], catalog);
  assert.equal(d.total, 30);
  assert.equal(d.undeclared, false);
});

test('prix sous le catalogue non signalé', () => {
  const old = saleDiscount([{productId: 'pneu', qty: 2, unitPrice: 30}], catalog);
  assert.deepEqual([old.total, old.undeclared, old.lines[0].listPrice], [10, true, 35]);
  assert.equal(saleDiscount([{productId: 'pneu', qty: 1, unitPrice: 30, listPrice: 30}], catalog).undeclared, true);
});

test('pas de réduction au prix catalogue, ni si le catalogue a baissé depuis', () => {
  assert.equal(saleDiscount([{productId: 'pneu', qty: 1, unitPrice: 35}], catalog).total, 0);
  assert.equal(saleDiscount([{productId: 'pneu', qty: 1, unitPrice: 40, listPrice: 40}], catalog).total, 0);
});

test('correction de stock', () => {
  assert.equal(stockCorrection(12, 9), -3);
  assert.equal(stockCorrection(-2, 0), 2);
  for (const bad of [-1, 1.5, '4', null, NaN]) assert.equal(stockCorrection(3, bad), null);
});

test('boutique ouverte par un gérant', () => {
  const manager = {role: 'manager', shopId: 'a', shopIds: ['a', 'b']};
  assert.equal(activeShop(manager), 'a');
  assert.equal(activeShop({...manager, viewShopId: 'b'}), 'b');
  assert.equal(activeShop({...manager, viewShopId: 'c'}), 'a');
  assert.equal(activeShop({role: 'seller', shopId: 'a', viewShopId: 'b'}), 'a');
  assert.equal(activeShop({role: 'admin', viewShopId: 'b'}), 'b');
  assert.deepEqual(assignedShops({role: 'manager', shopId: 'a'}), ['a']);
});
