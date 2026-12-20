import {randomBytes} from 'node:crypto';

import {initializeApp} from 'firebase-admin/app';
import {getAuth} from 'firebase-admin/auth';
import {DocumentReference, DocumentSnapshot, FieldValue, Timestamp, WriteBatch, getFirestore} from 'firebase-admin/firestore';
import {setGlobalOptions} from 'firebase-functions/v2';
import {onDocumentCreated, onDocumentWritten} from 'firebase-functions/v2/firestore';
import {CallableRequest, HttpsError, onCall} from 'firebase-functions/v2/https';
import * as logger from 'firebase-functions/logger';
import {onSchedule} from 'firebase-functions/v2/scheduler';

import * as attendance from './attendance';
import {ALERT_MIN_DAYS, ALERT_WINDOW_DAYS, MANAGER_PERMISSIONS, ManagerPermission, REGION, ROLES, Role, TIME_ZONE} from './config';
import {applyDebtPayment, summarizeDebts, DebtSaleRow, DebtPaymentRow} from './debt';
import {orderReception} from './orders';
import {ShopFigures, computeProfit} from './profit';
import {StockLine, activeShop, aggregateLines, assignedShops, newAverageCost, saleDiscount, stockAlert, stockCorrection} from './stock';

initializeApp();
const db = getFirestore();
setGlobalOptions({region: REGION, maxInstances: 10});

type MovementType = 'sale' | 'return' | 'exchange' | 'entry' | 'damaged' | 'transfer_out' | 'transfer_in' | 'adjustment';

interface SaleLine {
  productId: string;
  name: string;
  qty: number;
  unitPrice: number;
  listPrice?: number;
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
  /** Champs à écrire sur le document source, calculés à partir des coûts moyens et des prix catalogue. */
  sourceUpdate?: (costs: Map<string, number>, prices: Map<string, number>) => Record<string, unknown>;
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
    const prices = new Map<string, number>();
    ids.forEach((id, i) => {
      const p = productSnaps[i];
      if (!p.exists) throw new Error(`Produit inconnu : ${id}`);
      const line = agg.get(id)!;
      const avg = Number(p.get('avgCost') ?? 0);
      const totalQty = Number(p.get('totalQty') ?? 0);
      const isPricedEntry = line.qty > 0 && line.unitCost !== undefined;
      const nextAvg = isPricedEntry ? newAverageCost(totalQty, avg, line.qty, line.unitCost!) : avg;
      costs.set(id, avg);
      prices.set(id, Number(p.get('price') ?? 0));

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
      ...(change.sourceUpdate ? change.sourceUpdate(costs, prices) : {}),
      [change.guardField]: true,
    });
    return true;
  });
}

// ---------------------------------------------------------------------------
// Déclencheurs Firestore
// ---------------------------------------------------------------------------

/** Réduction d'une vente : recalculée ici, pour que le propriétaire la voie même si elle n'est pas signalée. */
function discountFields(lines: SaleLine[], prices: Map<string, number>) {
  const d = saleDiscount(lines, prices);
  return {
    lines: d.lines,
    fields: {hasDiscount: d.total > 0, discountTotal: d.total, discountUndeclared: d.undeclared, discountChecked: true},
  };
}

/** Ventes, retours et échanges : sortie de stock et coût des pièces vendues. Dette : demande au propriétaire. */
export const onSaleWritten = onDocumentWritten('sales/{saleId}', async (event) => {
  const after = event.data?.after;
  if (!after?.exists) return;
  const sale = after.data()!;
  const created = !event.data?.before?.exists;

  if (created && sale.status === 'pending_debt' && !sale.requestId) {
    // Identifiant fixe : la même vente ne peut pas créer deux demandes.
    const req = db.collection('requests').doc(`debt_${after.id}`);
    const soldLines = (sale.lines ?? []) as SaleLine[];
    const ids = [...new Set(soldLines.map((l) => l.productId))];
    const products = ids.length ? await db.getAll(...ids.map((id) => db.collection('products').doc(id))) : [];
    const discount = discountFields(soldLines, new Map(products.map((p) => [p.id, Number(p.get('price') ?? 0)])));
    const discountTotal = discount.fields.discountTotal;
    await db.batch()
      .create(req, {
        type: 'debt',
        status: 'pending',
        shopId: sale.shopId,
        createdBy: sale.sellerId,
        createdByName: sale.sellerName ?? '',
        summary: `${sale.customer?.name ?? 'Client'} · ${sale.total} $${discountTotal > 0 ? ` · réduction ${discountTotal} $` : ''}`,
        payload: {
          saleId: after.id,
          amount: sale.total,
          customer: sale.customer ?? null,
          dueDate: sale.dueDate ?? null,
          discountTotal,
          discountReason: sale.discountReason ?? null,
        },
        createdAt: FieldValue.serverTimestamp(),
      })
      .update(after.ref, {requestId: req.id, lines: discount.lines, ...discount.fields})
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
    sourceUpdate: (costs, prices) => {
      // Une dette a déjà été contrôlée à sa création, au prix catalogue de ce jour-là.
      const discount = type === 'sale' && sale.discountChecked !== true ? discountFields(lines, prices) : {lines, fields: {}};
      const withCost = discount.lines.map((l) => ({...l, unitCost: costs.get(l.productId) ?? 0}));
      return {
        ...discount.fields,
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
    // Une commande répartie est reçue quand chaque boutique a réceptionné sa part.
    const ref = db.collection('supplierOrders').doc(d.supplierOrderId);
    await db.runTransaction(async (tx) => {
      const order = await tx.get(ref);
      if (!order.exists) return;
      const update = orderReception(order.data()!, d.shopId);
      tx.update(ref, {
        ...update,
        stockEntryIds: FieldValue.arrayUnion(snap.id),
        ...(update.status === 'received' ? {receivedAt: FieldValue.serverTimestamp()} : {}),
      });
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

/** Versement d'un client sur sa dette : appliqué tout de suite, le propriétaire en est informé. */
export const onDebtPaymentCreated = onDocumentCreated('debtPayments/{paymentId}', async (event) => {
  const snap = event.data;
  if (!snap) return;
  await db.runTransaction(async (tx) => {
    const payment = await tx.get(snap.ref);
    if (!payment.exists || payment.get('applied') === true) return;
    const p = payment.data()!;
    const saleSnap = p.saleId ? await tx.get(db.collection('sales').doc(String(p.saleId))) : null;
    const sale = saleSnap?.exists ? saleSnap.data()! : null;
    const r = !sale
      ? ({ok: false, reason: 'Vente à crédit introuvable.'} as const)
      : sale.shopId !== p.shopId
        ? ({ok: false, reason: 'Cette dette appartient à une autre boutique.'} as const)
        : applyDebtPayment(sale.status === 'completed' ? sale.debt : null, Number(p.amount));
    if (!r.ok || !saleSnap) {
      tx.update(snap.ref, {applied: true, status: 'rejected', reason: r.ok ? '' : r.reason, appliedAt: FieldValue.serverTimestamp()});
      return;
    }

    tx.update(saleSnap.ref, {
      'debt.paid': r.paid,
      'debt.lastPaymentAt': FieldValue.serverTimestamp(),
      ...(r.settled ? {'debt.status': 'paid', 'debt.paidAt': FieldValue.serverTimestamp()} : {}),
    });
    tx.update(snap.ref, {
      applied: true,
      status: 'applied',
      remainingAfter: r.remaining,
      appliedAt: FieldValue.serverTimestamp(),
    });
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
  /** Boutique ouverte. */
  shopId: string | null;
  /** Toutes ses boutiques. */
  shopIds: string[];
  permissions: string[];
  name: string;
}

async function requireCaller(req: CallableRequest): Promise<Caller> {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Connexion requise.');
  const snap = await db.collection('users').doc(req.auth.uid).get();
  if (!snap.exists || snap.get('active') !== true) throw new HttpsError('permission-denied', 'Compte inactif.');
  const realRole = snap.get('role') as Role;
  const isAdmin = realRole === 'admin';
  const shopId = activeShop(snap.data()!);
  return {
    uid: req.auth.uid,
    realRole,
    role: isAdmin ? ((snap.get('viewRole') as Role | undefined) ?? 'admin') : realRole,
    shopId,
    shopIds: isAdmin ? (shopId ? [shopId] : []) : assignedShops(snap.data()!),
    permissions: isAdmin ? [...MANAGER_PERMISSIONS] : (snap.get('permissions') ?? []),
    name: snap.get('name') ?? '',
  };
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

/** Gérant à qui le propriétaire a ouvert cette fonction ; il n'agit que sur sa boutique ouverte. */
function managerCan(c: Caller, permission: ManagerPermission): boolean {
  return c.role === 'manager' && c.shopId !== null && c.permissions.includes(permission);
}

/** Propriétaire, ou gérant autorisé pour cette fonction. */
async function requireOwnerOr(req: CallableRequest, permission: ManagerPermission): Promise<Caller> {
  const c = await requireCaller(req);
  if (c.role !== 'owner' && !managerCan(c, permission)) throw new HttpsError('permission-denied', 'Non autorisé.');
  return c;
}

/** Comptes : le propriétaire, un admin, ou un gérant autorisé pour son équipe. */
async function requireTeamManager(req: CallableRequest): Promise<Caller> {
  const c = await requireCaller(req);
  if (c.realRole !== 'admin' && c.role !== 'owner' && !managerCan(c, 'team')) {
    throw new HttpsError('permission-denied', 'Réservé au propriétaire.');
  }
  return c;
}

/** Le propriétaire, ou un gérant autorisé pour sa boutique, valide ou rejette une demande ; l'effet est appliqué ici. */
export const decideRequest = onCall(async (req) => {
  const owner = await requireOwnerOr(req, 'approveRequests');
  const {requestId, approve, note} = req.data as {requestId: string; approve: boolean; note?: string};
  if (!requestId || typeof approve !== 'boolean') throw new HttpsError('invalid-argument', 'requestId et approve requis.');

  await db.runTransaction(async (tx) => {
    const ref = db.collection('requests').doc(requestId);
    const snap = await tx.get(ref);
    if (!snap.exists) throw new HttpsError('not-found', 'Demande introuvable.');
    const r = snap.data()!;
    if (r.status !== 'pending') throw new HttpsError('failed-precondition', 'Demande déjà traitée.');
    if (owner.role === 'manager') {
      if (r.shopId !== owner.shopId) throw new HttpsError('permission-denied', 'Cette demande n’est pas de votre boutique.');
      if (r.createdBy === owner.uid) throw new HttpsError('permission-denied', 'Vous ne pouvez pas valider votre propre demande.');
      if (r.type === 'manager_change') throw new HttpsError('permission-denied', 'Réservé au propriétaire.');
    }
    const p = r.payload ?? {};

    // Lectures avant écritures (règle des transactions Firestore).
    let saleSnap: DocumentSnapshot | null = null;
    if (r.type === 'debt') saleSnap = await tx.get(db.collection('sales').doc(p.saleId));
    let tillSnap: DocumentSnapshot | null = null;
    if (r.type === 'cash_reopen' && approve) {
      // Seule la caisse du vendeur qui demande, et seulement celle d'aujourd'hui.
      const expected = `${r.createdBy}_${attendance.shopDay(Date.now())}`;
      if (p.sessionId !== expected) throw new HttpsError('failed-precondition', 'Cette caisse n’est pas celle d’aujourd’hui.');
      tillSnap = await tx.get(db.collection('cashSessions').doc(expected));
      if (!tillSnap.exists) throw new HttpsError('not-found', 'Caisse introuvable.');
      if (tillSnap.get('status') !== 'closed') throw new HttpsError('failed-precondition', 'Cette caisse est déjà ouverte.');
    }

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
      } else if (r.type === 'cash_reopen') {
        tx.update(tillSnap!.ref, {
          status: 'open',
          reopenCount: Number(tillSnap!.get('reopenCount') ?? 0) + 1,
          reopenedBy: owner.uid,
          reopenedAt: FieldValue.serverTimestamp(),
          reopenRequest: requestId,
        });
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
  const caller = await requireTeamManager(req);
  const {name, password, phone, role} = req.data as Record<string, string>;
  const email = String(req.data?.email ?? '').trim();
  if (!name || !email || !role) throw new HttpsError('invalid-argument', 'Champs manquants.');
  if (!ROLES.includes(role as Role)) throw new HttpsError('invalid-argument', 'Rôle invalide.');
  if (caller.realRole !== 'admin' && !SHOP_ROLES.includes(role as Role)) {
    throw new HttpsError('permission-denied', 'Seul le super admin crée des propriétaires ou des admins.');
  }
  // Un gérant n'ajoute que des vendeurs et des magasiniers, dans sa boutique.
  if (caller.role === 'manager' && caller.realRole !== 'admin') {
    if (!['seller', 'storekeeper'].includes(role)) throw new HttpsError('permission-denied', 'Seul le propriétaire crée un gérant.');
    req.data = {...req.data, shopId: caller.shopId, shopIds: [caller.shopId]};
  }
  // Sans mot de passe, la personne active son compte avec le code à 6 chiffres. Les anciennes versions
  // de l'application envoient encore un mot de passe provisoire.
  if (password && password.length < 8) throw new HttpsError('invalid-argument', 'Mot de passe de 8 caractères minimum.');
  const shops = await shopFields(role as Role, req.data);

  const user = await getAuth()
    .createUser({email, password: password || randomBytes(24).toString('base64'), displayName: name})
    .catch(emailError);
  const code = password ? null : attendance.newActivationCode();
  const batch = db.batch();
  if (code) batch.set(secretsOf(user.uid), {activation: activationFor(code)});
  batch.set(db.collection('users').doc(user.uid), {
    name,
    email,
    phone: phone ?? '',
    role,
    ...shops,
    active: true,
    permissions: [],
    ...(role === 'admin' ? {viewRole: 'admin', viewShopId: null} : {}),
    activated: !code,
    profileDone: false,
    createdAt: FieldValue.serverTimestamp(),
  });
  await batch.commit();
  return {uid: user.uid, code};
});

/** Erreurs d'adresse de Firebase Auth, en clair pour celui qui crée le compte. */
function emailError(e: {code?: string}): never {
  if (e?.code === 'auth/email-already-exists') throw new HttpsError('already-exists', 'Cet e-mail est déjà utilisé par un autre compte.');
  if (e?.code === 'auth/invalid-email') throw new HttpsError('invalid-argument', 'E-mail invalide.');
  throw e;
}

/**
 * Boutiques à enregistrer sur un compte. Un gérant peut en avoir plusieurs : la première est la
 * principale (présences). Les anciennes versions de l'application n'envoient que shopId.
 */
async function shopFields(role: Role, data: {shopId?: unknown; shopIds?: unknown}): Promise<{shopId: string | null; shopIds: string[]}> {
  if (!SHOP_ROLES.includes(role)) return {shopId: null, shopIds: []};
  const asked = role === 'manager' && Array.isArray(data?.shopIds) && data.shopIds.length ? data.shopIds : [data?.shopId];
  const ids = [...new Set(asked)].filter((id): id is string => typeof id === 'string' && id !== '');
  if (!ids.length) throw new HttpsError('invalid-argument', 'Boutique obligatoire pour ce rôle.');
  const found = await db.getAll(...ids.map((id) => db.collection('shops').doc(id)));
  if (found.some((d) => !d.exists)) throw new HttpsError('not-found', 'Boutique introuvable.');
  return {shopId: ids[0], shopIds: ids};
}

/**
 * Le propriétaire ou l'admin change la boutique d'un employé : plusieurs pour un gérant (la première est la
 * principale), une seule pour un vendeur ou un magasinier. Sa caisse et ses pointages suivent la nouvelle boutique.
 */
export const setManagerShops = onCall(async (req) => {
  const target = await manageableUser(await requireOwnerOrAdmin(req), req.data?.uid);
  const role = target.get('role') as Role;
  if (!SHOP_ROLES.includes(role)) throw new HttpsError('failed-precondition', 'Ce compte n’est pas rattaché à une boutique.');
  const shopIds = Array.isArray(req.data?.shopIds) ? req.data.shopIds : [];
  await target.ref.update(await shopFields(role, {shopIds, shopId: shopIds[0]}));
  return {ok: true};
});

/** Corrige l'e-mail d'un compte jamais activé et rend un nouveau code. */
export const setStaffEmail = onCall(async (req) => {
  const target = await manageableUser(await requireTeamManager(req), req.data?.uid);
  const email = String(req.data?.email ?? '').trim();
  if (!email) throw new HttpsError('invalid-argument', 'E-mail requis.');
  if (target.get('activated') !== false) {
    throw new HttpsError('failed-precondition', 'Ce compte est déjà activé : son e-mail ne peut plus changer.');
  }
  await getAuth().updateUser(target.id, {email}).catch(emailError);
  const code = attendance.newActivationCode();
  const batch = db.batch();
  batch.update(target.ref, {email});
  batch.set(secretsOf(target.id), {activation: activationFor(code)}, {merge: true});
  await batch.commit();
  return {code};
});

/** Correction d'une quantité après comptage : appliquée tout de suite, avec son motif, et visible du propriétaire. */
export const adjustStock = onCall(async (req) => {
  const caller = await requireCaller(req);
  const {shopId, productId, expectedQty, newQty} = (req.data ?? {}) as Record<string, unknown>;
  const reason = String(req.data?.reason ?? '').trim().slice(0, 300);
  if (typeof shopId !== 'string' || !shopId || typeof productId !== 'string' || !productId) {
    throw new HttpsError('invalid-argument', 'Boutique et produit requis.');
  }
  if (caller.role !== 'owner' && !(caller.role === 'manager' && caller.shopIds.includes(shopId))) {
    throw new HttpsError('permission-denied', 'Vous ne pouvez pas corriger le stock de cette boutique.');
  }
  if (!reason) throw new HttpsError('invalid-argument', 'Indiquez le motif de la correction.');

  await db.runTransaction(async (tx) => {
    const [product, stock, shop] = await tx.getAll(
      db.collection('products').doc(productId), db.collection('stock').doc(`${shopId}_${productId}`), db.collection('shops').doc(shopId),
    );
    if (!product.exists || !shop.exists) throw new HttpsError('not-found', 'Produit ou boutique introuvable.');
    const current = Number(stock.get('qty') ?? 0);
    const delta = stockCorrection(current, newQty);
    if (delta === null) throw new HttpsError('invalid-argument', 'Quantité invalide.');
    // Une vente a pu arriver pendant le comptage : on ne l'efface pas.
    if (current !== expectedQty) {
      throw new HttpsError('failed-precondition', `Le stock a changé entre-temps : ${current} maintenant. Vérifiez puis recommencez.`);
    }
    if (delta === 0) throw new HttpsError('failed-precondition', 'La quantité est déjà la bonne.');
    tx.set(stock.ref, {shopId, productId, qty: current + delta, updatedAt: FieldValue.serverTimestamp()}, {merge: true});
    tx.update(product.ref, {totalQty: Number(product.get('totalQty') ?? 0) + delta, updatedAt: FieldValue.serverTimestamp()});
    tx.create(db.collection('movements').doc(), {
      type: 'adjustment' satisfies MovementType,
      shopId,
      productId,
      productName: product.get('name') ?? '',
      qty: delta,
      before: current,
      after: current + delta,
      reason,
      unitCost: Number(product.get('avgCost') ?? 0),
      refId: null,
      userId: caller.uid,
      userName: caller.name,
      createdAt: FieldValue.serverTimestamp(),
    });
  });
  return {ok: true};
});

/** Compte que le propriétaire ou l'admin peut gérer : jamais le sien, ni un propriétaire ou un admin pour un propriétaire. */
async function manageableUser(caller: Caller, uid: unknown): Promise<DocumentSnapshot> {
  if (typeof uid !== 'string' || !uid) throw new HttpsError('invalid-argument', 'uid requis.');
  if (uid === caller.uid) throw new HttpsError('failed-precondition', 'Action impossible sur votre propre compte.');
  const target = await db.collection('users').doc(uid).get();
  if (!target.exists) throw new HttpsError('not-found', 'Compte introuvable.');
  if (caller.realRole !== 'admin' && ['admin', 'owner'].includes(target.get('role'))) {
    throw new HttpsError('permission-denied', 'Seul le super admin peut gérer ce compte.');
  }
  if (caller.role === 'manager' && caller.realRole !== 'admin'
    && (!['seller', 'storekeeper'].includes(target.get('role')) || target.get('shopId') !== caller.shopId)) {
    throw new HttpsError('permission-denied', 'Ce compte n’est pas de votre équipe.');
  }
  return target;
}

/** Suspendre ou réactiver un compte. */
export const setUserActive = onCall(async (req) => {
  const caller = await requireTeamManager(req);
  const {uid, active} = req.data as {uid: string; active: boolean};
  if (typeof active !== 'boolean') throw new HttpsError('invalid-argument', 'active requis.');
  const target = await manageableUser(caller, uid);
  await getAuth().updateUser(uid, {disabled: !active});
  if (!active) await getAuth().revokeRefreshTokens(uid);
  await target.ref.update({active});
  return {ok: true};
});

/**
 * Le super admin supprime un compte pour de bon. Ventes, dépenses et présences restent : elles portent
 * déjà le nom de la personne. L'e-mail redevient libre.
 */
export const deleteUser = onCall(async (req) => {
  const target = await manageableUser(await requireAdmin(req), req.data?.uid);
  // La connexion d'abord : si la suite échoue, le compte reste dans la liste et l'on peut recommencer.
  await getAuth().deleteUser(target.id).catch((e) => {
    if (e?.code !== 'auth/user-not-found') throw e;
  });
  const batch = db.batch();
  batch.delete(target.ref);
  batch.delete(secretsOf(target.id));
  batch.delete(db.collection('userPhotos').doc(target.id));
  await batch.commit();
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
  if (!uid || !ROLES.includes(role as Role)) throw new HttpsError('invalid-argument', 'uid et rôle valides requis.');
  if (uid === admin.uid) throw new HttpsError('failed-precondition', 'Vous ne pouvez pas changer votre propre rôle.');
  const snap = await db.collection('users').doc(uid).get();
  if (!snap.exists) throw new HttpsError('not-found', 'Compte introuvable.');
  await snap.ref.update({
    role,
    ...(await shopFields(role as Role, req.data)),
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

  const [shopsSnap, salesSnap, expensesSnap, stockSnap, productsSnap, paymentsSnap, openDebtsSnap] = await Promise.all([
    db.collection('shops').get(),
    db.collection('sales').where('createdAt', '>=', start).where('createdAt', '<', end).get(),
    db.collection('expenses').where('date', '>=', start).where('date', '<', end).get(),
    shopId ? db.collection('stock').where('shopId', '==', shopId).get() : db.collection('stock').get(),
    db.collection('products').get(),
    db.collection('debtPayments').where('createdAt', '>=', start).where('createdAt', '<', end).get(),
    db.collection('sales').where('debt.status', '==', 'open').get(),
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
  const debts = summarizeDebts({
    sales: salesSnap.docs.map((d) => d.data() as DebtSaleRow),
    payments: paymentsSnap.docs.map((d) => d.data() as DebtPaymentRow),
    open: openDebtsSnap.docs.map((d) => d.data() as DebtSaleRow),
    shopId,
  });
  return {...report, salesCount, stockPieces, expensesBySource: bySource, debts, from, to, shopId};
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

// ---------------------------------------------------------------------------
// Première connexion et profil
// ---------------------------------------------------------------------------

/** Codes et clés d'un compte : jamais lisibles par l'application (voir firestore.rules). */
const secretsOf = (uid: string): DocumentReference => db.collection('userSecrets').doc(uid);

const activationFor = (code: string) => ({
  ...attendance.hashCode(code),
  fails: 0,
  expiresAt: Timestamp.fromMillis(Date.now() + attendance.ACTIVATION_DAYS * 86400_000),
});

/** Nouveau code de première connexion ; l'ancien ne marche plus. Sert aussi si le mot de passe est perdu. */
export const resetActivationCode = onCall(async (req) => {
  const caller = await requireTeamManager(req);
  const target = await manageableUser(caller, req.data?.uid);
  if (target.get('active') !== true) throw new HttpsError('failed-precondition', 'Ce compte est suspendu.');
  const code = attendance.newActivationCode();
  await secretsOf(target.id).set({activation: activationFor(code)}, {merge: true});
  return {code};
});

/** Première connexion, sans session : e-mail et code contre un mot de passe choisi par la personne. */
export const activateAccount = onCall(async (req) => {
  const {email, code, password} = (req.data ?? {}) as Record<string, unknown>;
  if (typeof email !== 'string' || typeof code !== 'string' || typeof password !== 'string') {
    throw new HttpsError('invalid-argument', 'Champs manquants.');
  }
  if (password.length < 8) throw new HttpsError('invalid-argument', 'Mot de passe de 8 caractères minimum.');
  // Même réponse dans tous les cas, pour ne pas révéler quelles adresses sont enregistrées.
  // La vraie raison va dans les journaux, sans l'e-mail ni le code.
  const refused = (reason: string) => {
    logger.warn(`Première connexion refusée : ${reason}`, {reason});
    return new HttpsError(
      'permission-denied',
      'Connexion refusée. Vérifiez d’abord l’e-mail, lettre par lettre : il doit être celui donné au propriétaire. '
        + 'Vérifiez ensuite le code. S’il a plus de 7 jours ou après 5 essais, demandez un nouveau code.',
    );
  };

  const user = await getAuth().getUserByEmail(email.trim()).catch((e) => {
    if (e?.code === 'auth/user-not-found' || e?.code === 'auth/invalid-email') return null;
    throw e;
  });
  if (!user) throw refused('unknown_email');
  if (user.disabled) throw refused('disabled');
  const refusal = await db.runTransaction(async (tx): Promise<string | null> => {
    const ref = secretsOf(user.uid);
    const activation = (await tx.get(ref)).get('activation');
    if (!activation) return 'no_code';
    if (activation.fails >= attendance.MAX_CODE_FAILS) return 'too_many';
    if (activation.expiresAt.toMillis() < Date.now()) return 'expired';
    if (!attendance.codeMatches(code, activation)) {
      tx.update(ref, {'activation.fails': FieldValue.increment(1)});
      return 'wrong_code';
    }
    tx.update(ref, {activation: FieldValue.delete()});
    return null;
  });
  if (refusal) throw refused(refusal);
  await getAuth().updateUser(user.uid, {password});
  await getAuth().revokeRefreshTokens(user.uid);
  await db.collection('users').doc(user.uid).update({activated: true});
  return {ok: true};
});

/** Chacun complète son nom et son téléphone ; le rôle et la boutique restent décidés par le propriétaire. */
export const updateMyProfile = onCall(async (req) => {
  const caller = await requireCaller(req);
  const text = (v: unknown) => (typeof v === 'string' ? v.trim().replace(/\s+/g, ' ').slice(0, 60) : '');
  const lastName = text(req.data?.lastName), middleName = text(req.data?.middleName);
  const firstName = text(req.data?.firstName), phone = text(req.data?.phone);
  if (!lastName || !firstName) throw new HttpsError('invalid-argument', 'Nom et prénom obligatoires.');
  const name = `${firstName} ${lastName}`;
  await db.collection('users').doc(caller.uid).update({lastName, middleName, firstName, phone, name, profileDone: true});
  await getAuth().updateUser(caller.uid, {displayName: name});
  return {name};
});

/**
 * Le code de pointage et le téléphone identifient la personne : sur une tablette restée ouverte, un
 * collègue ne doit pas pouvoir les changer. Le mot de passe doit avoir été saisi il y a moins de 10 minutes.
 */
function requireRecentLogin(req: CallableRequest) {
  const authTime = Number(req.auth?.token.auth_time ?? 0) * 1000;
  if (Date.now() - authTime > 10 * 60_000) throw new HttpsError('failed-precondition', 'Saisissez à nouveau votre mot de passe.');
}

async function requireStaff(req: CallableRequest): Promise<Caller> {
  const c = await requireCaller(req);
  if (!SHOP_ROLES.includes(c.realRole)) throw new HttpsError('permission-denied', 'Réservé au personnel des boutiques.');
  return c;
}

export const setPunchCode = onCall(async (req) => {
  const caller = await requireStaff(req);
  requireRecentLogin(req);
  const code = req.data?.code;
  if (!attendance.isPunchCode(code)) throw new HttpsError('invalid-argument', 'Choisissez 4 chiffres moins faciles à deviner.');
  const batch = db.batch();
  batch.set(secretsOf(caller.uid), {punch: attendance.hashCode(code), punchFails: 0, punchLockedUntil: null}, {merge: true});
  batch.update(db.collection('users').doc(caller.uid), {hasPunchCode: true});
  await batch.commit();
  return {ok: true};
});

/** Lie un téléphone au compte. Un téléphone par personne, une personne par téléphone. */
export const linkPhone = onCall(async (req) => {
  const caller = await requireStaff(req);
  requireRecentLogin(req);
  const installId = req.data?.installId;
  if (typeof installId !== 'string' || !/^[0-9a-f]{32}$/.test(installId)) throw new HttpsError('invalid-argument', 'Téléphone non reconnu.');
  const key = attendance.newSecret();
  await db.runTransaction(async (tx) => {
    const mine = await tx.get(secretsOf(caller.uid));
    const users = await tx.get(db.collection('userSecrets').where('phone.installId', '==', installId));
    if (users.docs.some((d) => d.id !== caller.uid)) {
      throw new HttpsError('already-exists', 'Ce téléphone est déjà lié à un autre employé.');
    }
    const linked = mine.get('phone.installId');
    if (linked && linked !== installId) {
      throw new HttpsError('already-exists', 'Un autre téléphone est déjà lié à votre compte. Demandez au propriétaire de le retirer.');
    }
    tx.set(mine.ref, {phone: {installId, key, linkedAt: FieldValue.serverTimestamp()}}, {merge: true});
    tx.update(db.collection('users').doc(caller.uid), {phoneLinked: true});
  });
  return {key};
});

/** Téléphone perdu ou remplacé : la personne pourra en lier un autre. */
export const unlinkPhone = onCall(async (req) => {
  const caller = await requireTeamManager(req);
  const target = await manageableUser(caller, req.data?.uid);
  const batch = db.batch();
  batch.set(secretsOf(target.id), {phone: FieldValue.delete()}, {merge: true});
  batch.update(target.ref, {phoneLinked: false});
  await batch.commit();
  return {ok: true};
});

// ---------------------------------------------------------------------------
// Présences
// ---------------------------------------------------------------------------

/** Le propriétaire enregistre la tablette d'une boutique ; la clé signe les QR et les pointages. */
export const registerTablet = onCall(async (req) => {
  const caller = await requireOwnerOr(req, 'shopSettings');
  const {shopId, name} = (req.data ?? {}) as Record<string, string>;
  if (caller.role === 'manager' && shopId !== caller.shopId) {
    throw new HttpsError('permission-denied', 'Vous ne réglez que votre boutique.');
  }
  if (!shopId || !(await db.collection('shops').doc(shopId).get()).exists) throw new HttpsError('not-found', 'Boutique introuvable.');
  const ref = db.collection('attendanceDevices').doc();
  const secret = attendance.newSecret();
  const batch = db.batch();
  batch.set(ref, {
    shopId,
    name: String(name || 'Tablette').slice(0, 60),
    active: true,
    createdBy: caller.uid,
    createdAt: FieldValue.serverTimestamp(),
  });
  batch.set(db.collection('deviceSecrets').doc(ref.id), {secret});
  await batch.commit();
  return {tabletId: ref.id, secret};
});

/** Personnes à afficher sur la tablette : nom seulement, jamais l'e-mail ni le téléphone. */
export const tabletTeam = onCall(async (req) => {
  await requireCaller(req);
  const {tabletId, at, signature} = (req.data ?? {}) as Record<string, string>;
  const tablet = await loadTablet(tabletId);
  if (!tablet || !attendance.signatureMatches(tablet.secret, `team.${tabletId}.${at}`, signature)) {
    throw new HttpsError('permission-denied', 'Cette tablette n’est plus enregistrée.');
  }
  // Un gérant pointe dans toutes ses boutiques ; les comptes plus anciens n'ont que shopId.
  const [main, several] = await Promise.all([
    db.collection('users').where('shopId', '==', tablet.shopId).get(),
    db.collection('users').where('shopIds', 'array-contains', tablet.shopId).get(),
  ]);
  const people = new Map([...main.docs, ...several.docs].map((d) => [d.id, d]));
  return {
    team: [...people.values()]
      .filter((d) => d.get('active') === true && SHOP_ROLES.includes(d.get('role')))
      .map((d) => ({uid: d.id, name: d.get('name') ?? '', hasPunchCode: d.get('hasPunchCode') === true})),
  };
});

async function loadTablet(id: unknown): Promise<{shopId: string; secret: string} | null> {
  if (typeof id !== 'string' || !/^[A-Za-z0-9]{1,64}$/.test(id)) return null;
  const [device, secret] = await db.getAll(db.collection('attendanceDevices').doc(id), db.collection('deviceSecrets').doc(id));
  if (device.get('active') !== true || !secret.exists) return null;
  return {shopId: device.get('shopId'), secret: secret.get('secret')};
}

/** Vérifie un pointage déclaré et l'applique à la journée de la personne. */
export const onPunchCreated = onDocumentCreated('attendancePunches/{punchId}', async (event) => {
  const snap = event.data;
  if (!snap) return;
  const method = snap.get('method');
  const tabletId = method === 'phone' ? attendance.parseQr(snap.get('qr'))?.tabletId : snap.get('tabletId');
  // Le navigateur du téléphone n'a pas de tablette : il prouve la présence par la position, la photo et le code.
  const tablet = method === 'browser' ? null : await loadTablet(tabletId);

  await db.runTransaction(async (tx) => {
    const punch = await tx.get(snap.ref);
    if (!punch.exists || punch.get('applied') === true) return;
    const p = punch.data()!;
    const atMs: number = p.at.toMillis();
    const receivedMs: number = p.createdAt.toMillis();
    const day = attendance.shopDay(atMs);
    const userRef = db.collection('users').doc(String(p.uid));
    const dayRef = db.collection('attendance').doc(`${p.uid}_${day}`);
    const [user, secrets, current, shop, settings] = await tx.getAll(
      userRef, secretsOf(userRef.id), dayRef, db.collection('shops').doc(p.shopId), db.collection('settings').doc('attendance'),
    );

    // Le code personnel est effacé dans tous les cas.
    const close = (data: Record<string, unknown>) =>
      tx.update(punch.ref, {code: FieldValue.delete(), applied: true, day, userName: user.get('name') ?? '', ...data});
    const reject = (reason: string) => close({result: 'rejected', reason});

    if (user.get('active') !== true || !SHOP_ROLES.includes(user.get('role'))) return void reject('Compte inactif.');
    const browser = p.method === 'browser';
    if (browser && p.uid !== p.createdBy) return void reject('On ne pointe que pour soi depuis son téléphone.');
    if (!browser && !tablet) return void reject('Tablette non enregistrée.');
    if ((tablet && tablet.shopId !== p.shopId) || !assignedShops(user.data()!).includes(p.shopId)) {
      return void reject('Cette personne n’est pas de cette boutique.');
    }
    if (atMs - receivedMs > attendance.CLOCK_GAP_MS) return void reject('L’heure de l’appareil est en avance.');

    /** Code personnel à 4 chiffres (tablette et navigateur) ; bloqué 15 minutes après trop d'essais. Rend le refus. */
    const codeRefusal = (): string | null => {
      if ((secrets.get('punchLockedUntil')?.toMillis() ?? 0) > receivedMs) return 'Trop de codes faux. Réessayez dans 15 minutes.';
      if (!secrets.get('punch')) return 'Aucun code personnel : à choisir dans « Mon profil ».';
      if (!attendance.codeMatches(p.code, secrets.get('punch'))) {
        const fails = Number(secrets.get('punchFails') ?? 0) + 1;
        const locked = fails >= attendance.MAX_CODE_FAILS;
        tx.update(secrets.ref, {
          punchFails: locked ? 0 : fails,
          punchLockedUntil: locked ? Timestamp.fromMillis(receivedMs + attendance.PUNCH_LOCK_MS) : null,
        });
        return 'Code personnel incorrect.';
      }
      if (secrets.get('punchFails')) tx.update(secrets.ref, {punchFails: 0});
      return null;
    };

    if (browser) {
      const refused = attendance.browserPunchRefusal({shop: shop.data() ?? {}, position: p.position ?? null, hasPhoto: p.hasPhoto === true});
      if (refused) return void reject(refused);
      const wrong = codeRefusal();
      if (wrong) return void reject(wrong);
    } else if (p.method === 'phone') {
      const qr = attendance.parseQr(p.qr)!;
      if (!attendance.signatureMatches(tablet!.secret, attendance.qrMessage(qr.tabletId, qr.step), qr.signature)) return void reject('QR non valable.');
      if (!attendance.qrIsFresh(qr.step, atMs, receivedMs)) return void reject('QR expiré. Vérifiez l’heure de la tablette et du téléphone.');
      if (!attendance.signatureMatches(secrets.get('phone.key'), attendance.punchMessage(p.uid, p.type, atMs, p.qr), p.signature)) {
        return void reject('Ce téléphone n’est pas celui de l’employé.');
      }
    } else {
      if (!attendance.signatureMatches(tablet!.secret, attendance.punchMessage(p.uid, p.type, atMs, p.tabletId), p.signature)) {
        return void reject('Tablette non reconnue.');
      }
      const wrong = codeRefusal();
      if (wrong) return void reject(wrong);
    }

    const ms = (field: string): number | null => current.get(field)?.toMillis() ?? null;
    const conflict = attendance.punchConflict(p.type, atMs, ms('checkIn'), ms('checkOut'));
    if (conflict) return void reject(conflict);

    const {flags, distance} = attendance.punchFlags({
      position: p.position ?? null, shop: shop.data() ?? {}, atMs, receivedMs, method: p.method, hasPhoto: p.hasPhoto === true,
    });
    // Position contrôlée seulement si la boutique est placée sur la carte (punchFlags).
    const refusal = attendance.punchRefusal(flags);
    if (refusal) return void reject(refusal);
    const schedule = attendance.scheduleFor(settings.data(), p.shopId);
    const details = {at: p.at, receivedAt: p.createdAt, method: p.method, distance, photoId: p.hasPhoto === true ? punch.id : null};
    tx.set(dayRef, {
      uid: p.uid,
      userName: user.get('name') ?? '',
      shopId: p.shopId,
      day,
      status: 'present',
      ...(p.type === 'in'
        ? {checkIn: p.at, in: details, lateMinutes: attendance.lateMinutes(atMs, schedule, settings.get('closedDays') ?? [])}
        : {checkOut: p.at, out: details}),
      ...(flags.length ? {flags: FieldValue.arrayUnion(...flags), reviewed: false} : {}),
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true});
    close({result: 'accepted', flags});
  });
});

/** Correction par le propriétaire, ou par un gérant autorisé pour un autre membre de sa boutique. */
export const correctAttendance = onCall(async (req) => {
  const caller = await requireCaller(req);
  const {uid, day, status, checkIn, checkOut, reason} = (req.data ?? {}) as Record<string, string | null>;
  const isManager = caller.role === 'manager' && caller.permissions.includes('attendance');
  if (caller.role !== 'owner' && !isManager) throw new HttpsError('permission-denied', 'Non autorisé.');
  if (!uid || !attendance.isDay(day) || !['present', 'justified', 'absent'].includes(status ?? '')) {
    throw new HttpsError('invalid-argument', 'Champs manquants.');
  }
  if (day > attendance.shopDay(Date.now())) throw new HttpsError('invalid-argument', 'Ce jour n’est pas encore arrivé.');
  if (!reason?.trim()) throw new HttpsError('invalid-argument', 'Indiquez le motif de la correction.');
  if (uid === caller.uid) throw new HttpsError('permission-denied', 'Vous ne pouvez pas corriger vos propres pointages.');
  const present = status === 'present';
  if (present && !attendance.isTime(checkIn)) throw new HttpsError('invalid-argument', 'Heure d’arrivée invalide.');
  if (present && checkOut && (!attendance.isTime(checkOut) || checkOut < checkIn!)) {
    throw new HttpsError('invalid-argument', 'Heure de départ invalide.');
  }

  const ref = db.collection('attendance').doc(`${uid}_${day}`);
  await db.runTransaction(async (tx) => {
    const [user, current, settings] = await tx.getAll(
      db.collection('users').doc(uid), ref, db.collection('settings').doc('attendance'),
    );
    if (!user.exists || !SHOP_ROLES.includes(user.get('role'))) throw new HttpsError('not-found', 'Employé introuvable.');
    const shopId: string = current.get('shopId') ?? user.get('shopId');
    if (isManager && shopId !== caller.shopId) throw new HttpsError('permission-denied', 'Cet employé n’est pas de votre boutique.');
    const time = (t: string | null) => (present && t ? Timestamp.fromMillis(attendance.shopTimeMs(day, t)) : null);
    const arrival = time(checkIn);
    tx.set(ref, {
      uid,
      userName: user.get('name') ?? '',
      shopId,
      day,
      status,
      checkIn: arrival,
      checkOut: time(checkOut),
      lateMinutes: arrival
        ? attendance.lateMinutes(arrival.toMillis(), attendance.scheduleFor(settings.data(), shopId), settings.get('closedDays') ?? [])
        : 0,
      reviewed: true,
      // Les anciennes valeurs restent dans le document.
      corrections: FieldValue.arrayUnion({
        by: caller.uid,
        byName: caller.name,
        at: Timestamp.now(),
        reason: reason.trim().slice(0, 300),
        before: {
          status: current.get('status') ?? null,
          checkIn: current.get('checkIn') ?? null,
          checkOut: current.get('checkOut') ?? null,
        },
      }),
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true});
  });
  return {ok: true};
});

/** Les photos de pointage ne servent qu'à vérifier : supprimées après 60 jours. */
export const cleanPunchPhotos = onSchedule({schedule: 'every day 03:00', timeZone: TIME_ZONE}, async () => {
  const limit = Timestamp.fromMillis(Date.now() - attendance.PHOTO_DAYS * 86400_000);
  for (;;) {
    const old = await db.collection('punchPhotos').where('createdAt', '<', limit).limit(200).select().get();
    if (old.empty) return;
    const batch = db.batch();
    old.docs.forEach((d) => batch.delete(d.ref));
    await batch.commit();
  }
});
