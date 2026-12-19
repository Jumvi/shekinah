// Accès REST à l'émulateur Firestore, sans dépendance.

export const PROJECT = process.env.GCLOUD_PROJECT ?? 'demo-rules';
export const HOST = process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8085';
export const ROOT = `projects/${PROJECT}/databases/(default)/documents`;
export const BASE = `http://${HOST}/v1/${ROOT}`;

/** Jour et heure de la boutique (UTC+2), comme les règles. */
export const shopToday = () => new Date(Date.now() + 2 * 3600_000).toISOString().slice(0, 10);

// ---------------------------------------------------------------- REST

export function encode(v) {
  if (v === null) return {nullValue: null};
  if (v instanceof Date) return {timestampValue: v.toISOString()};
  if (typeof v === 'boolean') return {booleanValue: v};
  if (typeof v === 'number') return Number.isInteger(v) ? {integerValue: String(v)} : {doubleValue: v};
  if (typeof v === 'string') return {stringValue: v};
  if (Array.isArray(v)) return {arrayValue: {values: v.map(encode)}};
  return {mapValue: {fields: Object.fromEntries(Object.entries(v).map(([k, x]) => [k, encode(x)]))}};
}

export const SERVER_TIME = Symbol('serverTime');

/** Jeton non signé, accepté par l'émulateur. */
export function token(uid) {
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  return `${b64({alg: 'none', typ: 'JWT'})}.${b64({
    sub: uid, user_id: uid, iss: `https://securetoken.google.com/${PROJECT}`, aud: PROJECT, iat: now, exp: now + 3600, auth_time: now,
    firebase: {sign_in_provider: 'password'},
  })}.`;
}

/**
 * Écrit un document en tant que [uid] (ou en administrateur si uid est null, sans règles).
 * mode : 'create' (le document ne doit pas exister), 'update' (il doit exister) ou 'set'.
 * Rend true si l'écriture est acceptée.
 */
export async function write(uid, path, data, mode = 'set') {
  const fields = {}, transforms = [];
  for (const [k, v] of Object.entries(data)) {
    if (v === SERVER_TIME) transforms.push({fieldPath: k, setToServerValue: 'REQUEST_TIME'});
    else fields[k] = encode(v);
  }
  const w = {update: {name: `${ROOT}/${path}`, fields}, updateTransforms: transforms};
  if (mode === 'create') w.currentDocument = {exists: false};
  if (mode === 'update') {
    w.currentDocument = {exists: true};
    w.updateMask = {fieldPaths: Object.keys(data).filter((k) => data[k] !== SERVER_TIME)};
  }
  const res = await fetch(`${BASE}:commit`, {
    method: 'POST',
    headers: {'Content-Type': 'application/json', Authorization: `Bearer ${uid === null ? 'owner' : token(uid)}`},
    body: JSON.stringify({writes: [w]}),
  });
  if (res.ok) return true;
  const body = await res.text();
  if (res.status !== 403 && !body.includes('PERMISSION_DENIED')) throw new Error(`${res.status} ${body}`);
  return false;
}

/** Ajoute un document à une collection (identifiant automatique). */
export const add = (uid, collection, data) => write(uid, `${collection}/${Math.random().toString(36).slice(2)}`, data, 'create');

export async function read(uid, path) {
  const res = await fetch(`${BASE}/${path}`, {headers: {Authorization: `Bearer ${token(uid)}`}});
  return res.ok;
}

/** Lit un document en administrateur ; rend ses champs décodés, ou null. */
export async function get(path) {
  const res = await fetch(`${BASE}/${path}`, {headers: {Authorization: 'Bearer owner'}});
  if (!res.ok) return null;
  return decode({mapValue: (await res.json())});
}

export function decode(v) {
  if ('nullValue' in v) return null;
  if ('booleanValue' in v) return v.booleanValue;
  if ('integerValue' in v) return Number(v.integerValue);
  if ('doubleValue' in v) return v.doubleValue;
  if ('stringValue' in v) return v.stringValue;
  if ('timestampValue' in v) return new Date(v.timestampValue);
  if ('arrayValue' in v) return (v.arrayValue.values ?? []).map(decode);
  if ('mapValue' in v) return Object.fromEntries(Object.entries(v.mapValue.fields ?? {}).map(([k, x]) => [k, decode(x)]));
  return v;
}

/** Attend qu'une condition sur un document soit vraie (travail des Cloud Functions). */
export async function waitFor(path, ok, ms = 20000) {
  const end = Date.now() + ms;
  for (;;) {
    const d = await get(path);
    if (d && ok(d)) return d;
    if (Date.now() > end) throw new Error(`Délai dépassé pour ${path} : ${JSON.stringify(d)}`);
    await new Promise((r) => setTimeout(r, 250));
  }
}

export const clear = () => fetch(`http://${HOST}/emulator/v1/${ROOT}`, {method: 'DELETE'});
