/**
 * Remboursement d'une dette client, versement par versement.
 *
 * Le vendeur enregistre un versement ; le serveur le refuse s'il dépasse ce qui reste
 * à payer ou si la dette est déjà soldée, sinon il l'ajoute à ce qui a été payé.
 */

export interface DebtState {
  amount: number;
  paid: number;
  /** open · paid */
  status: string;
}

export type DebtPaymentResult =
  | {ok: true; paid: number; remaining: number; settled: boolean}
  | {ok: false; reason: string};

const cents = (n: number) => Math.round(n * 100) / 100;

export function applyDebtPayment(debt: DebtState | null | undefined, amount: number): DebtPaymentResult {
  if (!debt || debt.status !== 'open') return {ok: false, reason: 'Cette dette n’est plus ouverte.'};
  const value = cents(Number(amount));
  if (!Number.isFinite(value) || value <= 0) return {ok: false, reason: 'Montant invalide.'};
  const remaining = cents(Number(debt.amount) - Number(debt.paid ?? 0));
  if (value > remaining + 0.001) return {ok: false, reason: `Le client ne doit plus que ${remaining} $.`};
  const paid = cents(Number(debt.paid ?? 0) + value);
  const left = cents(Number(debt.amount) - paid);
  return {ok: true, paid, remaining: left, settled: left <= 0};
}

/** Vente à crédit telle que lue dans `sales` (champs utiles au bilan des dettes). */
export interface DebtSaleRow {
  shopId: string;
  status: string;
  paymentMode: string;
  debt?: {amount?: number; paid?: number; status?: string} | null;
}

/** Versement tel que lu dans `debtPayments`. */
export interface DebtPaymentRow {
  shopId: string;
  amount: number;
  status?: string;
}

/** Bilan des dettes d'une période, pour le tableau de bord. */
export interface DebtSummary {
  /** Dettes accordées pendant la période (ventes à crédit confirmées). */
  granted: number;
  grantedCount: number;
  /** Ce qui a déjà été payé sur ces dettes-là, à ce jour. */
  grantedPaid: number;
  /** Ce qui reste à payer sur ces dettes-là. */
  unpaid: number;
  /** Dettes de la période entièrement payées. */
  settledCount: number;
  /** Versements reçus pendant la période, quelle que soit la date de la dette. */
  repaid: number;
  repaidCount: number;
  /** Tout ce que les clients doivent encore aujourd'hui, toutes dates confondues. */
  outstanding: number;
  outstandingCount: number;
}

/**
 * `sales` : ventes créées pendant la période ; `payments` : versements reçus pendant la période ;
 * `open` : dettes encore ouvertes, toutes dates. Une dette en attente d'accord ou refusée ne compte pas.
 */
export function summarizeDebts(args: {
  sales: DebtSaleRow[];
  payments: DebtPaymentRow[];
  open: DebtSaleRow[];
  shopId?: string | null;
}): DebtSummary {
  const mine = (shop: string) => !args.shopId || shop === args.shopId;
  const confirmed = (s: DebtSaleRow) => s.paymentMode === 'debt' && s.status === 'completed' && !!s.debt && mine(s.shopId);
  const r: DebtSummary = {
    granted: 0, grantedCount: 0, grantedPaid: 0, unpaid: 0, settledCount: 0,
    repaid: 0, repaidCount: 0, outstanding: 0, outstandingCount: 0,
  };
  for (const s of args.sales.filter(confirmed)) {
    const amount = Number(s.debt!.amount ?? 0);
    const paid = Math.min(Number(s.debt!.paid ?? 0), amount);
    r.granted += amount;
    r.grantedCount++;
    r.grantedPaid += paid;
    r.unpaid += amount - paid;
    if (s.debt!.status === 'paid') r.settledCount++;
  }
  for (const p of args.payments) {
    if (p.status !== 'applied' || !mine(p.shopId)) continue;
    r.repaid += Number(p.amount ?? 0);
    r.repaidCount++;
  }
  for (const s of args.open.filter(confirmed)) {
    if (s.debt!.status !== 'open') continue;
    r.outstanding += Math.max(Number(s.debt!.amount ?? 0) - Number(s.debt!.paid ?? 0), 0);
    r.outstandingCount++;
  }
  for (const k of ['granted', 'grantedPaid', 'unpaid', 'repaid', 'outstanding'] as const) r[k] = cents(r[k]);
  return r;
}
