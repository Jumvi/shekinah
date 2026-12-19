import {test} from 'node:test';
import assert from 'node:assert/strict';
import {applyDebtPayment, summarizeDebts} from './debt';

const open = {amount: 64, paid: 0, status: 'open'};

test('dette : versement partiel', () => {
  assert.deepEqual(applyDebtPayment(open, 20), {ok: true, paid: 20, remaining: 44, settled: false});
});

test('dette : le dernier versement la solde', () => {
  assert.deepEqual(applyDebtPayment({...open, paid: 20}, 44), {ok: true, paid: 64, remaining: 0, settled: true});
});

test('dette : un versement plus grand que le reste est refusé', () => {
  const r = applyDebtPayment({...open, paid: 20}, 50);
  assert.equal(r.ok, false);
});

test('dette : déjà soldée ou absente', () => {
  assert.equal(applyDebtPayment({...open, status: 'paid'}, 1).ok, false);
  assert.equal(applyDebtPayment(null, 1).ok, false);
  assert.equal(applyDebtPayment(open, 0).ok, false);
  assert.equal(applyDebtPayment(open, -5).ok, false);
});

test('dette : arrondi au centime', () => {
  const r = applyDebtPayment({amount: 10.3, paid: 0.1, status: 'open'}, 10.2);
  assert.deepEqual(r, {ok: true, paid: 10.3, remaining: 0, settled: true});
});

test('bilan des dettes : accordées, payées, non payées, versements et reste dû', () => {
  const sale = (shopId: string, amount: number, paid: number, status = 'open', saleStatus = 'completed') =>
    ({shopId, status: saleStatus, paymentMode: 'debt', debt: {amount, paid, status}});
  const sales = [
    sale('a', 100, 30),
    sale('a', 50, 50, 'paid'),
    sale('b', 40, 0),
    sale('a', 70, 0, 'open', 'pending_debt'), // pas encore accordée
    {shopId: 'a', status: 'completed', paymentMode: 'cash', debt: null},
  ];
  const payments = [
    {shopId: 'a', amount: 30, status: 'applied'},
    {shopId: 'a', amount: 50, status: 'applied'},
    {shopId: 'a', amount: 999, status: 'rejected'},
    {shopId: 'b', amount: 10, status: 'applied'}, // dette d'une autre période
  ];
  const open = [sale('a', 100, 30), sale('b', 40, 0), sale('b', 200, 150)];

  assert.deepEqual(summarizeDebts({sales, payments, open}), {
    granted: 190, grantedCount: 3, grantedPaid: 80, unpaid: 110, settledCount: 1,
    repaid: 90, repaidCount: 3, outstanding: 160, outstandingCount: 3,
  });
  const a = summarizeDebts({sales, payments, open, shopId: 'a'});
  assert.equal(a.granted, 150);
  assert.equal(a.unpaid, 70);
  assert.equal(a.repaid, 80);
  assert.equal(a.outstanding, 70);
});
