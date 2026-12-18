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
