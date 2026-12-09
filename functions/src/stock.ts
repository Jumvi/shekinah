/** Fonctions pures de calcul du stock, testées sans Firebase. */

export interface StockLine {
  productId: string;
  /** Variation de quantité : positive pour une entrée, négative pour une sortie. */
  qty: number;
  /** Coût d'achat unitaire, pour les entrées uniquement. */
  unitCost?: number;
}

export interface AggregatedLine {
  qty: number;
  unitCost?: number;
}

/** Regroupe les lignes d'un même produit et calcule le coût moyen des entrées. */
export function aggregateLines(lines: StockLine[]): Map<string, AggregatedLine> {
  const out = new Map<string, {qty: number; costQty: number; costSum: number}>();
  for (const l of lines) {
    if (!l.productId || !Number.isFinite(l.qty) || l.qty === 0) continue;
    const cur = out.get(l.productId) ?? {qty: 0, costQty: 0, costSum: 0};
    cur.qty += l.qty;
    if (l.unitCost !== undefined && l.qty > 0) {
      cur.costQty += l.qty;
      cur.costSum += l.qty * l.unitCost;
    }
    out.set(l.productId, cur);
  }
  const result = new Map<string, AggregatedLine>();
  for (const [id, v] of out) {
    if (v.qty === 0) continue;
    result.set(id, {qty: v.qty, unitCost: v.costQty > 0 ? v.costSum / v.costQty : undefined});
  }
  return result;
}

/** Coût moyen pondéré (CMP) après une entrée de stock. */
export function newAverageCost(currentQty: number, currentAvg: number, inQty: number, inCost: number): number {
  if (inQty <= 0) return currentAvg;
  const base = Math.max(currentQty, 0);
  const total = base + inQty;
  if (total <= 0) return inCost;
  return Math.round(((base * currentAvg + inQty * inCost) / total) * 10000) / 10000;
}

export type AlertLevel = 'out' | 'low';

/**
 * Niveau d'alerte d'un stock selon le rythme des ventes.
 * Rupture si la quantité est nulle ; alerte si le stock couvre moins de `minDays` jours.
 */
export function stockAlert(
  qty: number,
  soldInWindow: number,
  windowDays = 28,
  minDays = 7,
): {level: AlertLevel; daysLeft: number | null; avgDaily: number} | null {
  const avgDaily = windowDays > 0 ? Math.max(soldInWindow, 0) / windowDays : 0;
  if (qty <= 0) return {level: 'out', daysLeft: 0, avgDaily};
  if (avgDaily <= 0) return null;
  const daysLeft = qty / avgDaily;
  if (daysLeft < minDays) return {level: 'low', daysLeft: Math.round(daysLeft * 10) / 10, avgDaily};
  return null;
}
