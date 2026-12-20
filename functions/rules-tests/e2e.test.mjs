// De bout en bout sur les émulateurs (Firestore + Cloud Functions) : pointage vérifié par onPunchCreated,
// ouverture de la caisse, vente appliquée au stock par onSaleWritten, fermeture.
// Lancer depuis functions/ : npm run test:e2e
import assert from 'node:assert/strict';
import {before, test} from 'node:test';
import {createRequire} from 'node:module';

import {add, clear, get, SERVER_TIME, shopToday, waitFor, write} from './rest.mjs';

const attendance = createRequire(import.meta.url)('../lib/attendance.js');

const day = shopToday();
const SECRET = 'secret-de-la-tablette';
const SHOP = {lat: -10.7167, lng: 25.4667};

before(async () => {
  await clear();
  await write(null, 'shops/s1', {name: 'Kolwezi Centre', city: 'Kolwezi', province: 'Lualaba', ...SHOP, radius: 100});
  await write(null, 'users/vendeur', {role: 'seller', shopId: 's1', active: true, name: 'Vendeur', permissions: [], hasPunchCode: true});
  await write(null, 'userSecrets/vendeur', {punch: attendance.hashCode('4821'), punchFails: 0});
  await write(null, 'attendanceDevices/t1', {active: true, shopId: 's1', name: 'Comptoir'});
  await write(null, 'deviceSecrets/t1', {secret: SECRET});
  await write(null, 'settings/attendance', {
    default: {open: '08:00', close: '17:00', days: [1, 2, 3, 4, 5, 6, 7], tolerance: 15, cashOpen: '00:00', cashClose: '23:59'},
  });
  await write(null, 'products/p1', {name: 'Pneu', price: 35, avgCost: 20, totalQty: 10});
  await write(null, 'stock/s1_p1', {shopId: 's1', productId: 'p1', qty: 10});
});

/** Pointage sur la tablette, comme lib/features/attendance/tablet_screen.dart. Rend le résultat du serveur. */
async function punch(id, {type = 'in', code = '4821', position = {...SHOP, accuracy: 10, mocked: false}} = {}) {
  const at = new Date();
  const ok = await write('vendeur', `attendancePunches/${id}`, {
    uid: 'vendeur', shopId: 's1', type, method: 'tablet', at, position, hasPhoto: false, tabletId: 't1', code,
    signature: attendance.sign(SECRET, attendance.punchMessage('vendeur', type, at.getTime(), 't1')),
    createdBy: 'vendeur', applied: false, createdAt: SERVER_TIME,
  }, 'create');
  assert.equal(ok, true, 'pointage refusé par les règles');
  return waitFor(`attendancePunches/${id}`, (d) => d.applied === true);
}

/** Pointage depuis le navigateur du téléphone : position, photo et code, sans tablette. */
async function browserPunch(id, {type = 'in', code = '4821', position = {...SHOP, accuracy: 20, mocked: false}, hasPhoto = true, uid = 'vendeur'} = {}) {
  const ok = await write('vendeur', `attendancePunches/${id}`, {
    uid, shopId: 's1', type, method: 'browser', at: new Date(), position, hasPhoto, code, signature: '',
    createdBy: 'vendeur', applied: false, createdAt: SERVER_TIME,
  }, 'create');
  if (!ok) return null;
  return waitFor(`attendancePunches/${id}`, (d) => d.applied === true);
}

const open = () => write('vendeur', `cashSessions/vendeur_${day}`, {
  shopId: 's1', sellerId: 'vendeur', sellerName: 'Vendeur', day, status: 'open', reopenCount: 0, openedAt: SERVER_TIME,
});

const sale = () => add('vendeur', 'sales', {
  type: 'sale', shopId: 's1', sellerId: 'vendeur', sellerName: 'Vendeur', status: 'completed', paymentMode: 'cash',
  lines: [{productId: 'p1', name: 'Pneu', qty: 1, unitPrice: 35, listPrice: 35}], total: 35, hasDiscount: false,
  stockApplied: false, cashSessionId: `vendeur_${day}`, createdAt: SERVER_TIME,
});

test('hors du périmètre ou avec un code faux, le pointage est refusé et la caisse reste fermée', async () => {
  const far = await punch('loin', {position: {lat: SHOP.lat + 0.01, lng: SHOP.lng, accuracy: 10, mocked: false}});
  assert.equal(far.result, 'rejected');
  assert.match(far.reason, /périmètre/);
  const wrong = await punch('code', {code: '9999'});
  assert.equal(wrong.result, 'rejected');
  const fake = await punch('simule', {position: {...SHOP, accuracy: 5, mocked: true}});
  assert.match(fake.reason, /simulée/);
  // Navigateur du téléphone : sans photo, imprécis, hors du rayon, code faux ou pour un autre, refusé.
  assert.match((await browserPunch('nav-photo', {hasPhoto: false})).reason, /Photo obligatoire/);
  assert.match((await browserPunch('nav-flou', {position: {...SHOP, accuracy: 900, mocked: false}})).reason, /imprécise/);
  assert.match((await browserPunch('nav-loin', {position: {lat: SHOP.lat + 0.01, lng: SHOP.lng, accuracy: 20, mocked: false}})).reason, /périmètre/);
  assert.match((await browserPunch('nav-code', {code: '9999'})).reason, /incorrect/);
  assert.equal(await browserPunch('nav-autre', {uid: 'autre'}), null, 'refusé par les règles');
  assert.equal(await get(`attendance/vendeur_${day}`), null);
  assert.equal(await open(), false);
});

test('navigateur du téléphone : position précise, photo et code acceptés', async () => {
  // Un autre vendeur, pour garder l'arrivée du vendeur principal aux tests suivants.
  await write(null, 'users/nav', {role: 'seller', shopId: 's1', active: true, name: 'Nav', permissions: [], hasPunchCode: true});
  await write(null, 'userSecrets/nav', {punch: attendance.hashCode('5937'), punchFails: 0});
  const ok = await write('nav', 'attendancePunches/nav-ok', {
    uid: 'nav', shopId: 's1', type: 'in', method: 'browser', at: new Date(), position: {...SHOP, accuracy: 25, mocked: false},
    hasPhoto: true, code: '5937', signature: '', createdBy: 'nav', applied: false, createdAt: SERVER_TIME,
  }, 'create');
  assert.equal(ok, true);
  const p = await waitFor('attendancePunches/nav-ok', (d) => d.applied === true);
  assert.equal(p.result, 'accepted', `pointage refusé : ${p.reason}`);
  assert.equal(p.code, undefined, 'le code personnel doit être effacé');
  const a = await waitFor(`attendance/nav_${day}`, (d) => d.checkIn instanceof Date);
  assert.equal(a.in.method, 'browser');
  // La caisse s'ouvre après ce pointage.
  assert.equal(await write('nav', `cashSessions/nav_${day}`, {
    shopId: 's1', sellerId: 'nav', sellerName: 'Nav', day, status: 'open', reopenCount: 0, openedAt: SERVER_TIME,
  }), true);
});

test('arrivée acceptée : la caisse s’ouvre et la vente sort du stock', async () => {
  const p = await punch('arrivee');
  assert.equal(p.result, 'accepted', `pointage refusé : ${p.reason}`);
  assert.equal(p.code, undefined, 'le code personnel doit être effacé');
  const a = await waitFor(`attendance/vendeur_${day}`, (d) => d.checkIn instanceof Date);
  assert.equal(a.shopId, 's1');
  assert.equal(await open(), true);
  assert.equal(await sale(), true);
  await waitFor('stock/s1_p1', (d) => d.qty === 9);
  assert.equal((await get('products/p1')).totalQty, 9);
});

test('seconde arrivée refusée ; fermeture, puis plus de vente ; départ accepté', async () => {
  const again = await punch('arrivee2');
  assert.match(again.reason, /déjà/);
  const closed = await write('vendeur', `cashSessions/vendeur_${day}`, {
    status: 'closed', salesCash: 35, salesMobile: 0, expensesCash: 0, debtCash: 0, debtMobile: 0, expected: 35, counted: 35, gap: 0,
    closedAt: SERVER_TIME,
  }, 'update');
  assert.equal(closed, true);
  assert.equal(await sale(), false);
  assert.equal(await open(), false);
  const out = await punch('depart', {type: 'out'});
  assert.equal(out.result, 'accepted', `départ refusé : ${out.reason}`);
  await waitFor(`attendance/vendeur_${day}`, (d) => d.checkOut instanceof Date);
  assert.equal((await get('stock/s1_p1')).qty, 9);
});

// ---------------------------------------------------------------- comptes (émulateur Auth)

const AUTH = `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST ?? '127.0.0.1:9098'}/identitytoolkit.googleapis.com/v1`;
const FUNCTIONS = `http://127.0.0.1:5003/${process.env.GCLOUD_PROJECT ?? 'demo-e2e'}/europe-west1`;

async function signUp(email, password) {
  const res = await fetch(`${AUTH}/accounts:signUp?key=demo`, {
    method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({email, password, returnSecureToken: true}),
  });
  return (await res.json()).localId;
}

async function signIn(email, password) {
  const res = await fetch(`${AUTH}/accounts:signInWithPassword?key=demo`, {
    method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({email, password, returnSecureToken: true}),
  });
  const body = await res.json();
  return res.ok ? body.idToken : body.error?.message ?? 'erreur';
}

async function call(name, idToken, data) {
  const res = await fetch(`${FUNCTIONS}/${name}`, {
    method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${idToken}`}, body: JSON.stringify({data}),
  });
  const body = await res.json();
  if (!res.ok) throw new Error(body.error?.message ?? res.status);
  return body.result;
}

test('le propriétaire change un vendeur de boutique, puis désactive son compte : il ne se connecte plus', async () => {
  const ownerId = await signUp('patron@exemple.com', 'motdepasse1');
  const sellerId = await signUp('vendeur2@exemple.com', 'motdepasse2');
  await write(null, `users/${ownerId}`, {role: 'owner', shopId: null, active: true, name: 'Patron', permissions: []});
  await write(null, `users/${sellerId}`, {role: 'seller', shopId: 's1', shopIds: ['s1'], active: true, name: 'V2', permissions: []});
  await write(null, 'shops/s2', {name: 'Kolwezi Manika', city: 'Kolwezi'});
  const owner = await signIn('patron@exemple.com', 'motdepasse1');

  await call('setManagerShops', owner, {uid: sellerId, shopIds: ['s2']});
  const moved = await get(`users/${sellerId}`);
  assert.deepEqual([moved.shopId, moved.shopIds], ['s2', ['s2']]);
  await assert.rejects(call('setManagerShops', owner, {uid: sellerId, shopIds: ['inconnue']}), /introuvable/);

  assert.notEqual(await signIn('vendeur2@exemple.com', 'motdepasse2'), 'USER_DISABLED');
  await call('setUserActive', owner, {uid: sellerId, active: false});
  assert.equal((await get(`users/${sellerId}`)).active, false);
  assert.equal(await signIn('vendeur2@exemple.com', 'motdepasse2'), 'USER_DISABLED');

  // Un vendeur actif ne peut ni déplacer ni désactiver quelqu'un.
  const otherId = await signUp('vendeur3@exemple.com', 'motdepasse3');
  await write(null, `users/${otherId}`, {role: 'seller', shopId: 's1', active: true, name: 'V3', permissions: []});
  const other = await signIn('vendeur3@exemple.com', 'motdepasse3');
  await assert.rejects(call('setManagerShops', other, {uid: 'vendeur', shopIds: ['s2']}));
  await assert.rejects(call('setUserActive', other, {uid: 'vendeur', active: false}));
  assert.equal((await get('users/vendeur')).shopId, 's1');
});

test('caisse fermée : réouverture sur demande, validée par un gérant autorisé de la boutique', async () => {
  const till = `vendeur_${day}`;
  assert.equal((await get(`cashSessions/${till}`)).status, 'closed');
  const ask = (id) => write(null, `requests/${id}`, {
    type: 'cash_reopen', status: 'pending', shopId: 's1', createdBy: 'vendeur', createdByName: 'Vendeur',
    summary: 'Rouvrir la caisse de Vendeur', payload: {sessionId: till, day, reason: 'Désordre ou bagarre : boutique fermée', note: ''},
    createdAt: new Date(),
  });
  const manager = async (email, shopId, permissions) => {
    const uid = await signUp(email, 'motdepasse9');
    await write(null, `users/${uid}`, {role: 'manager', shopId, shopIds: [shopId], active: true, name: email, permissions});
    return signIn(email, 'motdepasse9');
  };
  const plain = await manager('gerant-simple@exemple.com', 's1', []);
  const elsewhere = await manager('gerant-manika@exemple.com', 's2', ['approveRequests']);
  const allowed = await manager('gerant-centre@exemple.com', 's1', ['approveRequests']);

  await ask('reouverture1');
  await assert.rejects(call('decideRequest', plain, {requestId: 'reouverture1', approve: true}));
  await assert.rejects(call('decideRequest', elsewhere, {requestId: 'reouverture1', approve: true}), /boutique/);
  assert.equal((await get(`cashSessions/${till}`)).status, 'closed');

  await call('decideRequest', allowed, {requestId: 'reouverture1', approve: true});
  const reopened = await get(`cashSessions/${till}`);
  assert.equal(reopened.status, 'open');
  assert.equal(reopened.reopenCount, 1);
  assert.equal(reopened.reopenRequest, 'reouverture1');
  assert.equal((await get('requests/reouverture1')).status, 'approved');
  assert.equal(await sale(), true, 'le vendeur vend de nouveau');

  // Déjà ouverte : une seconde demande ne peut pas être appliquée.
  await ask('reouverture2');
  await assert.rejects(call('decideRequest', allowed, {requestId: 'reouverture2', approve: true}), /déjà ouverte/);

  // Refermée puis demande rejetée : elle reste fermée.
  await write(null, `cashSessions/${till}`, {status: 'closed'}, 'update');
  await call('decideRequest', allowed, {requestId: 'reouverture2', approve: false});
  assert.equal((await get('requests/reouverture2')).status, 'rejected');
  assert.equal((await get(`cashSessions/${till}`)).status, 'closed');
});
