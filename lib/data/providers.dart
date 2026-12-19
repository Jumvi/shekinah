import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/attendance.dart';
import '../core/config.dart';
import '../core/period.dart';
import '../models/models.dart';
import 'punch_device.dart';
import 'repository.dart';

final repositoryProvider = Provider<Repository>((ref) => Repository(
      FirebaseFirestore.instance,
      FirebaseFunctions.instanceFor(region: functionsRegion),
    ));

// ---------------------------------------------------------------- mode test

/// Vrai en mode test : données fictives, en mémoire (voir app/app_root.dart).
final isDemoProvider = Provider<bool>((ref) => false);

/// Active ou quitte le mode test.
final setDemoModeProvider = Provider<void Function(bool on)>((ref) => (_) {});

// ---------------------------------------------------------------- session

/// Déconnexion ; en mode test, retour aux vraies données.
final signOutProvider = Provider<Future<void> Function()>((ref) => FirebaseAuth.instance.signOut);

final authStateProvider = StreamProvider<User?>((ref) => FirebaseAuth.instance.authStateChanges());

/// Profil de l'utilisateur connecté (null si déconnecté ou sans profil).
final currentProfileProvider = StreamProvider<UserProfile?>((ref) {
  final auth = ref.watch(authStateProvider);
  if (auth.isLoading) return const Stream.empty();
  final user = auth.valueOrNull;
  if (user == null) return Stream.value(null);
  return ref.watch(repositoryProvider).profile(user.uid);
});

/// À utiliser dans les écrans protégés : le routeur garantit qu'un profil existe.
/// Pendant la déconnexion, un profil vide évite une erreur avant la redirection.
final meProvider = Provider<UserProfile>((ref) {
  return ref.watch(currentProfileProvider).valueOrNull ??
      const UserProfile(id: '', name: '', email: '', phone: '', role: Role.seller, shopId: null, active: false, permissions: []);
});

// ---------------------------------------------------------------- référentiels

final shopsProvider = StreamProvider<List<Shop>>((ref) => ref.watch(repositoryProvider).shops());

final shopNamesProvider = Provider<Map<String, String>>((ref) {
  final shops = ref.watch(shopsProvider).valueOrNull ?? const [];
  return {for (final s in shops) s.id: s.name};
});

final settingsProvider = StreamProvider<AppSettings>((ref) => ref.watch(repositoryProvider).settings());

final usdToCdfProvider = Provider<double>(
    (ref) => ref.watch(settingsProvider).valueOrNull?.usdToCdf ?? defaultUsdToCdf);

final catalogProvider = StreamProvider<Catalog>((ref) => ref.watch(repositoryProvider).catalog());

final productsProvider = StreamProvider<List<Product>>((ref) => ref.watch(repositoryProvider).products());

final productProvider =
    StreamProvider.family<Product?, String>((ref, id) => ref.watch(repositoryProvider).product(id));

// ---------------------------------------------------------------- stock

/// Stock d'une boutique, ou de toutes si `shopId` est null.
final stockProvider =
    StreamProvider.family<List<StockLevel>, String?>((ref, shopId) => ref.watch(repositoryProvider).stock(shopId: shopId));

final stockForProductProvider = StreamProvider.family<List<StockLevel>, String>(
    (ref, productId) => ref.watch(repositoryProvider).stockForProduct(productId));

/// Derniers mouvements d'un produit, dans une boutique ou dans toutes (propriétaire seulement).
final movementsProvider = StreamProvider.family<List<Movement>, ({String productId, String? shopId})>(
    (ref, q) => ref.watch(repositoryProvider).movements(q.productId, shopId: q.shopId));

final stockAlertsProvider = StreamProvider<List<StockAlert>>((ref) => ref.watch(repositoryProvider).stockAlerts());

final openDemandedProvider =
    StreamProvider<List<DemandedProduct>>((ref) => ref.watch(repositoryProvider).openDemandedProducts());

/// Boutique lue par un gérant (la sienne, ouverte) ; null pour le propriétaire, qui voit tout.
final managedShopProvider = Provider<String?>((ref) {
  final me = ref.watch(meProvider);
  return me.role == Role.manager ? me.shopId ?? '' : null;
});

final supplierOrdersProvider = StreamProvider<List<SupplierOrder>>(
    (ref) => ref.watch(repositoryProvider).supplierOrders(shopId: ref.watch(managedShopProvider)));

final supplierOrderEstimatesProvider = StreamProvider<Map<String, OrderEstimate>>(
    (ref) => ref.watch(repositoryProvider).supplierOrderEstimates(shopId: ref.watch(managedShopProvider)));

final pendingOrdersForShopProvider = StreamProvider.family<List<SupplierOrder>, String>(
    (ref, shopId) => ref.watch(repositoryProvider).pendingOrdersFor(shopId));

final incomingTransfersProvider = StreamProvider.family<List<Transfer>, String>(
    (ref, shopId) => ref.watch(repositoryProvider).incomingTransfers(shopId));

final productPhotoProvider =
    FutureProvider.family<Uint8List?, String>((ref, id) => ref.watch(repositoryProvider).productPhoto(id));

// ---------------------------------------------------------------- pilotage

final periodProvider = StateProvider<Period>((ref) => Period.of(PeriodKind.month));

/// Boutique choisie dans le tableau de bord (null = toutes).
final dashboardShopProvider = StateProvider<String?>((ref) => null);

typedef ReportQuery = ({DateTime from, DateTime to, String? shopId});

final profitReportProvider = FutureProvider.autoDispose.family<ProfitReport, ReportQuery>(
    (ref, q) => ref.watch(repositoryProvider).profitReport(from: q.from, to: q.to, shopId: q.shopId));

final expensesProvider = StreamProvider.family<List<Expense>, Period>(
    (ref, p) => ref.watch(repositoryProvider).expenses(p.start, p.end, shopId: ref.watch(managedShopProvider)));

final pendingRequestsProvider = StreamProvider<List<AppRequest>>(
    (ref) => ref.watch(repositoryProvider).pendingRequests(shopId: ref.watch(managedShopProvider)));

final discountedSalesProvider = StreamProvider<List<Sale>>(
    (ref) => ref.watch(repositoryProvider).discountedSales(shopId: ref.watch(managedShopProvider)));

final stockCorrectionsProvider = StreamProvider<List<Movement>>(
    (ref) => ref.watch(repositoryProvider).stockCorrections(shopId: ref.watch(managedShopProvider)));

final recentDebtPaymentsProvider = StreamProvider<List<DebtPayment>>(
    (ref) => ref.watch(repositoryProvider).recentDebtPayments(shopId: ref.watch(managedShopProvider)));

/// Réductions, corrections et remboursements que le propriétaire n'a pas encore vus.
final newNoticesProvider = Provider<int>((ref) {
  final seen = ref.watch(meProvider.select((me) => me.noticesSeenAt));
  bool isNew(DateTime? d) => d != null && (seen == null || d.isAfter(seen));
  final sales = ref.watch(discountedSalesProvider).valueOrNull ?? const <Sale>[];
  final corrections = ref.watch(stockCorrectionsProvider).valueOrNull ?? const <Movement>[];
  final payments = ref.watch(recentDebtPaymentsProvider).valueOrNull ?? const <DebtPayment>[];
  return sales.where((s) => isNew(s.createdAt)).length +
      corrections.where((m) => isNew(m.createdAt)).length +
      payments.where((p) => isNew(p.createdAt)).length;
});

// ---------------------------------------------------------------- dettes clients

/// Dettes ouvertes : celles de sa boutique pour l'équipe, toutes pour le propriétaire.
final openDebtsProvider = StreamProvider<List<Sale>>((ref) {
  final me = ref.watch(meProvider);
  return ref.watch(repositoryProvider).openDebts(me.isOwner ? null : me.shopId ?? '');
});

/// Boutique des listes de dettes : toutes pour le propriétaire, la sienne pour l'équipe.
String? _debtShop(Ref ref) {
  final me = ref.watch(meProvider);
  return me.isOwner ? null : me.shopId ?? '';
}

/// Historique : dettes accordées pendant la période, soldées ou non.
final debtHistoryProvider = StreamProvider.autoDispose.family<List<Sale>, Period>(
    (ref, p) => ref.watch(repositoryProvider).debtSales(p.start, p.end, shopId: _debtShop(ref)));

/// Historique : versements reçus pendant la période.
final debtPaymentsInProvider = StreamProvider.autoDispose.family<List<DebtPayment>, Period>(
    (ref, p) => ref.watch(repositoryProvider).debtPaymentsBetween(p.start, p.end, shopId: _debtShop(ref)));

final saleProvider = StreamProvider.autoDispose.family<Sale?, String>((ref, id) => ref.watch(repositoryProvider).sale(id));

final debtPaymentsProvider = StreamProvider.autoDispose.family<List<DebtPayment>, ({String shopId, String saleId})>(
    (ref, q) => ref.watch(repositoryProvider).debtPayments(q.shopId, q.saleId));

final myDebtPaymentsTodayProvider = StreamProvider<List<DebtPayment>>((ref) {
  final me = ref.watch(meProvider);
  return ref.watch(repositoryProvider).myDebtPaymentsSince(me.shopId ?? '', me.id, startOfToday());
});

final myRequestsProvider = StreamProvider<List<AppRequest>>((ref) {
  final me = ref.watch(meProvider);
  return ref.watch(repositoryProvider).myRequests(me.id);
});

final usersProvider = StreamProvider<List<UserProfile>>(
    (ref) => ref.watch(repositoryProvider).users(shopId: ref.watch(managedShopProvider)));

/// Un gérant qui prépare des commandes lit toutes les charges (bénéfice prévu) ; sinon celles de sa boutique.
final fixedChargesProvider = StreamProvider<List<FixedCharge>>((ref) {
  final me = ref.watch(meProvider);
  final shop = ref.watch(managedShopProvider);
  return ref.watch(repositoryProvider).fixedCharges(shopId: me.can(ManagerPermission.orders) ? null : shop);
});

// ---------------------------------------------------------------- caisse du jour

final mySalesTodayProvider = StreamProvider<List<Sale>>((ref) {
  final me = ref.watch(meProvider);
  return ref.watch(repositoryProvider).mySalesSince(me.shopId ?? '', me.id, startOfToday());
});

final myExpensesTodayProvider = StreamProvider<List<Expense>>((ref) {
  final me = ref.watch(meProvider);
  return ref.watch(repositoryProvider).myExpensesSince(me.id, startOfToday());
});

// ---------------------------------------------------------------- présences

/// Position, empreinte et clés gardées sur l'appareil ; simulées en mode test.
final punchDeviceProvider = Provider<PunchDevice>((ref) => PunchDevice());

final attendanceSettingsProvider =
    StreamProvider<AttendanceSettings>((ref) => ref.watch(repositoryProvider).attendanceSettings());

/// Jours (clés 2026-12-15) : début inclus, fin exclue.
typedef AttendanceQuery = ({String from, String to, String? uid, String? shopId});

final attendanceProvider = StreamProvider.autoDispose.family<List<Attendance>, AttendanceQuery>(
    (ref, q) => ref.watch(repositoryProvider).attendance(q.from, q.to, uid: q.uid, shopId: q.shopId));

AttendanceQuery attendanceQuery(Period p, {String? uid, String? shopId}) =>
    (from: dayKey(p.start), to: dayKey(p.end), uid: uid, shopId: shopId);

/// Équipe visible : tous les comptes pour le propriétaire, sa boutique pour un gérant.
final teamProvider = StreamProvider.autoDispose<List<UserProfile>>((ref) {
  final me = ref.watch(meProvider);
  final repository = ref.watch(repositoryProvider);
  return (me.isOwner ? repository.users() : repository.shopUsers(me.shopId ?? ''))
      .map((list) => list.where((u) => u.isStaff).toList());
});

/// Refus des 7 derniers jours.
final rejectedPunchesProvider = StreamProvider.autoDispose<List<RejectedPunch>>((ref) {
  final me = ref.watch(meProvider);
  return ref.watch(repositoryProvider).rejectedPunches(
        startOfToday().subtract(const Duration(days: 7)),
        shopId: me.isOwner ? null : me.shopId,
      );
});

final tabletsProvider = StreamProvider.autoDispose<List<AttendanceTablet>>(
    (ref) => ref.watch(repositoryProvider).tablets(shopId: ref.watch(managedShopProvider)));

/// Enregistrement de cet appareil comme tablette de pointage, s'il existe.
final thisTabletProvider = FutureProvider<TabletRegistration?>((ref) => ref.watch(punchDeviceProvider).tablet());

/// Vrai si ce téléphone porte la clé de pointage du compte connecté.
final phoneReadyProvider = FutureProvider<bool>((ref) async {
  final me = ref.watch(meProvider);
  return me.phoneLinked && await ref.watch(punchDeviceProvider).phoneKey(me.id) != null;
});

final punchPhotoProvider =
    FutureProvider.autoDispose.family<Uint8List?, String>((ref, id) => ref.watch(repositoryProvider).punchPhoto(id));

final userPhotoProvider =
    StreamProvider.autoDispose.family<Uint8List?, String>((ref, uid) => ref.watch(repositoryProvider).userPhoto(uid));

// ---------------------------------------------------------------- caisse du vendeur

/// Jour de la boutique, relu chaque minute : à minuit, la caisse de la veille laisse place à celle du jour.
final shopDayProvider = StreamProvider<String>((ref) async* {
  yield shopDay(DateTime.now());
  yield* Stream.periodic(const Duration(minutes: 1), (_) => shopDay(DateTime.now())).distinct();
});

String _today(Ref ref) => ref.watch(shopDayProvider).valueOrNull ?? shopDay(DateTime.now());

/// Caisse du vendeur connecté pour le jour de la boutique (null tant qu'elle n'est pas ouverte).
final myCashSessionProvider = StreamProvider<CashSession?>((ref) {
  final me = ref.watch(meProvider);
  return ref.watch(repositoryProvider).cashSession(me.id, _today(ref));
});

/// Présence du jour du compte connecté : l'arrivée acceptée ouvre le droit d'ouvrir la caisse.
final myAttendanceTodayProvider = StreamProvider<Attendance?>((ref) {
  final me = ref.watch(meProvider);
  final today = _today(ref);
  final tomorrow = dayKey(DateTime.parse(today).add(const Duration(days: 1)));
  return ref
      .watch(repositoryProvider)
      .attendance(today, tomorrow, uid: me.id)
      .map((list) => list.where((a) => a.day == today).firstOrNull);
});

/// Caisses d'un jour : toutes pour le propriétaire, celles de sa boutique pour un gérant.
final cashSessionsOnProvider = StreamProvider.autoDispose.family<List<CashSession>, String>(
    (ref, day) => ref.watch(repositoryProvider).cashSessionsOn(day, shopId: ref.watch(managedShopProvider)));
