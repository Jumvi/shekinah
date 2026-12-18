import {test} from 'node:test';
import assert from 'node:assert/strict';
import {orderReception} from './orders';

test('commande : une seule boutique, reçue à la première entrée', () => {
  assert.deepEqual(orderReception({status: 'sent', destShopId: 'a'}, 'a'), {receivedShopIds: ['a'], status: 'received'});
});

test('commande répartie : reçue quand toutes les boutiques ont réceptionné', () => {
  const o = {status: 'sent', destShopIds: ['a', 'b', 'c']};
  const first = orderReception(o, 'b');
  assert.deepEqual(first, {receivedShopIds: ['b'], status: 'sent'});
  const second = orderReception({...o, ...first}, 'a');
  assert.equal(second.status, 'sent');
  const third = orderReception({...o, ...second}, 'c');
  assert.equal(third.status, 'received');
  // Une deuxième entrée de la même boutique ne change rien.
  assert.deepEqual(orderReception({...o, ...first}, 'b'), first);
});
