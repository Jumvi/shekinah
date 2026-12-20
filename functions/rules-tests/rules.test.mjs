// Tests des règles Firestore sur l'émulateur, sans dépendance : API REST de l'émulateur.
// Lancer depuis functions/ : npm run test:rules
import assert from 'node:assert/strict';
import {before, test} from 'node:test';

import {add, clear, read, SERVER_TIME, shopToday, write} from './rest.mjs';

// ---------------------------------------------------------------- jeu d'essai

const day = shopToday();
const allDay = {default: {open: '08:00', close: '17:00', days: [1, 2, 3, 4, 5, 6, 7], tolerance: 15, cashOpen: '00:00', cashClose: '23:59'}};

before(async () => {
  await clear();
  const user = (role, shopId, active = true) => ({role, shopId, active, name: role, permissions: []});
  await write(null, 'users/vendeur', user('seller', 's1'));
  await write(null, 'users/sanspointage', user('seller', 's1'));
  await write(null, 'users/tardif', user('seller', 's1'));
  await write(null, 'users/gerant', user('manager', 's1'));
  await write(null, 'users/patron', user('owner', null));
  await write(null, 'users/renvoye', user('seller', 's1', false));
  await write(null, 'users/admin', {...user('admin', null), viewRole: 'admin'});
  await write(null, 'products/p1', {name: 'Pneu', price: 35});
  await write(null, 'settings/attendance', allDay);
  for (const uid of ['vendeur', 'tardif']) {
    await write(null, `attendance/${uid}_${day}`, {uid, shopId: 's1', day, checkIn: new Date()});
  }
});

// Comme l'application : set() sans condition ; si le document du jour existe, c'est une mise à jour.
const open = (uid, extra = {}) => write(uid, `cashSessions/${uid}_${day}`, {
  shopId: 's1', sellerId: uid, sellerName: uid, day, status: 'open', reopenCount: 0, openedAt: SERVER_TIME, ...extra,
}, 'set');

const sale = (uid, cashSessionId) => add(uid, 'sales', {
  type: 'sale', shopId: 's1', sellerId: uid, sellerName: uid, status: 'completed', paymentMode: 'cash',
  lines: [{productId: 'p1', qty: 1, unitPrice: 35}], total: 35, hasDiscount: false, stockApplied: false,
  ...(cashSessionId ? {cashSessionId} : {}), createdAt: SERVER_TIME,
});

const expense = (uid, cashSessionId) => add(uid, 'expenses', {
  amount: 3, category: 'Transport', shopId: 's1', source: 'cash', note: '', date: new Date(), createdBy: uid,
  createdByName: uid, ...(cashSessionId ? {cashSessionId} : {}), createdAt: SERVER_TIME,
});

const debtPayment = (uid, cashSessionId) => add(uid, 'debtPayments', {
  saleId: 'x', shopId: 's1', sellerId: uid, sellerName: uid, customerName: 'C', amount: 5, paymentMode: 'cash',
  applied: false, cashSessionId, createdAt: SERVER_TIME,
});

const close = (uid) => write(uid, `cashSessions/${uid}_${day}`, {
  status: 'closed', salesCash: 35, salesMobile: 0, expensesCash: 3, debtCash: 0, debtMobile: 0, expected: 32, counted: 32, gap: 0,
  closedAt: SERVER_TIME,
}, 'update');

const till = `vendeur_${day}`;

// ---------------------------------------------------------------- tests (dans l'ordre)

test('sans pointage d’arrivée, la caisse ne s’ouvre pas', async () => {
  assert.equal(await open('sanspointage'), false);
});

test('pas de vente, de dépense ni d’encaissement sans caisse ouverte', async () => {
  assert.equal(await sale('vendeur', null), false);
  assert.equal(await sale('vendeur', till), false);
  assert.equal(await expense('vendeur', till), false);
});

test('ouverture : identifiant du jour, champs permis, pour soi seulement', async () => {
  assert.equal(await write('vendeur', `cashSessions/vendeur_2020-01-01`, {
    shopId: 's1', sellerId: 'vendeur', sellerName: 'v', day: '2020-01-01', status: 'open', reopenCount: 0, openedAt: SERVER_TIME,
  }, 'create'), false);
  assert.equal(await open('vendeur', {counted: 999}), false);
  assert.equal(await open('vendeur', {status: 'closed'}), false);
  assert.equal(await open('vendeur'), true);
  // Une seule ouverture par jour.
  assert.equal(await open('vendeur'), false);
});

test('caisse ouverte : vente, dépense et encaissement acceptés ; pas avec la caisse d’un autre', async () => {
  assert.equal(await sale('vendeur', till), true);
  assert.equal(await expense('vendeur', till), true);
  assert.equal(await debtPayment('vendeur', till), true);
  assert.equal(await sale('tardif', till), false);
});

test('le gérant dépense sans caisse', async () => {
  assert.equal(await expense('gerant', null), true);
});

test('fermée, la caisse bloque tout jusqu’au lendemain ; le vendeur ne peut pas la rouvrir', async () => {
  assert.equal(await close('vendeur'), true);
  assert.equal(await sale('vendeur', till), false);
  assert.equal(await expense('vendeur', till), false);
  assert.equal(await debtPayment('vendeur', till), false);
  assert.equal(await write('vendeur', `cashSessions/${till}`, {status: 'open'}, 'update'), false);
  assert.equal(await open('vendeur'), false);
  assert.equal(await close('vendeur'), false);
});

test('caisse fermée : le vendeur demande sa réouverture, seulement pour sa caisse du jour', async () => {
  const ask = (uid, sessionId, shopId = 's1') => add(uid, 'requests', {
    type: 'cash_reopen', status: 'pending', shopId, createdBy: uid, createdByName: uid,
    summary: 'Rouvrir la caisse', payload: {sessionId, day, reason: 'Caisse fermée par erreur', note: ''}, createdAt: SERVER_TIME,
  });
  assert.equal(await ask('vendeur', till), true);
  assert.equal(await ask('vendeur', 'vendeur_2020-01-01'), false);
  assert.equal(await ask('tardif', till), false);
  assert.equal(await ask('gerant', `gerant_${day}`), false);
  // Caisse jamais ouverte (ou encore ouverte) : rien à rouvrir.
  assert.equal(await ask('sanspointage', `sanspointage_${day}`), false);
});

test('seul le propriétaire rouvre, et la réouverture est comptée', async () => {
  const reopen = (uid, count) => write(uid, `cashSessions/${till}`, {
    status: 'open', reopenCount: count, reopenedBy: uid, reopenedAt: SERVER_TIME,
  }, 'update');
  assert.equal(await reopen('gerant', 1), false);
  assert.equal(await reopen('patron', 5), false);
  assert.equal(await reopen('patron', 1), true);
  assert.equal(await sale('vendeur', till), true);
});

test('hors des heures de caisse fixées par le propriétaire, l’ouverture est refusée', async () => {
  await write(null, 'settings/attendance', {default: {...allDay.default, cashOpen: '23:59', cashClose: '23:59'}});
  assert.equal(await open('tardif'), false);
  await write(null, 'settings/attendance', {
    default: allDay.default,
    shops: {s1: {...allDay.default, cashOpen: '00:00', cashClose: '23:59'}},
  });
  assert.equal(await open('tardif'), true);
});

test('fiche produit : le propriétaire modifie tout, le gérant autorisé les informations, pas le coût', async () => {
  await write(null, 'users/gerantfiche', {role: 'manager', shopId: 's1', active: true, name: 'g', permissions: ['createProduct']});
  await write(null, 'products/fiche', {name: 'Chaîne', reference: '', engine: 'Moto', brand: 'TVS', category: 'Transmission', price: 12, avgCost: 8, totalQty: 3});
  const change = (uid, data) => write(uid, 'products/fiche', {...data, updatedAt: SERVER_TIME}, 'update');
  assert.equal(await change('patron', {name: 'Chaîne 428', reference: 'C-428', price: 13}), true);
  assert.equal(await change('patron', {avgCost: 1}), false);
  assert.equal(await change('gerantfiche', {name: 'Chaîne 428H', brand: 'Bajaj'}), true);
  assert.equal(await change('gerantfiche', {name: ''}), false);
  assert.equal(await change('gerantfiche', {price: 1}), false);
  assert.equal(await change('gerant', {name: 'Autre'}), false);
  assert.equal(await change('vendeur', {name: 'Autre'}), false);
});

test('pointage depuis le navigateur : seulement pour soi', async () => {
  const punch = (by, uid, method = 'browser') => add(by, 'attendancePunches', {
    uid, shopId: 's1', type: 'in', method, at: new Date(), position: {lat: -10.7, lng: 25.4, accuracy: 20, mocked: false},
    hasPhoto: true, code: '4821', signature: '', createdBy: by, applied: false, createdAt: SERVER_TIME,
  });
  assert.equal(await punch('vendeur', 'vendeur'), true);
  assert.equal(await punch('vendeur', 'tardif'), false);
  assert.equal(await punch('vendeur', 'vendeur', 'autre'), false);
});

test('un compte désactivé ne lit plus rien et n’écrit plus rien', async () => {
  await write(null, `attendance/renvoye_${day}`, {uid: 'renvoye', shopId: 's1', day, checkIn: new Date()});
  assert.equal(await read('renvoye', 'products/p1'), false);
  assert.equal(await read('renvoye', 'settings/attendance'), false);
  assert.equal(await open('renvoye'), false);
  assert.equal(await expense('renvoye', null), false);
  // Il lit encore son propre profil : l'application voit la suspension et le déconnecte.
  assert.equal(await read('renvoye', 'users/renvoye'), true);
  assert.equal(await read('vendeur', 'products/p1'), true);
});

test('catalogue de départ : le super admin ajoute des pièces et des marques, pas le vendeur', async () => {
  const part = {name: 'Triangle avant', reference: 'SK-SUS-001', engine: 'Tricycle', brand: 'SK', category: 'Suspension & direction',
    price: 26.81, avgCost: 0, totalQty: 0, photoUrl: null, active: true, createdAt: SERVER_TIME};
  assert.equal(await write('admin', 'products/depart1', part, 'set'), true);
  assert.equal(await write('admin', 'products/depart2', {...part, totalQty: 5}, 'set'), false);
  assert.equal(await write('vendeur', 'products/depart3', part, 'set'), false);
  assert.equal(await write('admin', 'settings/catalog', {brands: ['SK']}, 'set'), true);
});

test('chacun choisit la monnaie d’affichage, rien d’autre', async () => {
  assert.equal(await write('vendeur', 'users/vendeur', {currency: 'USD'}, 'update'), true);
  assert.equal(await write('vendeur', 'users/vendeur', {currency: 'EUR'}, 'update'), false);
  assert.equal(await write('vendeur', 'users/gerant', {currency: 'USD'}, 'update'), false);
  assert.equal(await write('vendeur', 'users/vendeur', {currency: 'CDF', role: 'owner'}, 'update'), false);
});
