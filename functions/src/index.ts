import {initializeApp} from 'firebase-admin/app';
import {getAuth} from 'firebase-admin/auth';
import {DocumentReference, DocumentSnapshot, FieldValue, Timestamp, WriteBatch, getFirestore} from 'firebase-admin/firestore';
import {setGlobalOptions} from 'firebase-functions/v2';
import {onDocumentCreated, onDocumentWritten} from 'firebase-functions/v2/firestore';
import {CallableRequest, HttpsError, onCall} from 'firebase-functions/v2/https';
import * as logger from 'firebase-functions/logger';
import {onSchedule} from 'firebase-functions/v2/scheduler';

import {ALERT_MIN_DAYS, ALERT_WINDOW_DAYS, MANAGER_PERMISSIONS, REGION, ROLES, Role, TIME_ZONE} from './config';
import {ShopFigures, computeProfit} from './profit';
import {StockLine, aggregateLines, newAverageCost, stockAlert} from './stock';

initializeApp();
const db = getFirestore();
setGlobalOptions({region: REGION, maxInstances: 10});

type MovementType = 'sale' | 'return' | 'exchange' | 'entry' | 'damaged' | 'transfer_out' | 'transfer_in';

interface SaleLine {
  productId: string;
  name: string;
  qty: number;
  unitPrice: number;
  unitCost?: number;
}

// ---------------------------------------------------------------------------
// Stock : une seule fonction applique tous les mouvements, dans une transaction.
// ---------------------------------------------------------------------------

interface StockChange {
  shopId: string;
  type: MovementType;
  refId: string;
  lines: StockLine[];
  userId?: string | null;
  /** Document source, marqué comme appliqué dans la même transaction (idempotence). */
  source: DocumentReference;
  guardField: string;
  /** Champs à écrire sur le document source, calculés à partir des coûts moyens. */
  sourceUpdate?: (costs: Map<string, number>) => Record<string, unknown>;
}

async function applyStockChange(change: StockChange): Promise<boolean> {
  return db.runTransaction(async (tx) => {
    const sourceSnap = await tx.get(change.source);
    if (!sourceSnap.exists || sourceSnap.get(change.guardField) === true) return false;

    const agg = aggregateLines(change.lines);
    const ids = [...agg.keys()];
    const productRefs = ids.map((id) => db.collection('products').doc(id));
    const stockRefs = ids.map((id) => db.collection('stock').doc(`${change.shopId}_${id}`));
    const productSnaps = ids.length ? await tx.getAll(...productRefs) : [];
    const stockSnaps = ids.length ? await tx.getAll(...stockRefs) : [];

    const costs = new Map<string, number>();
    ids.forEach((id, i) => {
      const p = productSnaps[i];
      if (!p.exists) throw new Error(`Produit inconnu : ${id}`);
      const line = agg.get(id)!;
      const avg = Number(p.get('avgCost') ?? 0);
      const totalQty = Number(p.get('totalQty') ?? 0);
      const isPricedEntry = line.qty > 0 && line.unitCost !== undefined;
      const nextAvg = isPricedEntry ? newAverageCost(totalQty, avg, line.qty, line.unitCost!) : avg;
      costs.set(id, avg);

      tx.update(p.ref, {totalQty: totalQty + line.qty, avgCost: nextAvg, updatedAt: FieldValue.serverTimestamp()});
      const current = stockSnaps[i].exists ? Number(stockSnaps[i].get('qty') ?? 0) : 0;
      tx.set(
        stockRefs[i],
        {shopId: change.shopId, productId: id, qty: current + line.qty, updatedAt: FieldValue.serverTimestamp()},
        {merge: true},
      );
      tx.create(db.collection('movements').doc(), {
        type: change.type,
        shopId: change.shopId,
        productId: id,
        qty: line.qty,
        unitCost: isPricedEntry ? line.unitCost : avg,
        refId: change.refId,
        userId: change.userId ?? null,
        createdAt: FieldValue.serverTimestamp(),
      });
    });

    tx.update(change.source, {
      ...(change.sourceUpdate ? change.sourceUpdate(costs) : {}),
      [change.guardField]: true,
    });
    return true;
  });
}

// ---------------------------------------------------------------------------
// Déclencheurs Firestore
// ---------------------------------------------------------------------------

/** Ventes, retours et échanges : sortie de stock et coût des pièces vendues. Dette : demande au propriétaire. */
export const onSaleWritten = onDocumentWritten('sales/{saleId}', async (event) => {
  const after = event.data?.after;
  if (!after?.exists) return;
  const sale = after.data()!;
  const created = !event.data?.before?.exists;

  if (created && sale.status === 'pending_debt' && !sale.requestId) {
    // Identifiant fixe : la même vente ne peut pas créer deux demandes.
    const req = db.collection('requests').doc(`debt_${after.id}`);
    await db.batch()
      .create(req, {
        type: 'debt',
        status: 'pending',
        shopId: sale.shopId,
        createdBy: sale.sellerId,
        createdByName: sale.sellerName ?? '',
        summary: `${sale.customer?.name ?? 'Client'} · ${sale.total} $`,
        payload: {saleId: after.id, amount: sale.total, customer: sale.customer ?? null, dueDate: sale.dueDate ?? null},
        createdAt: FieldValue.serverTimestamp(),
      })
      .update(after.ref, {requestId: req.id})
      .commit();
    return;
  }

  if (sale.status !== 'completed' || sale.stockApplied === true) return;
  const lines = (sale.lines ?? []) as SaleLine[];
  const type: MovementType = sale.type === 'refund' ? 'return' : sale.type === 'exchange' ? 'exchange' : 'sale';
  await applyStockChange({
    shopId: sale.shopId,
    type,
    refId: after.id,
    userId: sale.sellerId,
    // Une ligne vendue sort du stock ; une ligne retournée (quantité négative) y revient.
    lines: lines.map((l) => ({productId: l.productId, qty: -l.qty})),
    source: after.ref,
    guardField: 'stockApplied',
    sourceUpdate: (costs) => {
      const withCost = lines.map((l) => ({...l, unitCost: costs.get(l.productId) ?? 0}));
      return {
        lines: withCost,
        costTotal: Math.round(withCost.reduce((s, l) => s + l.qty * (l.unitCost ?? 0), 0) * 100) / 100,
        pieces: withCost.reduce((s, l) => s + l.qty, 0),
      };
    },
  });
});

/** Entrée de stock (réception de commande ou entrée manuelle) : stock et coût moyen. */
export const onStockEntryCreated = onDocumentCreated('stockEntries/{entryId}', async (event) => {
  const snap = event.data;
  if (!snap) return;
  const d = snap.data();
  const applied = await applyStockChange({
    shopId: d.shopId,
    type: 'entry',
    refId: snap.id,
    userId: d.createdBy,
    lines: (d.lines ?? []).map((l: {productId: string; qty: number; unitCost: number}) => ({
      productId: l.productId,
      qty: Math.abs(l.qty),
      unitCost: Number(l.unitCost ?? 0),
    })),
    source: snap.ref,
    guardField: 'applied',
  });
  if (applied && d.supplierOrderId) {
    await db.collection('supplierOrders').doc(d.supplierOrderId).update({
      status: 'received',
      receivedAt: FieldValue.serverTimestamp(),
      stockEntryId: snap.id,
    });
  }
});

/** Pièce abîmée : sortie de stock. */
export const onDamageCreated = onDocumentCreated('damages/{damageId}', async (event) => {
  const snap = event.data;
  if (!snap) return;
  const d = snap.data();
  await applyStockChange({
    shopId: d.shopId,
    type: 'damaged',
    refId: snap.id,
    userId: d.createdBy,
    lines: [{productId: d.productId, qty: -Math.abs(Number(d.qty))}],
    source: snap.ref,
    guardField: 'applied',
  });
});

/** Transfert : sortie à l'envoi, entrée à la confirmation par la boutique d'arrivée. */
export const onTransferWritten = onDocumentWritten('transfers/{transferId}', async (event) => {
  const after = event.data?.after;
  if (!after?.exists) return;
  const t = after.data()!;
  const lines = (t.lines ?? []) as {productId: string; qty: number}[];
  if (!t.outApplied) {
    await applyStockChange({
      shopId: t.fromShopId,
      type: 'transfer_out',
      refId: after.id,
      userId: t.createdBy,
      lines: lines.map((l) => ({productId: l.productId, qty: -Math.abs(l.qty)})),
      source: after.ref,
      guardField: 'outApplied',
    });
  }
  if (t.status === 'received' && !t.inApplied) {
    await applyStockChange({
      shopId: t.toShopId,
      type: 'transfer_in',
      refId: after.id,
      userId: t.receivedBy ?? null,
      lines: lines.map((l) => ({productId: l.productId, qty: Math.abs(l.qty)})),
      source: after.ref,
      guardField: 'inApplied',
    });
  }
});

// ---------------------------------------------------------------------------
// Fonctions appelables
// ---------------------------------------------------------------------------

interface Caller {
  uid: string;
  /** Rôle effectif : pour un admin, le rôle qu'il a choisi d'endosser (viewRole). */
  role: Role;
  /** Rôle enregistré sur le compte. */
  realRole: Role;
  shopId: string | null;
  permissions: string[];
  name: string;
}

async function requireCaller(req: CallableRequest): Promise<Caller> {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Connexion requise.');
  const snap = await db.collection('users').doc(req.auth.uid).get();
  if (!snap.exists || snap.get('active') !== true) throw new HttpsError('permission-denied', 'Compte inactif.');
  const realRole = snap.get('role') as Role;
  const isAdmin = realRole === 'admin';
  return {
    uid: req.auth.uid,
    realRole,
    role: isAdmin ? ((snap.get('viewRole') as Role | undefined) ?? 'admin') : realRole,
    shopId: (isAdmin ? snap.get('viewShopId') : snap.get('shopId')) ?? null,
    permissions: isAdmin ? [...MANAGER_PERMISSIONS] : (snap.get('permissions') ?? []),
    name: snap.get('name') ?? '',
  };
}

async function requireOwner(req: CallableRequest): Promise<Caller> {
  const c = await requireCaller(req);
  if (c.role !== 'owner') throw new HttpsError('permission-denied', 'Réservé au propriétaire.');
  return c;
}

/** Gestion des comptes : le propriétaire (dans son rôle) ou un admin (quelle que soit sa vue). */
async function requireOwnerOrAdmin(req: CallableRequest): Promise<Caller> {
  const c = await requireCaller(req);
  if (c.realRole !== 'admin' && c.role !== 'owner') throw new HttpsError('permission-denied', 'Réservé au propriétaire.');
  return c;
}

async function requireAdmin(req: CallableRequest): Promise<Caller> {
  const c = await requireCaller(req);
  if (c.realRole !== 'admin') throw new HttpsError('permission-denied', 'Réservé au super admin.');
  return c;
}

const SHOP_ROLES: Role[] = ['manager', 'storekeeper', 'seller'];

/** Le propriétaire valide ou rejette une demande ; l'effet est appliqué ici. */
export const decideRequest = onCall(async (req) => {
  const owner = await requireOwner(req);
  const {requestId, approve, note} = req.data as {requestId: string; approve: boolean; note?: string};
  if (!requestId || typeof approve !== 'boolean') throw new HttpsError('invalid-argument', 'requestId et approve requis.');

  await db.runTransaction(async (tx) => {
    const ref = db.collection('requests').doc(requestId);
    const snap = await tx.get(ref);
    if (!snap.exists) throw new HttpsError('not-found', 'Demande introuvable.');
    const r = snap.data()!;
    if (r.status !== 'pending') throw new HttpsError('failed-precondition', 'Demande déjà traitée.');
    const p = r.payload ?? {};

    // Lectures avant écritures (règle des transactions Firestore).
    let saleSnap: DocumentSnapshot | null = null;
    if (r.type === 'debt') saleSnap = await tx.get(db.collection('sales').doc(p.saleId));

    if (approve) {
      if (r.type === 'return') {
        tx.create(db.collection('sales').doc(), {
          type: 'refund',
          shopId: r.shopId,
          sellerId: r.createdBy,
          sellerName: r.createdByName ?? '',
          lines: [{productId: p.productId, name: p.productName, qty: -Math.abs(p.qty), unitPrice: p.unitPrice}],
          total: -Math.abs(p.qty) * p.unitPrice,
          paymentMode: 'cash',
          status: 'completed',
          stockApplied: false,
          fromRequest: requestId,
          createdAt: FieldValue.serverTimestamp(),
        });
      } else if (r.type === 'exchange') {
        const total = p.outQty * p.outPrice - p.inQty * p.inPrice;
        tx.create(db.collection('sales').doc(), {
          type: 'exchange',
          shopId: r.shopId,
          sellerId: r.createdBy,
          sellerName: r.createdByName ?? '',
          lines: [
            {productId: p.inProductId, name: p.inName, qty: -Math.abs(p.inQty), unitPrice: p.inPrice},
            {productId: p.outProductId, name: p.outName, qty: Math.abs(p.outQty), unitPrice: p.outPrice},
          ],
          total,
          paymentMode: 'cash',
          status: 'completed',
          stockApplied: false,
          fromRequest: requestId,
          createdAt: FieldValue.serverTimestamp(),
        });
      } else if (r.type === 'debt') {
        if (!saleSnap?.exists) throw new HttpsError('not-found', 'Vente à crédit introuvable.');
        tx.update(saleSnap.ref, {status: 'completed', debt: {status: 'open', amount: saleSnap.get('total'), paid: 0}});
      } else if (r.type === 'manager_change') {
        if (p.action === 'createProduct') {
          const prod = p.product ?? {};
          tx.create(db.collection('products').doc(), {
            name: prod.name,
            reference: prod.reference ?? '',
            engine: prod.engine ?? '',
            brand: prod.brand ?? '',
            category: prod.category ?? '',
            price: Number(prod.price ?? 0),
            avgCost: 0,
            totalQty: 0,
            photoUrl: null,
            active: true,
            createdAt: FieldValue.serverTimestamp(),
          });
        } else if (p.action === 'setPrice') {
          tx.update(db.collection('products').doc(p.productId), {price: Number(p.price), updatedAt: FieldValue.serverTimestamp()});
        } else {
          throw new HttpsError('invalid-argument', `Action inconnue : ${p.action}`);
        }
      }
    } else if (r.type === 'debt' && saleSnap?.exists) {
      tx.update(saleSnap.ref, {status: 'rejected'});
    }

    tx.update(ref, {
      status: approve ? 'approved' : 'rejected',
      decidedBy: owner.uid,
      decidedAt: FieldValue.serverTimestamp(),
      decisionNote: note ?? null,
    });
  });
  return {ok: true};
});

/** Le propriétaire crée le compte d'un membre de l'équipe ; l'admin peut aussi créer propriétaires et admins. */
export const createStaffUser = onCall(async (req) => {
  const caller = await requireOwnerOrAdmin(req);
  const {name, email, password, phone, role} = req.data as Record<string, string>;
  const shopId = (req.data?.shopId as string | null | undefined) || null;
  if (!name || !email || !password || !role) throw new HttpsError('invalid-argument', 'Champs manquants.');
  if (!ROLES.includes(role as Role)) throw new HttpsError('invalid-argument', 'Rôle invalide.');
  if (caller.realRole !== 'admin' && !SHOP_ROLES.includes(role as Role)) {
    throw new HttpsError('permission-denied', 'Seul le super admin crée des propriétaires ou des admins.');
  }
  if (password.length < 8) throw new HttpsError('invalid-argument', 'Mot de passe de 8 caractères minimum.');
  await checkShop(role as Role, shopId);

  const user = await getAuth().createUser({email, password, displayName: name});
  await db.collection('users').doc(user.uid).set({
    name,
    email,
    phone: phone ?? '',
    role,
    shopId: SHOP_ROLES.includes(role as Role) ? shopId : null,
    active: true,
    permissions: [],
    ...(role === 'admin' ? {viewRole: 'admin', viewShopId: null} : {}),
    createdAt: FieldValue.serverTimestamp(),
  });
  return {uid: user.uid};
});

async function checkShop(role: Role, shopId: string | null) {
  if (!SHOP_ROLES.includes(role)) return;
  if (!shopId) throw new HttpsError('invalid-argument', 'Boutique obligatoire pour ce rôle.');
  const shop = await db.collection('shops').doc(shopId).get();
  if (!shop.exists) throw new HttpsError('not-found', 'Boutique introuvable.');
}

/** Suspendre ou réactiver un compte. */
export const setUserActive = onCall(async (req) => {
  const caller = await requireOwnerOrAdmin(req);
  const {uid, active} = req.data as {uid: string; active: boolean};
  if (!uid || typeof active !== 'boolean') throw new HttpsError('invalid-argument', 'uid et active requis.');
  if (uid === caller.uid) throw new HttpsError('failed-precondition', 'Vous ne pouvez pas suspendre votre propre compte.');
  const target = await db.collection('users').doc(uid).get();
  if (!target.exists) throw new HttpsError('not-found', 'Compte introuvable.');
  if (caller.realRole !== 'admin' && ['admin', 'owner'].includes(target.get('role'))) {
    throw new HttpsError('permission-denied', 'Seul le super admin peut suspendre ce compte.');
  }
  await getAuth().updateUser(uid, {disabled: !active});
  if (!active) await getAuth().revokeRefreshTokens(uid);
  await target.ref.update({active});
  return {ok: true};
});

/** Le propriétaire ou l'admin ouvre ou ferme des fonctions au gérant. */
export const setManagerPermissions = onCall(async (req) => {
  await requireOwnerOrAdmin(req);
  const {uid, permissions} = req.data as {uid: string; permissions: string[]};
  const allowed = (permissions ?? []).filter((p) => (MANAGER_PERMISSIONS as readonly string[]).includes(p));
  const snap = await db.collection('users').doc(uid).get();
  if (!snap.exists || snap.get('role') !== 'manager') throw new HttpsError('failed-precondition', 'Ce compte n’est pas un gérant.');
  await snap.ref.update({permissions: allowed});
  return {permissions: allowed};
});

/** Le super admin change le rôle et la boutique d'un compte. */
export const setUserRole = onCall(async (req) => {
  const admin = await requireAdmin(req);
  const {uid, role} = req.data as {uid: string; role: string};
  const shopId = (req.data?.shopId as string | null | undefined) || null;
  if (!uid || !ROLES.includes(role as Role)) throw new HttpsError('invalid-argument', 'uid et rôle valides requis.');
  if (uid === admin.uid) throw new HttpsError('failed-precondition', 'Vous ne pouvez pas changer votre propre rôle.');
  const snap = await db.collection('users').doc(uid).get();
  if (!snap.exists) throw new HttpsError('not-found', 'Compte introuvable.');
  await checkShop(role as Role, shopId);
  await snap.ref.update({
    role,
    shopId: SHOP_ROLES.includes(role as Role) ? shopId : null,
    permissions: role === 'manager' ? (snap.get('permissions') ?? []) : [],
    viewRole: role === 'admin' ? 'admin' : FieldValue.delete(),
    viewShopId: role === 'admin' ? null : FieldValue.delete(),
  });
  return {ok: true};
});

/** Tableau de bord : chiffre d'affaires, pièces, dépenses et bénéfice réel sur une période. */
export const profitReport = onCall(async (req) => {
  const caller = await requireCaller(req);
  const {from, to} = req.data as {from: string; to: string; shopId?: string | null};
  let shopId = (req.data?.shopId as string | null) ?? null;
  if (caller.role !== 'owner') {
    if (caller.role !== 'manager' || !caller.permissions.includes('dashboard')) {
      throw new HttpsError('permission-denied', 'Tableau de bord non autorisé.');
    }
    shopId = caller.shopId; // le gérant ne voit que sa boutique
  }
  const start = Timestamp.fromDate(new Date(from));
  const end = Timestamp.fromDate(new Date(to));

  const [shopsSnap, salesSnap, expensesSnap, stockSnap, productsSnap] = await Promise.all([
    db.collection('shops').get(),
    db.collection('sales').where('createdAt', '>=', start).where('createdAt', '<', end).get(),
    db.collection('expenses').where('date', '>=', start).where('date', '<', end).get(),
    shopId ? db.collection('stock').where('shopId', '==', shopId).get() : db.collection('stock').get(),
    db.collection('products').get(),
  ]);

  const shopNames = new Map(shopsSnap.docs.map((d) => [d.id, String(d.get('name') ?? d.id)]));
  const figures = new Map<string, ShopFigures>();
  const fig = (id: string): ShopFigures => {
    if (!figures.has(id)) figures.set(id, {shopId: id, shopName: shopNames.get(id) ?? id, revenue: 0, cogs: 0, pieces: 0});
    return figures.get(id)!;
  };
  if (shopId) fig(shopId);
  else shopNames.forEach((_, id) => fig(id));

  let salesCount = 0;
  for (const d of salesSnap.docs) {
    const s = d.data();
    if (s.status !== 'completed' || s.stockApplied !== true) continue;
    if (shopId && s.shopId !== shopId) continue;
    if ((s.type ?? 'sale') === 'sale') salesCount++; // les retours et échanges ne sont pas des ventes
    const f = fig(s.shopId);
    f.revenue += Number(s.total ?? 0);
    f.cogs += Number(s.costTotal ?? 0);
    f.pieces += Number(s.pieces ?? 0);
  }

  // Dépenses : celles de la boutique, plus une part des dépenses communes
  // (sans boutique) au prorata du chiffre d'affaires quand on filtre une boutique.
  let ownExpenses = 0;
  let commonExpenses = 0;
  const bySource: Record<string, number> = {cash: 0, owner: 0, fixed: 0};
  for (const d of expensesSnap.docs) {
    const e = d.data();
    const amount = Number(e.amount ?? 0);
    if (!e.shopId) commonExpenses += amount;
    else if (!shopId || e.shopId === shopId) ownExpenses += amount;
    else continue;
    bySource[e.source ?? 'owner'] = (bySource[e.source ?? 'owner'] ?? 0) + amount;
  }
  let expenses = ownExpenses + commonExpenses;
  if (shopId) {
    const allRevenue = salesSnap.docs
      .filter((d) => d.get('status') === 'completed' && d.get('stockApplied') === true)
      .reduce((s, d) => s + Number(d.get('total') ?? 0), 0);
    const shopRevenue = fig(shopId).revenue;
    const shopsCount = Math.max(shopNames.size, 1);
    const ratio = allRevenue > 0 ? shopRevenue / allRevenue : 1 / shopsCount;
    expenses = ownExpenses + commonExpenses * ratio;
  }

  const avgCost = new Map(productsSnap.docs.map((d) => [d.id, Number(d.get('avgCost') ?? 0)]));
  let stockValue = 0;
  let stockPieces = 0;
  for (const d of stockSnap.docs) {
    const qty = Math.max(Number(d.get('qty') ?? 0), 0);
    stockPieces += qty;
    stockValue += qty * (avgCost.get(d.get('productId')) ?? 0);
  }

  const report = computeProfit({shops: [...figures.values()], expenses, stockValue});
  return {...report, salesCount, stockPieces, expensesBySource: bySource, from, to, shopId};
});

// ---------------------------------------------------------------------------
// Alertes de rupture
// ---------------------------------------------------------------------------

async function computeStockAlerts(): Promise<number> {
  const since = Timestamp.fromMillis(Date.now() - ALERT_WINDOW_DAYS * 24 * 3600 * 1000);
  const [movesSnap, stockSnap, productsSnap, shopsSnap, oldAlerts] = await Promise.all([
    db.collection('movements').where('createdAt', '>=', since).get(),
    db.collection('stock').get(),
    db.collection('products').get(),
    db.collection('shops').get(),
    db.collection('stockAlerts').get(),
  ]);
  const sold = new Map<string, number>();
  for (const d of movesSnap.docs) {
    if (d.get('type') !== 'sale') continue;
    const key = `${d.get('shopId')}_${d.get('productId')}`;
    sold.set(key, (sold.get(key) ?? 0) + Math.abs(Number(d.get('qty') ?? 0)));
  }
  const products = new Map(productsSnap.docs.map((d) => [d.id, d.data()]));
  const shops = new Map(shopsSnap.docs.map((d) => [d.id, String(d.get('name') ?? d.id)]));

  const writes: {id: string; data: Record<string, unknown>}[] = [];
  for (const d of stockSnap.docs) {
    const p = products.get(d.get('productId'));
    if (!p || p.active === false) continue;
    const alert = stockAlert(Number(d.get('qty') ?? 0), sold.get(d.id) ?? 0, ALERT_WINDOW_DAYS, ALERT_MIN_DAYS);
    if (!alert) continue;
    writes.push({
      id: d.id,
      data: {
        shopId: d.get('shopId'),
        shopName: shops.get(d.get('shopId')) ?? '',
        productId: d.get('productId'),
        productName: p.name ?? '',
        brand: p.brand ?? '',
        category: p.category ?? '',
        qty: Number(d.get('qty') ?? 0),
        ...alert,
        computedAt: FieldValue.serverTimestamp(),
      },
    });
  }

  // Remplace les anciennes alertes, par lots de 400 écritures.
  const ops: ((b: WriteBatch) => void)[] = [
    ...oldAlerts.docs.map((d) => (b: WriteBatch) => b.delete(d.ref)),
    ...writes.map((w) => (b: WriteBatch) => b.set(db.collection('stockAlerts').doc(w.id), w.data)),
  ];
  for (let i = 0; i < ops.length; i += 400) {
    const batch = db.batch();
    ops.slice(i, i + 400).forEach((op) => op(batch));
    await batch.commit();
  }
  logger.info(`Alertes de stock recalculées : ${writes.length}`);
  return writes.length;
}

export const dailyStockAlerts = onSchedule({schedule: 'every day 02:00', timeZone: TIME_ZONE}, async () => {
  await computeStockAlerts();
});

export const refreshStockAlerts = onCall(async (req) => {
  const c = await requireCaller(req);
  if (c.role !== 'owner' && !(c.role === 'manager' && c.permissions.includes('orders'))) {
    throw new HttpsError('permission-denied', 'Non autorisé.');
  }
  return {count: await computeStockAlerts()};
});
