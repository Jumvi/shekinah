import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/providers.dart';
import '../features/admin/admin_screens.dart';
import '../features/attendance/attendance_settings_screen.dart';
import '../features/attendance/my_attendance_screen.dart';
import '../features/attendance/tablet_screen.dart';
import '../features/attendance/team_screen.dart';
import '../features/auth/activate_screen.dart';
import '../features/auth/login_screen.dart';
import '../features/common/expense_screens.dart';
import '../features/owner/admin_screens.dart';
import '../features/owner/dashboard_screen.dart';
import '../features/owner/notices_screen.dart';
import '../features/owner/requests_screen.dart';
import '../features/owner/order_screens.dart';
import '../features/owner/shops_screen.dart';
import '../features/owner/starter_catalog_screen.dart';
import '../features/owner/stock_screens.dart';
import '../features/profile/profile_screen.dart';
import '../features/owner/cash_sessions_screen.dart';
import '../features/seller/cash_gate.dart';
import '../features/seller/debt_screens.dart';
import '../features/seller/pos_screens.dart';
import '../features/seller/seller_screens.dart';
import '../features/shell/adaptive_shell.dart';
import '../features/stock/stock_screens.dart';
import '../models/models.dart';
import '../core/widgets.dart';

String homeFor(Role role) => switch (role) {
      Role.admin => '/admin',
      Role.owner => '/owner',
      Role.seller => '/seller',
      Role.manager || Role.storekeeper => '/stock',
    };

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _RouterRefresh(ref);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) {
      final profile = ref.read(currentProfileProvider);
      final loc = state.matchedLocation;
      if (profile.isLoading && !profile.hasValue) {
        // Le lien de première connexion garde son e-mail pendant le chargement.
        return loc == '/splash' || loc == '/activate' ? null : '/splash';
      }
      final me = profile.valueOrNull;
      if (me == null || !me.active) return loc == '/login' || loc == '/activate' ? null : '/login';
      final home = homeFor(me.role);
      // Après la première connexion, le profil se complète avant tout le reste.
      if (me.isStaff && !me.profileDone) return loc == '$home/profile' ? null : '$home/profile';
      // Chaque rôle reste dans son espace : un vendeur ne peut pas ouvrir /owner.
      if (loc == '/login' || loc == '/splash' || !(loc == home || loc.startsWith('$home/'))) return home;
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      GoRoute(path: '/activate', builder: (_, s) => ActivateScreen(email: s.uri.queryParameters['email'] ?? '')),
      ShellRoute(
        builder: (context, state, child) => AdaptiveShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/admin', builder: (_, __) => const AdminHomeScreen(), routes: [
            GoRoute(path: 'users', builder: (_, __) => const AdminUsersScreen()),
            GoRoute(path: 'users/new', builder: (_, __) => const UserFormScreen()),
            GoRoute(path: 'shops', builder: (_, __) => const ShopsScreen()),
            GoRoute(path: 'access', builder: (_, __) => const AdminAccessScreen()),
            GoRoute(path: 'starter-catalog', builder: (_, __) => const StarterCatalogScreen()),
          ]),
          GoRoute(path: '/owner', builder: (_, __) => const DashboardScreen(), routes: [
            GoRoute(path: 'profit', builder: (_, __) => const ProfitDetailScreen()),
            GoRoute(path: 'expenses', builder: (_, __) => const ExpensesScreen()),
            GoRoute(path: 'expenses/new', builder: (_, __) => const AddExpenseScreen()),
            GoRoute(path: 'stock', builder: (_, __) => const OwnerStockScreen()),
            GoRoute(path: 'stock/new', builder: (_, __) => const ProductFormScreen()),
            GoRoute(path: 'stock/starter', builder: (_, __) => const StarterCatalogScreen()),
            GoRoute(path: 'stock/alerts', builder: (_, __) => const StockAlertsScreen()),
            GoRoute(path: 'stock/order', builder: (_, __) => const SupplierOrderScreen()),
            GoRoute(
              path: 'stock/product/:id',
              builder: (_, s) => ProductDetailScreen(productId: s.pathParameters['id']!),
            ),
            GoRoute(path: 'requests', builder: (_, __) => const RequestsScreen()),
            GoRoute(path: 'notices', builder: (_, __) => const NoticesScreen()),
            GoRoute(path: 'debts', builder: (_, __) => const DebtsScreen(basePath: '/owner')),
            GoRoute(path: 'debts/:id', builder: (_, s) => DebtDetailScreen(saleId: s.pathParameters['id']!)),
            GoRoute(path: 'more', builder: (_, __) => const MoreScreen()),
            GoRoute(path: 'users', builder: (_, __) => const UsersScreen()),
            GoRoute(path: 'users/new', builder: (_, __) => const UserFormScreen()),
            GoRoute(path: 'shops', builder: (_, __) => const ShopsScreen()),
            GoRoute(path: 'permissions', builder: (_, __) => const PermissionsScreen()),
            GoRoute(path: 'charges', builder: (_, __) => const FixedChargesScreen()),
            GoRoute(path: 'attendance', builder: (_, __) => const TeamAttendanceScreen()),
            GoRoute(path: 'attendance/settings', builder: (_, __) => const AttendanceSettingsScreen()),
            GoRoute(path: 'cash', builder: (_, __) => const CashSessionsScreen()),
            GoRoute(path: 'orders', builder: (_, __) => const SupplierOrdersListScreen()),
            GoRoute(
              path: 'orders/:id',
              builder: (_, s) => SupplierOrderDetailScreen(orderId: s.pathParameters['id']!),
            ),
            GoRoute(
              path: 'orders/:id/receive/:shopId',
              builder: (_, s) => StockEntryScreen(orderId: s.pathParameters['id'], shopId: s.pathParameters['shopId']),
            ),
          ]),
          // Vendre, dépenser ou encaisser exige la caisse du jour ouverte (voir CashGate et firestore.rules).
          GoRoute(path: '/seller', builder: (_, __) => const CashGate(child: PosScreen()), routes: [
            GoRoute(path: 'checkout', builder: (_, __) => const CashGate(child: CheckoutScreen())),
            GoRoute(
                path: 'cash',
                builder: (_, __) => const CashGate(title: 'Ma caisse', showWhenClosed: true, child: CashRegisterScreen())),
            GoRoute(path: 'menu', builder: (_, __) => const SellerMenuScreen()),
            GoRoute(path: 'return', builder: (_, __) => const ReturnExchangeScreen()),
            GoRoute(path: 'attendance', builder: (_, __) => const MyAttendanceScreen()),
            GoRoute(path: 'tablet', builder: (_, __) => const TabletScreen()),
            GoRoute(path: 'profile', builder: (_, __) => const ProfileScreen()),
            GoRoute(path: 'demanded', builder: (_, __) => const DemandedProductScreen()),
            GoRoute(path: 'customer-order', builder: (_, __) => const CustomerOrderScreen()),
            GoRoute(path: 'expense', builder: (_, __) => const CashGate(title: 'Dépense', child: AddExpenseScreen())),
            GoRoute(path: 'requests', builder: (_, __) => const MyRequestsScreen()),
            GoRoute(path: 'debts', builder: (_, __) => const DebtsScreen(basePath: '/seller')),
            GoRoute(
                path: 'debts/:id',
                builder: (_, s) => CashGate(title: 'Dette', child: DebtDetailScreen(saleId: s.pathParameters['id']!))),
          ]),
          GoRoute(path: '/stock', builder: (_, __) => const StockHomeScreen(), routes: [
            GoRoute(
              path: 'product/:id',
              builder: (_, s) => ProductDetailScreen(productId: s.pathParameters['id']!),
            ),
            GoRoute(path: 'entry', builder: (_, s) => StockEntryScreen(orderId: s.uri.queryParameters['order'])),
            GoRoute(path: 'transfer', builder: (_, __) => const TransferScreen()),
            GoRoute(path: 'attendance', builder: (_, __) => const MyAttendanceScreen()),
            GoRoute(path: 'team', builder: (_, __) => const TeamAttendanceScreen()),
            GoRoute(path: 'tablet', builder: (_, __) => const TabletScreen()),
            GoRoute(path: 'profile', builder: (_, __) => const ProfileScreen()),
            GoRoute(path: 'damaged', builder: (_, __) => const DamagedScreen()),
            GoRoute(path: 'expense', builder: (_, __) => const AddExpenseScreen()),
            GoRoute(path: 'propose', builder: (_, __) => const _Gate(ManagerPermission.createProduct, ProductFormScreen())),
            // Fonctions du propriétaire ouvertes au gérant ; chaque écran et les règles vérifient l'autorisation.
            GoRoute(path: 'approvals', builder: (_, __) => const _Gate(ManagerPermission.approveRequests, RequestsScreen())),
            GoRoute(path: 'debts', builder: (_, __) => const _Gate(ManagerPermission.debts, DebtsScreen(basePath: '/stock'))),
            GoRoute(path: 'debts/:id', builder: (_, s) => _Gate(ManagerPermission.debts, DebtDetailScreen(saleId: s.pathParameters['id']!))),
            GoRoute(path: 'notices', builder: (_, __) => const _Gate(ManagerPermission.notices, NoticesScreen())),
            GoRoute(path: 'expenses', builder: (_, __) => const _Gate(ManagerPermission.shopExpenses, ExpensesScreen())),
            GoRoute(path: 'expenses/new', builder: (_, __) => const AddExpenseScreen()),
            GoRoute(path: 'charges', builder: (_, __) => const _Gate(ManagerPermission.charges, FixedChargesScreen())),
            GoRoute(path: 'orders', builder: (_, __) => const _Gate(ManagerPermission.orders, SupplierOrdersListScreen())),
            GoRoute(path: 'orders/:id', builder: (_, s) => _Gate(ManagerPermission.orders, SupplierOrderDetailScreen(orderId: s.pathParameters['id']!))),
            GoRoute(
              path: 'orders/:id/receive/:shopId',
              builder: (_, s) => StockEntryScreen(orderId: s.pathParameters['id'], shopId: s.pathParameters['shopId']),
            ),
            GoRoute(path: 'stock/order', builder: (_, __) => const _Gate(ManagerPermission.orders, SupplierOrderScreen())),
            GoRoute(path: 'stock/alerts', builder: (_, __) => const _Gate(ManagerPermission.orders, StockAlertsScreen())),
            GoRoute(path: 'stock/product/:id', builder: (_, s) => ProductDetailScreen(productId: s.pathParameters['id']!)),
            GoRoute(path: 'users', builder: (_, __) => const _Gate(ManagerPermission.team, UsersScreen())),
            GoRoute(path: 'users/new', builder: (_, __) => const _Gate(ManagerPermission.team, UserFormScreen())),
            GoRoute(path: 'attendance/settings', builder: (_, __) => const _Gate(ManagerPermission.shopSettings, AttendanceSettingsScreen())),
            GoRoute(path: 'dashboard', builder: (_, __) => const ManagerDashboardScreen()),
            GoRoute(path: 'requests', builder: (_, __) => const MyRequestsScreen()),
          ]),
        ],
      ),
    ],
    errorBuilder: (_, state) => Scaffold(body: Center(child: Text('Page introuvable : ${state.uri}'))),
  );
});

/// Prévient le routeur quand la session change (connexion, déconnexion, suspension).
class _RouterRefresh extends ChangeNotifier {
  _RouterRefresh(Ref ref) {
    ref.listen(currentProfileProvider, (_, next) {
      // Compte suspendu (employé parti) : déconnexion immédiate, même si la session était ouverte.
      // Le serveur a déjà coupé la connexion et les règles refusent toute lecture et écriture.
      if (next.valueOrNull?.active == false) ref.read(signOutProvider)();
      notifyListeners();
    });
  }
}

/// Écran du propriétaire ouvert au gérant : affiché seulement si cette fonction lui est autorisée.
/// Les règles Firestore et le serveur vérifient de toute façon.
class _Gate extends ConsumerWidget {
  const _Gate(this.permission, this.child);

  final String permission;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(meProvider).can(permission)
      ? child
      : Scaffold(appBar: appBar('Non autorisé'), body: const EmptyState('Fonction non autorisée par le propriétaire.'));
}
