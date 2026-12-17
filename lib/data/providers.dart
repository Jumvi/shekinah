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

final supplierOrdersProvider =
    StreamProvider<List<SupplierOrder>>((ref) => ref.watch(repositoryProvider).supplierOrders());

final supplierOrderEstimatesProvider =
    StreamProvider<Map<String, OrderEstimate>>((ref) => ref.watch(repositoryProvider).supplierOrderEstimates());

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
    (ref, p) => ref.watch(repositoryProvider).expenses(p.start, p.end));

final pendingRequestsProvider =
    StreamProvider<List<AppRequest>>((ref) => ref.watch(repositoryProvider).pendingRequests());

final discountedSalesProvider = StreamProvider<List<Sale>>((ref) => ref.watch(repositoryProvider).discountedSales());

final stockCorrectionsProvider =
    StreamProvider<List<Movement>>((ref) => ref.watch(repositoryProvider).stockCorrections());

/// Réductions et corrections que le propriétaire n'a pas encore vues.
final newNoticesProvider = Provider<int>((ref) {
  final seen = ref.watch(meProvider.select((me) => me.noticesSeenAt));
  bool isNew(DateTime? d) => d != null && (seen == null || d.isAfter(seen));
  final sales = ref.watch(discountedSalesProvider).valueOrNull ?? const <Sale>[];
  final corrections = ref.watch(stockCorrectionsProvider).valueOrNull ?? const <Movement>[];
  return sales.where((s) => isNew(s.createdAt)).length + corrections.where((m) => isNew(m.createdAt)).length;
});

final myRequestsProvider = StreamProvider<List<AppRequest>>((ref) {
  final me = ref.watch(meProvider);
  return ref.watch(repositoryProvider).myRequests(me.id);
});

final usersProvider = StreamProvider<List<UserProfile>>((ref) => ref.watch(repositoryProvider).users());

final fixedChargesProvider = StreamProvider<List<FixedCharge>>((ref) => ref.watch(repositoryProvider).fixedCharges());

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

final tabletsProvider = StreamProvider.autoDispose<List<AttendanceTablet>>((ref) => ref.watch(repositoryProvider).tablets());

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
