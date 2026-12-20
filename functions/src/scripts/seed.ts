/**
 * Données de départ : boutiques, catalogue, produits, stock et comptes de démonstration.
 *
 * Avec les émulateurs (recommandé pour commencer) :
 *   export FIRESTORE_EMULATOR_HOST=127.0.0.1:8085
 *   export FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9098
 *   export GCLOUD_PROJECT=<id du projet>
 *   npm run seed
 *
 * Sur le vrai projet : définir GOOGLE_APPLICATION_CREDENTIALS (clé de compte de service)
 * et GCLOUD_PROJECT, puis OWNER_EMAIL et OWNER_PASSWORD. Ne lancer qu'une seule fois.
 */
import {initializeApp} from 'firebase-admin/app';
import {getAuth} from 'firebase-admin/auth';
import {FieldValue, Timestamp, getFirestore} from 'firebase-admin/firestore';

import {DEFAULT_SCHEDULE, hashCode, lateMinutes, shopDay, shopTimeMs} from '../attendance';

initializeApp({projectId: process.env.GCLOUD_PROJECT});
const db = getFirestore();
const auth = getAuth();

const DEMO_PASSWORD = process.env.DEMO_PASSWORD ?? 'demo-1234';

const shops = [
  {id: 'kolwezi-centre', name: 'Kolwezi Centre', city: 'Kolwezi'},
  {id: 'kolwezi-manika', name: 'Kolwezi Manika', city: 'Kolwezi'},
  {id: 'kananga', name: 'Kananga', city: 'Kananga'},
];

const products = [
  {id: 'plaquettes-avant-bajaj', name: 'Plaquettes de frein avant', reference: 'BJ-PF-150', engine: 'Moto', brand: 'Bajaj Boxer', category: 'Freinage', price: 12, cost: 8.4, qty: [20, 18, 8]},
  {id: 'chaine-428h', name: 'Chaîne de distribution 428H', reference: 'TV-CH-428', engine: 'Tricycle', brand: 'TVS King', category: 'Transmission', price: 18, cost: 12.5, qty: [11, 12, 8]},
  {id: 'bougie-ngk-c7hsa', name: 'Bougie NGK C7HSA', reference: 'NGK-C7HSA', engine: 'Moto', brand: 'Haojue', category: 'Électricité', price: 3, cost: 1.6, qty: [64, 46, 30]},
  {id: 'pneu-arriere-300-18', name: 'Pneu arrière 3.00-18', reference: 'PN-300-18', engine: 'Moto', brand: 'Bajaj Boxer', category: 'Roues', price: 35, cost: 26, qty: [9, 8, 5]},
  {id: 'filtre-huile-tvs', name: 'Filtre à huile', reference: 'TV-FH-01', engine: 'Tricycle', brand: 'TVS King', category: 'Filtres', price: 5, cost: 3.1, qty: [1, 2, 0]},
  {id: 'cable-embrayage-haojue', name: 'Câble d’embrayage', reference: 'HJ-CE-01', engine: 'Moto', brand: 'Haojue', category: 'Commandes', price: 6, cost: 3.9, qty: [0, 6, 2]},
  {id: 'ampoule-phare-12v', name: 'Ampoule phare 12V', reference: 'BR-AP-12', engine: 'Moto', brand: 'Bajaj RE', category: 'Électricité', price: 4, cost: 2.2, qty: [25, 20, 13]},
];

async function ensureUser(email: string, password: string, name: string, role: string, shopId: string | null, permissions: string[] = [], extra: Record<string, unknown> = {}) {
  let uid: string;
  try {
    uid = (await auth.getUserByEmail(email)).uid;
  } catch {
    uid = (await auth.createUser({email, password, displayName: name})).uid;
  }
  await db.collection('users').doc(uid).set({name, email, phone: '', role, shopId, active: true, permissions, ...extra, createdAt: FieldValue.serverTimestamp()});
  return uid;
}

/** Deux semaines de présences ; code personnel de démonstration : 4821. */
async function seedAttendance(people: {uid: string; name: string}[], shopId: string) {
  const batch = db.batch();
  const now = Date.now();
  batch.set(db.collection('settings').doc('attendance'), {startDay: shopDay(now - 14 * 86400_000), default: DEFAULT_SCHEDULE, closedDays: []});
  for (const [i, p] of people.entries()) {
    batch.set(db.collection('userSecrets').doc(p.uid), {punch: hashCode('4821')}, {merge: true});
    for (let d = 14; d >= 1; d--) {
      const day = shopDay(now - d * 86400_000);
      if (new Date(`${day}T00:00:00Z`).getUTCDay() === 0 || (d + i) % 9 === 0) continue;
      const checkIn = shopTimeMs(day, (d + i) % 4 === 0 ? '08:32' : '07:55');
      batch.set(db.collection('attendance').doc(`${p.uid}_${day}`), {
        uid: p.uid, userName: p.name, shopId, day, status: 'present',
        checkIn: Timestamp.fromMillis(checkIn), checkOut: Timestamp.fromMillis(shopTimeMs(day, '17:05')),
        lateMinutes: lateMinutes(checkIn, DEFAULT_SCHEDULE), updatedAt: FieldValue.serverTimestamp(),
      });
    }
  }
  await batch.commit();
}

async function main() {
  const batch = db.batch();
  for (const s of shops) batch.set(db.collection('shops').doc(s.id), {name: s.name, city: s.city, createdAt: FieldValue.serverTimestamp()});
  batch.set(db.collection('settings').doc('app'), {usdToCdf: 2850, currency: 'USD'});
  batch.set(db.collection('settings').doc('catalog'), {
    engines: ['Moto', 'Tricycle', 'Autre'],
    brands: ['Bajaj Boxer', 'Bajaj RE', 'TVS King', 'Haojue', 'SK'],
    categories: ['Freinage', 'Transmission', 'Électricité', 'Roues', 'Filtres', 'Commandes', 'Moteur', 'Carrosserie', 'Embrayage', 'Suspension & direction', 'Roulements'],
  });
  for (const p of products) {
    const total = p.qty.reduce((a, b) => a + b, 0);
    batch.set(db.collection('products').doc(p.id), {
      name: p.name, reference: p.reference, engine: p.engine, brand: p.brand, category: p.category,
      price: p.price, avgCost: p.cost, totalQty: total, photoUrl: null, active: true, createdAt: FieldValue.serverTimestamp(),
    });
    p.qty.forEach((q, i) => {
      const shopId = shops[i].id;
      batch.set(db.collection('stock').doc(`${shopId}_${p.id}`), {shopId, productId: p.id, qty: q, updatedAt: FieldValue.serverTimestamp()});
    });
  }
  await batch.commit();

  const ownerEmail = process.env.OWNER_EMAIL ?? 'proprietaire@demo.local';
  const ownerPassword = process.env.OWNER_PASSWORD ?? DEMO_PASSWORD;
  await ensureUser(ownerEmail, ownerPassword, 'Propriétaire', 'owner', null);

  // Super admin : gère tous les comptes et peut agir dans n'importe quel rôle.
  const adminEmail = process.env.ADMIN_EMAIL ?? 'admin@demo.local';
  const adminPassword = process.env.ADMIN_PASSWORD ?? DEMO_PASSWORD;
  if (process.env.SEED_ADMIN !== 'false') {
    await ensureUser(adminEmail, adminPassword, 'Super Admin', 'admin', null, [], {viewRole: 'admin', viewShopId: null});
  }

  if (process.env.SEED_DEMO_STAFF !== 'false') {
    await ensureUser('gerant@demo.local', DEMO_PASSWORD, 'Patrick Ilunga', 'manager', 'kolwezi-centre', ['dashboard', 'createProduct', 'attendance']);
    const seller = await ensureUser('vendeur@demo.local', DEMO_PASSWORD, 'Joël Kabeya', 'seller', 'kolwezi-centre', [], {hasPunchCode: true});
    const storekeeper = await ensureUser('magasin@demo.local', DEMO_PASSWORD, 'Sarah Kalenga', 'storekeeper', 'kolwezi-centre', [], {hasPunchCode: true});
    await seedAttendance([{uid: seller, name: 'Joël Kabeya'}, {uid: storekeeper, name: 'Sarah Kalenga'}], 'kolwezi-centre');
  }
  console.log(`Données de départ créées. Propriétaire : ${ownerEmail} · Admin : ${adminEmail}`);
}

main().then(() => process.exit(0)).catch((e) => {
  console.error(e);
  process.exit(1);
});
