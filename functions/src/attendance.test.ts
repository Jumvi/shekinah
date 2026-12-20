import {test} from 'node:test';
import assert from 'node:assert/strict';
import * as a from './attendance';

const at = (day: string, time: string) => a.shopTimeMs(day, time);

test('codes : vérification et codes trop simples', () => {
  const stored = a.hashCode('482913');
  assert.equal(a.codeMatches('482913', stored), true);
  assert.equal(a.codeMatches('482914', stored), false);
  assert.equal(a.codeMatches(undefined, stored), false);
  assert.equal(a.codeMatches('482913', null), false);
  assert.match(a.newActivationCode(), /^\d{6}$/);
  assert.equal(a.isPunchCode('4829'), true);
  for (const bad of ['1234', '7777', '12', 'abcd', 4829]) assert.equal(a.isPunchCode(bad), false);
});

test('QR : lecture, signature et fraîcheur', () => {
  const secret = 'a'.repeat(64);
  const now = Date.UTC(2026, 11, 15, 6, 0, 10);
  const step = Math.floor(now / 30000);
  const qr = `GB1.tab1.${step}.${a.sign(secret, a.qrMessage('tab1', step))}`;
  const parsed = a.parseQr(qr)!;
  assert.equal(parsed.tabletId, 'tab1');
  assert.equal(a.signatureMatches(secret, a.qrMessage('tab1', step), parsed.signature), true);
  assert.equal(a.signatureMatches(secret, a.qrMessage('tab1', step + 1), parsed.signature), false);
  assert.equal(a.signatureMatches('', 'x', a.sign('', 'x')), false);
  assert.equal(a.parseQr('https://exemple.com'), null);

  assert.equal(a.qrIsFresh(step, now, now), true);
  // Téléphone déréglé mais reçu tout de suite ; puis pointage hors ligne reçu le soir.
  assert.equal(a.qrIsFresh(step, now - 3600_000, now), true);
  assert.equal(a.qrIsFresh(step, now, now + 8 * 3600_000), true);
  // Photo d'un QR réutilisée dix minutes plus tard.
  assert.equal(a.qrIsFresh(step, now + 600_000, now + 600_000), false);
});

// Vérifiée aussi dans test/attendance_test.dart : les deux langages doivent signer pareil.
test('signature identique à celle de l’application', () => {
  assert.equal(a.sign('secret', a.qrMessage('tab1', 59000000)), 'b7ba72e35aa2603b066bf20ba908ca7d');
});

test('position : rayon, précision, GPS absent ou simulé', () => {
  const shop = {lat: -10.7167, lng: 25.4667, radius: 100};
  const base = {shop, atMs: 0, receivedMs: 0, method: 'phone', hasPhoto: false};
  assert.deepEqual(a.punchFlags({...base, position: {lat: -10.7167, lng: 25.4667}}), {flags: [], distance: 0});
  const far = a.punchFlags({...base, position: {lat: -10.7267, lng: 25.4667, accuracy: 20}});
  assert.deepEqual(far.flags, ['far']);
  assert.ok(Math.abs(far.distance! - 1112) < 3);
  // 133 m avec une précision de 50 m : peut être sur place.
  assert.deepEqual(a.punchFlags({...base, position: {lat: -10.7179, lng: 25.4667, accuracy: 50}}).flags, []);
  assert.deepEqual(a.punchFlags({...base, position: null}).flags, ['noGps']);
  assert.deepEqual(a.punchFlags({...base, position: {lat: -10.7167, lng: 25.4667, mocked: true}}).flags, ['mocked']);
  // Boutique sans emplacement : rien à comparer.
  assert.deepEqual(a.punchFlags({...base, shop: {}, position: null}), {flags: [], distance: null});
});

test('refus : hors périmètre, sans GPS ou position simulée ; le reste est seulement signalé', () => {
  assert.equal(a.punchRefusal([]), null);
  assert.equal(a.punchRefusal(['clock', 'noPhoto']), null);
  assert.match(a.punchRefusal(['far'])!, /hors du périmètre/);
  assert.match(a.punchRefusal(['noGps'])!, /GPS/);
  assert.match(a.punchRefusal(['far', 'mocked'])!, /simulée/);
});

test('heure à vérifier et photo manquante', () => {
  const base = {shop: {}, position: null, atMs: 0, method: 'tablet'};
  assert.deepEqual(a.punchFlags({...base, receivedMs: 600_000, hasPhoto: true}).flags, []);
  assert.deepEqual(a.punchFlags({...base, receivedMs: 600_001, hasPhoto: false}).flags, ['clock', 'noPhoto']);
});

test('son propre appareil : accepté puis vérifié, le doute est signalé', () => {
  const shop = {lat: -10.7167, lng: 25.4667, radius: 100};
  const base = {shop, atMs: 0, receivedMs: 0, method: 'browser', hasPhoto: true};
  const flags = (position: {lat: number; lng: number; accuracy?: number; mocked?: boolean} | null, more = {}) =>
    a.punchFlags({...base, position, ...more}).flags;
  assert.deepEqual(flags({lat: shop.lat, lng: shop.lng, accuracy: 30}), []);
  assert.deepEqual(flags({lat: shop.lat, lng: shop.lng, accuracy: 150}), []);
  assert.deepEqual(flags({lat: shop.lat, lng: shop.lng, accuracy: 151}), ['imprecise']);
  assert.deepEqual(flags({lat: shop.lat, lng: shop.lng}), ['imprecise']);
  assert.deepEqual(flags(null), ['noGps']);
  // Ordinateur : position à 3 km près, à 1 km de la boutique.
  assert.deepEqual(flags({lat: -10.7267, lng: 25.4667, accuracy: 3000}), ['far', 'imprecise']);
  // Boutique pas encore placée, sans photo : signalé, pas refusé.
  assert.deepEqual(flags(null, {shop: {}, hasPhoto: false}), ['noGps', 'noPhoto']);
  for (const f of [['noGps'], ['far', 'imprecise'], ['noPhoto'], ['clock']]) assert.equal(a.punchRefusal(f, 'browser'), null);
  assert.match(a.punchRefusal(['mocked'], 'browser')!, /simulée/);
  // Tablette et téléphone lié : inchangés.
  assert.match(a.punchRefusal(['far'], 'tablet')!, /périmètre/);
});

test('jour de la boutique autour de minuit', () => {
  assert.equal(a.shopDay(Date.UTC(2026, 11, 15, 21, 59)), '2026-12-15');
  assert.equal(a.shopDay(Date.UTC(2026, 11, 15, 22, 0)), '2026-12-16');
  assert.equal(new Date(at('2026-12-15', '08:00')).toISOString(), '2026-12-15T06:00:00.000Z');
});

test('retard : tolérance, jour de repos, jour fermé, horaire de la boutique', () => {
  const s = a.DEFAULT_SCHEDULE;
  assert.equal(a.lateMinutes(at('2026-12-15', '07:50'), s), 0);
  assert.equal(a.lateMinutes(at('2026-12-15', '08:15'), s), 0);
  assert.equal(a.lateMinutes(at('2026-12-15', '08:16'), s), 16);
  assert.equal(a.lateMinutes(at('2026-12-20', '10:00'), s), 0); // dimanche
  assert.equal(a.lateMinutes(at('2026-12-25', '10:00'), s, ['2026-12-25']), 0);
  const own = a.scheduleFor({default: {tolerance: 5}, shops: {k: {open: '09:00'}}}, 'k');
  assert.deepEqual(own, {...s, tolerance: 5, open: '09:00'});
  assert.equal(a.lateMinutes(at('2026-12-15', '09:06'), own), 6);
});

test('doublons et départ reçu avant l’arrivée', () => {
  const eight = at('2026-12-15', '08:00'), five = at('2026-12-15', '17:00');
  assert.equal(a.punchConflict('in', eight, null, null), null);
  assert.equal(a.punchConflict('out', five, null, null), null);
  assert.equal(a.punchConflict('in', eight, null, five), null);
  assert.ok(a.punchConflict('in', eight, eight, null));
  assert.ok(a.punchConflict('out', five, eight, five));
  assert.ok(a.punchConflict('out', eight, five, null));
});
