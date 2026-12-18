/**
 * Réception d'une commande fournisseur, éventuellement répartie entre plusieurs boutiques.
 */

export interface OrderData {
  status?: string;
  destShopId?: string;
  destShopIds?: string[];
  receivedShopIds?: string[];
}

/** Boutiques qui reçoivent une partie de la commande ; une seule pour les commandes d'avant la répartition. */
export function orderShops(o: OrderData): string[] {
  if (o.destShopIds?.length) return o.destShopIds;
  return o.destShopId ? [o.destShopId] : [];
}

/** Ce qui change sur la commande quand `shopId` a fait son entrée de stock. */
export function orderReception(o: OrderData, shopId: string): {receivedShopIds: string[]; status: string} {
  const received = [...new Set([...(o.receivedShopIds ?? []), shopId])];
  const shops = orderShops(o);
  const done = shops.length === 0 || shops.every((s) => received.includes(s));
  return {receivedShopIds: received, status: done ? 'received' : (o.status ?? 'sent')};
}
