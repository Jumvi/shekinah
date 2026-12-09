import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/providers.dart';
import '../features/admin/admin_screens.dart';
import '../features/auth/login_screen.dart';
import '../features/common/expense_screens.dart';
import '../features/owner/admin_screens.dart';
import '../features/owner/dashboard_screen.dart';
import '../features/owner/requests_screen.dart';
import '../features/owner/stock_screens.dart';
import '../features/seller/pos_screens.dart';
import '../features/seller/seller_screens.dart';
import '../features/shell/adaptive_shell.dart';
import '../features/stock/stock_screens.dart';
import '../models/models.dart';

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
      if (profile.isLoading && !profile.hasValue) return loc == '/splash' ? null : '/splash';
      final me = profile.valueOrNull;
      if (me == null || !me.active) return loc == '/login' ? null : '/login';
      final home = homeFor(me.role);
      // Chaque rôle reste dans son espace : un vendeur ne peut pas ouvrir /owner.
      if (loc == '/login' || loc == '/splash' || !(loc == home || loc.startsWith('$home/'))) return home;
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      ShellRoute(
        builder: (context, state, child) => AdaptiveShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/admin', builder: (_, __) => const AdminHomeScreen(), routes: [
            GoRoute(path: 'users', builder: (_, __) => const AdminUsersScreen()),
            GoRoute(path: 'users/new', builder: (_, __) => const UserFormScreen()),
            GoRoute(path: 'access', builder: (_, __) => const AdminAccessScreen()),
          ]),
          GoRoute(path: '/owner', builder: (_, __) => const DashboardScreen(), routes: [
            GoRoute(path: 'profit', builder: (_, __) => const ProfitDetailScreen()),
            GoRoute(path: 'expenses', builder: (_, __) => const ExpensesScreen()),
            GoRoute(path: 'expenses/new', builder: (_, __) => const AddExpenseScreen()),
            GoRoute(path: 'stock', builder: (_, __) => const OwnerStockScreen()),
            GoRoute(path: 'stock/new', builder: (_, __) => const ProductFormScreen()),
            GoRoute(path: 'stock/alerts', builder: (_, __) => const StockAlertsScreen()),
            GoRoute(path: 'stock/order', builder: (_, __) => const SupplierOrderScreen()),
            GoRoute(
              path: 'stock/product/:id',
              builder: (_, s) => ProductDetailScreen(productId: s.pathParameters['id']!),
            ),
            GoRoute(path: 'requests', builder: (_, __) => const RequestsScreen()),
            GoRoute(path: 'more', builder: (_, __) => const MoreScreen()),
            GoRoute(path: 'users', builder: (_, __) => const UsersScreen()),
            GoRoute(path: 'users/new', builder: (_, __) => const UserFormScreen()),
            GoRoute(path: 'permissions', builder: (_, __) => const PermissionsScreen()),
            GoRoute(path: 'charges', builder: (_, __) => const FixedChargesScreen()),
            GoRoute(path: 'orders', builder: (_, __) => const SupplierOrdersListScreen()),
          ]),
          GoRoute(path: '/seller', builder: (_, __) => const PosScreen(), routes: [
            GoRoute(path: 'checkout', builder: (_, __) => const CheckoutScreen()),
            GoRoute(path: 'cash', builder: (_, __) => const CashRegisterScreen()),
            GoRoute(path: 'menu', builder: (_, __) => const SellerMenuScreen()),
            GoRoute(path: 'return', builder: (_, __) => const ReturnExchangeScreen()),
            GoRoute(path: 'demanded', builder: (_, __) => const DemandedProductScreen()),
            GoRoute(path: 'customer-order', builder: (_, __) => const CustomerOrderScreen()),
            GoRoute(path: 'expense', builder: (_, __) => const AddExpenseScreen()),
            GoRoute(path: 'requests', builder: (_, __) => const MyRequestsScreen()),
          ]),
          GoRoute(path: '/stock', builder: (_, __) => const StockHomeScreen(), routes: [
            GoRoute(path: 'entry', builder: (_, __) => const StockEntryScreen()),
            GoRoute(path: 'transfer', builder: (_, __) => const TransferScreen()),
            GoRoute(path: 'damaged', builder: (_, __) => const DamagedScreen()),
            GoRoute(path: 'expense', builder: (_, __) => const AddExpenseScreen()),
            GoRoute(path: 'propose', builder: (_, __) => const ProposeProductScreen()),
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
    ref.listen(currentProfileProvider, (_, __) => notifyListeners());
  }
}
