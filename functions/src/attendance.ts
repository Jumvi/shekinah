/** Présences : fonctions pures (codes, signatures, position, horaires), testées sans Firebase. */
import {createHmac, randomBytes, randomInt, scryptSync, timingSafeEqual} from 'node:crypto';

/** Les boutiques sont à UTC+2 toute l'année (pas d'heure d'été). Même valeur dans lib/core/attendance.dart. */
export const SHOP_UTC_OFFSET_MINUTES = 120;

/** Durée d'affichage d'un QR, en secondes. Même valeur dans lib/core/attendance.dart. */
export const QR_STEP_SECONDS = 30;

/** Écart admis entre le QR et l'heure du scan : lecture, empreinte, horloges légèrement décalées. */
export const QR_TOLERANCE_MS = 2 * 60 * 1000;

/** Au-delà, l'heure du pointage est « à vérifier ». */
export const CLOCK_GAP_MS = 10 * 60 * 1000;

export const MAX_CODE_FAILS = 5;
export const PUNCH_LOCK_MS = 15 * 60 * 1000;
export const ACTIVATION_DAYS = 7;
export const PHOTO_DAYS = 60;
export const DEFAULT_RADIUS = 100;

/** Précision GPS au-delà de laquelle la marge n'est plus accordée, en mètres. */
const MAX_ACCURACY_MARGIN = 100;

/** Pointage depuis le navigateur du téléphone : précision GPS maximale admise, en mètres. */
export const MAX_BROWSER_ACCURACY = 150;

// ---------------------------------------------------------------------------
// Codes et signatures
// ---------------------------------------------------------------------------

export interface HashedCode {
  hash: string;
  salt: string;
}

export const newActivationCode = (): string => String(randomInt(0, 1_000_000)).padStart(6, '0');
export const newSecret = (): string => randomBytes(32).toString('hex');

export function hashCode(code: string, salt = randomBytes(16).toString('hex')): HashedCode {
  return {salt, hash: scryptSync(code, salt, 32).toString('hex')};
}

export function codeMatches(code: unknown, stored: HashedCode | null | undefined): boolean {
  if (typeof code !== 'string' || !stored?.hash || !stored.salt) return false;
  return safeEqual(hashCode(code, stored.salt).hash, stored.hash);
}

export const isPunchCode = (code: unknown): code is string =>
  typeof code === 'string' && /^\d{4}$/.test(code) && !/^(\d)\1{3}$/.test(code) && code !== '1234';

export const sign = (secret: string, message: string): string =>
  createHmac('sha256', secret).update(message).digest('hex').slice(0, 32);

function safeEqual(a: string, b: string): boolean {
  const x = Buffer.from(a), y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

export const signatureMatches = (secret: unknown, message: string, signature: unknown): boolean =>
  typeof secret === 'string' && secret !== '' && typeof signature === 'string' && safeEqual(sign(secret, message), signature);

/** Contenu du QR : GB1.<tablette>.<tranche de 30 s>.<signature>. */
export function parseQr(qr: unknown): {tabletId: string; step: number; signature: string} | null {
  if (typeof qr !== 'string') return null;
  const m = /^GB1\.([A-Za-z0-9]{1,64})\.(\d{1,12})\.([0-9a-f]{32})$/.exec(qr);
  return m ? {tabletId: m[1], step: Number(m[2]), signature: m[3]} : null;
}

export const qrMessage = (tabletId: string, step: number): string => `${tabletId}.${step}`;

/**
 * Le QR doit correspondre à l'heure de réception. Hors ligne, il doit correspondre à l'heure du
 * téléphone ; le retard d'envoi est alors signalé par ailleurs (voir punchFlags).
 */
export function qrIsFresh(step: number, atMs: number, receivedMs: number): boolean {
  const start = step * QR_STEP_SECONDS * 1000;
  const near = (t: number) => t >= start - QR_TOLERANCE_MS && t <= start + QR_STEP_SECONDS * 1000 + QR_TOLERANCE_MS;
  return near(receivedMs) || near(atMs);
}

export const punchMessage = (uid: string, type: string, atMs: number, proof: string): string =>
  `${uid}.${type}.${atMs}.${proof}`;

// ---------------------------------------------------------------------------
// Position
// ---------------------------------------------------------------------------

export interface Position {
  lat: number;
  lng: number;
  accuracy?: number;
  mocked?: boolean;
}

/** Distance à vol d'oiseau, en mètres. */
export function distanceMeters(a: {lat: number; lng: number}, b: {lat: number; lng: number}): number {
  const rad = (d: number) => (d * Math.PI) / 180;
  const h =
    Math.sin(rad(b.lat - a.lat) / 2) ** 2 +
    Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(rad(b.lng - a.lng) / 2) ** 2;
  return Math.round(2 * 6371000 * Math.asin(Math.min(1, Math.sqrt(h))));
}

export interface PunchCheck {
  position: Position | null;
  shop: {lat?: number; lng?: number; radius?: number};
  atMs: number;
  receivedMs: number;
  method: string;
  hasPhoto: boolean;
}

/**
 * Pointage impossible : la boutique est placée sur la carte et l'employé est hors du rayon,
 * sans position GPS, ou avec une position simulée. Null si le pointage peut être enregistré.
 */
export function punchRefusal(flags: string[]): string | null {
  if (flags.includes('mocked')) return 'Position simulée : désactivez toute application de fausse localisation.';
  if (flags.includes('noGps')) return 'Position GPS introuvable : activez la localisation et réessayez dans la boutique.';
  if (flags.includes('far')) return 'Vous êtes hors du périmètre de la boutique : pointez sur place.';
  return null;
}

/**
 * Pointage depuis le navigateur du téléphone personnel : sans tablette ni empreinte, il faut une boutique
 * placée sur la carte, une photo prise à l'instant et une position précise. Null si rien ne s'y oppose.
 */
export function browserPunchRefusal(c: {shop: {lat?: number; lng?: number}; position: Position | null; hasPhoto: boolean}): string | null {
  if (typeof c.shop.lat !== 'number' || typeof c.shop.lng !== 'number') {
    return 'Boutique pas encore placée sur la carte : le propriétaire doit la placer (Boutiques › Adresse et emplacement).';
  }
  if (!c.hasPhoto) return 'Photo obligatoire : autorisez la caméra et réessayez.';
  if (!c.position) return 'Position GPS introuvable : activez la localisation et réessayez dans la boutique.';
  if (!(typeof c.position.accuracy === 'number' && c.position.accuracy <= MAX_BROWSER_ACCURACY)) {
    return 'Position trop imprécise : sortez ou approchez-vous d’une fenêtre, puis réessayez.';
  }
  return null;
}

/** Ce que le gérant doit vérifier ; voir `punchRefusal` pour ce qui refuse le pointage. */
export function punchFlags(c: PunchCheck): {flags: string[]; distance: number | null} {
  const flags: string[] = [];
  let distance: number | null = null;
  if (typeof c.shop.lat === 'number' && typeof c.shop.lng === 'number') {
    if (!c.position) {
      flags.push('noGps');
    } else {
      distance = distanceMeters(c.position, {lat: c.shop.lat, lng: c.shop.lng});
      const margin = Math.min(Math.max(c.position.accuracy ?? 0, 0), MAX_ACCURACY_MARGIN);
      if (distance - margin > (c.shop.radius ?? DEFAULT_RADIUS)) flags.push('far');
    }
  }
  if (c.position?.mocked) flags.push('mocked');
  if (Math.abs(c.receivedMs - c.atMs) > CLOCK_GAP_MS) flags.push('clock');
  if ((c.method === 'tablet' || c.method === 'browser') && !c.hasPhoto) flags.push('noPhoto');
  return {flags, distance};
}

// ---------------------------------------------------------------------------
// Jours et horaires
// ---------------------------------------------------------------------------

export interface Schedule {
  open: string;
  close: string;
  /** Jours travaillés : 1 = lundi … 7 = dimanche. */
  days: number[];
  tolerance: number;
}

export const DEFAULT_SCHEDULE: Schedule = {open: '08:00', close: '17:00', days: [1, 2, 3, 4, 5, 6], tolerance: 15};

const shopClock = (ms: number): string => new Date(ms + SHOP_UTC_OFFSET_MINUTES * 60_000).toISOString();

/** Jour de la boutique : 2026-12-15. */
export const shopDay = (ms: number): string => shopClock(ms).slice(0, 10);

export const isDay = (day: unknown): day is string =>
  typeof day === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(day) && !Number.isNaN(Date.parse(`${day}T00:00:00Z`));

export const isTime = (time: unknown): time is string => typeof time === 'string' && /^([01]\d|2[0-3]):[0-5]\d$/.test(time);

/** Heure de la boutique (« 08:05 ») un jour donné, en millisecondes. */
export const shopTimeMs = (day: string, time: string): number =>
  Date.parse(`${day}T${time}:00Z`) - SHOP_UTC_OFFSET_MINUTES * 60_000;

/* eslint-disable-next-line @typescript-eslint/no-explicit-any */
export function scheduleFor(settings: any, shopId: string): Schedule {
  return {...DEFAULT_SCHEDULE, ...(settings?.default ?? {}), ...(settings?.shops?.[shopId] ?? {})};
}

/** Minutes après l'ouverture, ou 0 si la tolérance n'est pas dépassée ou si le jour n'est pas travaillé. */
export function lateMinutes(checkInMs: number, schedule: Schedule, closedDays: string[] = []): number {
  const day = shopDay(checkInMs);
  const weekday = new Date(`${day}T00:00:00Z`).getUTCDay() || 7;
  if (!schedule.days.includes(weekday) || closedDays.includes(day)) return 0;
  const late = Math.floor((checkInMs - shopTimeMs(day, schedule.open)) / 60_000);
  return late > schedule.tolerance ? late : 0;
}

/** Refuse un second pointage identique et un départ avant l'arrivée ; l'ordre de réception est libre. */
export function punchConflict(type: string, atMs: number, checkInMs: number | null, checkOutMs: number | null): string | null {
  if (type === 'in') {
    if (checkInMs !== null) return 'Arrivée déjà pointée ce jour.';
    if (checkOutMs !== null && atMs > checkOutMs) return 'Arrivée après le départ déjà pointé.';
  } else {
    if (checkOutMs !== null) return 'Départ déjà pointé ce jour.';
    if (checkInMs !== null && atMs < checkInMs) return 'Départ avant l’arrivée.';
  }
  return null;
}
