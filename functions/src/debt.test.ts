import {test} from 'node:test';
import assert from 'node:assert/strict';
import {applyDebtPayment} from './debt';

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
