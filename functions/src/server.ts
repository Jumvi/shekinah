/**
 * Fait tourner les Cloud Functions sur un simple serveur Node, sans le forfait Blaze.
 *
 * Les fonctions de index.ts sont reprises telles quelles : les fonctions appelables sont des
 * gestionnaires HTTP, et les déclencheurs Firestore sont remplacés par l'écoute des documents
 * encore à traiter. Au démarrage, tout ce qui attendait est donc rattrapé.
 *
 * Variables : PORT, GOOGLE_APPLICATION_CREDENTIALS (chemin de la clé du compte de service).
 */
import express from 'express';
import {DocumentReference, FieldValue, Query, QueryDocumentSnapshot, getFirestore} from 'firebase-admin/firestore';

import {TIME_ZONE} from './config';
import * as functions from './index';

const RETRY_MS = 5 * 60 * 1000;
const RESUBSCRIBE_MS = 30 * 1000;
const ALERTS_CHECK_MS = 3600 * 1000;

const db = getFirestore();

// ---------------------------------------------------------------------------
// Documents à traiter : un seul à la fois, dans l'ordre d'arrivée
// ---------------------------------------------------------------------------

type Handler = (snap: QueryDocumentSnapshot) => Promise<unknown>;

let queue: Promise<void> = Promise.resolve();
const failed = new Map<string, {ref: DocumentReference; handler: Handler}>();

function enqueue(snap: QueryDocumentSnapshot, handler: Handler) {
  queue = queue.then(async () => {
    try {
      await handler(snap);
      failed.delete(snap.ref.path);
    } catch (e) {
      failed.set(snap.ref.path, {ref: snap.ref, handler});
      console.error(`Échec sur ${snap.ref.path}, nouvel essai plus tard :`, e);
    }
  });
}

async function retryFailed() {
  for (const [path, {ref, handler}] of [...failed]) {
    const snap = await ref.get();
    if (snap.exists) enqueue(snap as QueryDocumentSnapshot, handler);
    else failed.delete(path);
  }
}

function watch(name: string, query: Query, handler: Handler) {
  query.onSnapshot(
    (s) => s.docChanges().filter((c) => c.type !== 'removed').forEach((c) => enqueue(c.doc, handler)),
    (e) => {
      console.error(`Écoute de ${name} interrompue, reprise dans 30 s :`, e);
      setTimeout(() => watch(name, query, handler), RESUBSCRIBE_MS);
    },
  );
}

// Les déclencheurs ne lisent que event.data.
/* eslint-disable @typescript-eslint/no-explicit-any */
const created = (fn: {run: (event: any) => unknown}): Handler => async (snap) => fn.run({data: snap});
const written = (fn: {run: (event: any) => unknown}): Handler => async (snap) => fn.run({data: {after: snap}});

function watchAll() {
  const pending = (collection: string, field: string) => db.collection(collection).where(field, '==', false);
  watch('sales', pending('sales', 'stockApplied').where('status', 'in', ['completed', 'pending_debt']), written(functions.onSaleWritten));
  watch('stockEntries', pending('stockEntries', 'applied'), created(functions.onStockEntryCreated));
  watch('attendancePunches', pending('attendancePunches', 'applied'), created(functions.onPunchCreated));
  watch('damages', pending('damages', 'applied'), created(functions.onDamageCreated));
  watch('debtPayments', pending('debtPayments', 'applied'), created(functions.onDebtPaymentCreated));
  watch('transfers (sortie)', pending('transfers', 'outApplied'), written(functions.onTransferWritten));
  watch('transfers (entrée)', pending('transfers', 'inApplied').where('status', '==', 'received'), written(functions.onTransferWritten));
}

/** Le serveur dort souvent la nuit : les alertes sont calculées au premier réveil du jour. */
async function dailyAlerts() {
  const ref = db.collection('system').doc('alerts');
  const today = new Intl.DateTimeFormat('en-CA', {timeZone: TIME_ZONE}).format(new Date());
  if ((await ref.get()).get('day') === today) return;
  await (functions.dailyStockAlerts as {run: (event: any) => unknown}).run({});
  await (functions.cleanPunchPhotos as {run: (event: any) => unknown}).run({});
  await ref.set({day: today, computedAt: FieldValue.serverTimestamp()});
}

// ---------------------------------------------------------------------------
// HTTP
// ---------------------------------------------------------------------------

const {
  decideRequest, createStaffUser, setUserActive, setManagerPermissions, setUserRole, profitReport, refreshStockAlerts,
  resetActivationCode, activateAccount, updateMyProfile, setPunchCode, linkPhone, unlinkPhone, registerTablet, tabletTeam,
  correctAttendance, deleteUser, setManagerShops, setStaffEmail, adjustStock,
} = functions;
const callables = {
  decideRequest, createStaffUser, setUserActive, setManagerPermissions, setUserRole, profitReport, refreshStockAlerts,
  resetActivationCode, activateAccount, updateMyProfile, setPunchCode, linkPhone, unlinkPhone, registerTablet, tabletTeam,
  correctAttendance, deleteUser, setManagerShops, setStaffEmail, adjustStock,
};

const app = express();
app.disable('x-powered-by');
app.use(express.json({limit: '100kb'}));

/** Appelée par l'application pour réveiller le serveur. */
app.get('/wake', (_req, res) => {
  res.set('Access-Control-Allow-Origin', '*').status(204).end();
});
for (const [name, handler] of Object.entries(callables)) {
  // onCall vérifie lui-même la méthode, le jeton de connexion et CORS.
  app.all(`/${name}`, (req, res) => void handler(req as any, res));
}

const logError = (what: string) => (e: unknown) => console.error(`${what} :`, e);

const port = Number(process.env.PORT ?? 8787);
app.listen(port, () => {
  console.log(`Serveur prêt sur le port ${port}.`);
  watchAll();
  setInterval(() => void retryFailed().catch(logError('Nouvel essai')), RETRY_MS);
  const alerts = () => void dailyAlerts().catch(logError('Alertes de rupture'));
  alerts();
  setInterval(alerts, ALERTS_CHECK_MS);
});
