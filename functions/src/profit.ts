/**
 * Calcul du bénéfice réel.
 *
 * Les dépenses de la période sont réparties sur les pièces vendues et sur le stock
 * restant, au prorata de leur valeur d'achat. La part des pièces vendues est déduite
 * du bénéfice ; la part du stock sera comptée quand ces pièces seront vendues.
 */

export interface ShopFigures {
  shopId: string;
  shopName: string;
  /** Chiffre d'affaires de la période (ventes moins retours). */
  revenue: number;
  /** Coût d'achat des pièces vendues (coût moyen au moment de la vente). */
  cogs: number;
  /** Nombre de pièces vendues (net des retours). */
  pieces: number;
}

export interface ProfitInput {
  shops: ShopFigures[];
  /** Total des dépenses de la période (caisse, propriétaire, charges fixes). */
  expenses: number;
  /** Valeur d'achat du stock restant à la fin de la période. */
  stockValue: number;
}

export interface ShopProfit extends ShopFigures {
  allocatedExpenses: number;
  realProfit: number;
}

export interface ProfitReport {
  revenue: number;
  pieces: number;
  cogs: number;
  expenses: number;
  stockValue: number;
  /** Part des dépenses portée par les pièces vendues (entre 0 et 1). */
  soldShare: number;
  allocatedExpenses: number;
  expensesLeftOnStock: number;
  realProfit: number;
  /** Ventes − achats vendus − toutes les dépenses de la période. */
  simpleResult: number;
  byShop: ShopProfit[];
}

export const round2 = (n: number): number => Math.round((n + Number.EPSILON) * 100) / 100;

export function computeProfit(input: ProfitInput): ProfitReport {
  const revenue = round2(input.shops.reduce((s, x) => s + x.revenue, 0));
  const cogs = round2(input.shops.reduce((s, x) => s + x.cogs, 0));
  const pieces = input.shops.reduce((s, x) => s + x.pieces, 0);
  const expenses = round2(input.expenses);
  const stockValue = round2(Math.max(input.stockValue, 0));

  const base = cogs + stockValue;
  // Sans achats ni stock, toutes les dépenses pèsent sur la période.
  const soldShare = base > 0 ? cogs / base : expenses > 0 ? 1 : 0;
  const allocatedExpenses = round2(expenses * soldShare);

  // Répartition entre boutiques au prorata du coût d'achat vendu, en reportant
  // l'écart d'arrondi sur la dernière boutique pour que la somme soit exacte.
  const byShop: ShopProfit[] = [];
  let allocatedSoFar = 0;
  input.shops.forEach((s, i) => {
    const isLast = i === input.shops.length - 1;
    const share = cogs > 0 ? s.cogs / cogs : input.shops.length > 0 ? 1 / input.shops.length : 0;
    const alloc = isLast ? round2(allocatedExpenses - allocatedSoFar) : round2(allocatedExpenses * share);
    allocatedSoFar = round2(allocatedSoFar + alloc);
    byShop.push({...s, allocatedExpenses: alloc, realProfit: round2(s.revenue - s.cogs - alloc)});
  });

  return {
    revenue,
    pieces,
    cogs,
    expenses,
    stockValue,
    soldShare: Math.round(soldShare * 10000) / 10000,
    allocatedExpenses,
    expensesLeftOnStock: round2(expenses - allocatedExpenses),
    realProfit: round2(revenue - cogs - allocatedExpenses),
    simpleResult: round2(revenue - cogs - expenses),
    byShop,
  };
}
