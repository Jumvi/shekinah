/** Région des Cloud Functions : doit correspondre à FUNCTIONS_REGION dans lib/core/config.dart. */
export const REGION = 'europe-west1';

/** Fuseau horaire des boutiques (Kolwezi, Kasaï). */
export const TIME_ZONE = 'Africa/Lubumbashi';

/** Fenêtre d'observation des ventes pour les alertes de rupture, en jours. */
export const ALERT_WINDOW_DAYS = 28;

/** Une alerte est levée quand le stock couvre moins de ce nombre de jours de vente. */
export const ALERT_MIN_DAYS = 7;

export const ROLES = ['admin', 'owner', 'manager', 'storekeeper', 'seller'] as const;

/** Rôles qu'un compte admin peut endosser pour voir et agir dans l'application. */
export const VIEW_ROLES = ['admin', 'owner', 'manager', 'storekeeper', 'seller'] as const;
export type Role = (typeof ROLES)[number];

/** Fonctions que le propriétaire peut ouvrir au gérant. */
export const MANAGER_PERMISSIONS = [
  'dashboard', 'viewCosts', 'approveRequests', 'debts', 'notices', 'shopExpenses', 'charges', 'orders',
  'createProduct', 'setPrice', 'team', 'attendance', 'shopSettings', 'exchangeRate',
] as const;
export type ManagerPermission = (typeof MANAGER_PERMISSIONS)[number];
