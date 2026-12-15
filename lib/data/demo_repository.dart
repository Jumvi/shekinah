import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../core/config.dart';
import '../core/format.dart';
import '../models/models.dart';
import 'repository.dart';

/// Compte fictif du mode test : un super admin, pour pouvoir essayer tous les rôles.
const demoUserId = 'demo';

/// Données du mode test : tout est en mémoire, rien n'est lu ni écrit dans Firebase.
/// Les effets du serveur (stock, coût moyen, demandes, bénéfice, alertes) sont refaits ici
/// avec les mêmes règles que functions/src. Tout repart de zéro à chaque ouverture.
class DemoRepository implements Repository {
  DemoRepository({DateTime? now}) {
    _seed(now ?? DateTime.now());
  }

  final _changes = StreamController<void>.broadcast();
  int _nextId = 0;

  final _users = <UserProfile>[];
  final _shops = <Shop>[];
  final _products = <String, Product>{};
  final _photos = <String, Uint8List>{};
  final _stock = <String, StockLevel>{};
  final _movements = <({String productId, Movement movement})>[];
  final _sales = <String, _DemoSale>{};
  final _expenses = <Expense>[];
  final _requests = <String, AppRequest>{};
  final _charges = <String, FixedCharge>{};
  final _demanded = <String, DemandedProduct>{};
  final _orders = <String, SupplierOrder>{};
  final _transfers = <String, Transfer>{};
  var _alerts = <StockAlert>[];
  var _settings = const AppSettings(usdToCdf: defaultUsdToCdf);
  var _catalog = const Catalog(
    engines: ['Moto', 'Tricycle', 'Autre'],
    brands: ['Bajaj Boxer', 'Bajaj RE', 'TVS King', 'Haojue'],
    categories: ['Freinage', 'Transmission', 'Électricité', 'Roues', 'Filtres', 'Commandes', 'Moteur', 'Carrosserie'],
  );

  void dispose() => _changes.close();

  @override
  FirebaseFirestore get db => throw UnsupportedError('Pas de Firestore en mode test.');
  @override
  FirebaseFunctions get functions => throw UnsupportedError('Pas de Cloud Functions en mode test.');

  String _id(String prefix) => '$prefix-${_nextId++}';

  /// Valeur actuelle, puis une nouvelle à chaque modification.
  Stream<T> _watch<T>(T Function() read) => Stream.multi((c) {
        c.add(read());
        final sub = _changes.stream.listen((_) => c.add(read()), onDone: c.close);
        c.onCancel = sub.cancel;
      });

  Future<void> _change(void Function() action) async {
    action();
    if (!_changes.isClosed) _changes.add(null);
  }

  List<T> _recent<T>(Iterable<T> items, DateTime? Function(T) date) =>
      items.toList()..sort((a, b) => date(b)!.compareTo(date(a)!));

  UserProfile get _me => _users.firstWhere((u) => u.id == demoUserId);

  // ---------------------------------------------------------------- lectures

  @override
  Stream<UserProfile?> profile(String uid) => _watch(() => _users.where((u) => u.id == uid).firstOrNull);

  @override
  Stream<List<Shop>> shops() => _watch(() => List.of(_shops));

  @override
  Stream<AppSettings> settings() => _watch(() => _settings);

  @override
  Stream<Catalog> catalog() => _watch(() => _catalog);

  @override
  Stream<List<Product>> products() =>
      _watch(() => _products.values.toList()..sort((a, b) => a.name.compareTo(b.name)));

  @override
  Stream<Product?> product(String id) => _watch(() => _products[id]);

  @override
  Stream<List<StockLevel>> stock({String? shopId}) =>
      _watch(() => _stock.values.where((s) => shopId == null || s.shopId == shopId).toList());

  @override
  Stream<List<StockLevel>> stockForProduct(String productId) =>
      _watch(() => _stock.values.where((s) => s.productId == productId).toList());

  @override
  Stream<List<Movement>> movements(String productId) => _watch(() => _recent(
          _movements.where((m) => m.productId == productId).map((m) => m.movement), (m) => m.createdAt)
      .take(20)
      .toList());

  @override
  Stream<List<StockAlert>> stockAlerts() => _watch(() => List.of(_alerts));

  @override
  Stream<List<Expense>> expenses(DateTime from, DateTime to) =>
      _watch(() => _recent(_expenses.where((e) => _within(e.date!, from, to)), (e) => e.date));

  // Le compte du mode test n'a rien vendu lui-même : il voit la caisse de la boutique choisie.
  @override
  Stream<List<Expense>> myExpensesSince(String uid, DateTime since) => _watch(() => _expenses
      .where((e) => e.source == 'cash' && e.shopId == _me.shopId && !e.date!.isBefore(since))
      .toList());

  @override
  Stream<List<Sale>> mySalesSince(String shopId, String uid, DateTime since) => _watch(() => _sales.values
      .map((s) => s.sale)
      .where((s) => s.shopId == shopId && !s.createdAt!.isBefore(since))
      .toList());

  @override
  Stream<List<AppRequest>> pendingRequests() =>
      _watch(() => _recent(_requests.values.where((r) => r.status == 'pending'), (r) => r.createdAt));

  @override
  Stream<List<AppRequest>> myRequests(String uid) =>
      _watch(() => _recent(_requests.values.where((r) => r.shopId == _me.shopId), (r) => r.createdAt).take(30).toList());

  @override
  Stream<List<UserProfile>> users() => _watch(() => List.of(_users)..sort((a, b) => a.name.compareTo(b.name)));

  @override
  Stream<List<FixedCharge>> fixedCharges() =>
      _watch(() => _charges.values.toList()..sort((a, b) => a.label.compareTo(b.label)));

  @override
  Stream<List<DemandedProduct>> openDemandedProducts() => _watch(() => _demanded.values.toList());

  @override
  Stream<List<SupplierOrder>> supplierOrders() => _watch(() => _recent(_orders.values, (o) => o.createdAt));

  @override
  Stream<List<SupplierOrder>> pendingOrdersFor(String shopId) =>
      _watch(() => _orders.values.where((o) => o.destShopId == shopId && o.status == 'sent').toList());

  @override
  Stream<List<Transfer>> incomingTransfers(String shopId) =>
      _watch(() => _transfers.values.where((t) => t.toShopId == shopId && t.status == 'sent').toList());

  @override
  Future<Uint8List?> productPhoto(String productId) async => _photos[productId];

  // ---------------------------------------------------------------- écritures

  @override
  Future<void> addExpense({
    required UserProfile by,
    required double amount,
    required String category,
    required String? shopId,
    required String note,
    required DateTime date,
  }) =>
      _change(() => _addExpense(amount, category, shopId, by.isOwner ? 'owner' : 'cash', note, date, by.name));

  void _addExpense(
      double amount, String category, String? shopId, String source, String note, DateTime date, String by) {
    _expenses.add(Expense(
      id: _id('depense'),
      amount: amount,
      category: category,
      shopId: shopId,
      source: source,
      note: note,
      date: date,
      createdByName: by,
    ));
  }

  @override
  Future<void> setUsdToCdf(double rate) => _change(() => _settings = AppSettings(usdToCdf: rate));

  @override
  Future<void> addCatalogItem(String field, String value) => _change(() {
        List<String> add(String name, List<String> list) =>
            name == field && !list.contains(value.trim()) ? [...list, value.trim()] : list;
        _catalog = Catalog(
          engines: add('engines', _catalog.engines),
          brands: add('brands', _catalog.brands),
          categories: add('categories', _catalog.categories),
        );
      });

  @override
  Future<String> createProduct(Product p, {Uint8List? photo}) async {
    final id = _id('produit');
    await _change(() {
      if (photo != null) _photos[id] = photo;
      _products[id] = _copyProduct(p,
          id: id, avgCost: 0, totalQty: 0, photoUrl: photo == null ? p.photoUrl : '$firestorePhotoPrefix$id');
    });
    return id;
  }

  @override
  Future<void> setPrice(String productId, double price) =>
      _change(() => _products[productId] = _copyProduct(_products[productId]!, price: price));

  @override
  Future<String> createSale({
    required UserProfile seller,
    required List<SaleLine> lines,
    required PaymentMode mode,
    String? customerName,
    String? customerPhone,
    DateTime? dueDate,
  }) async {
    final id = _id('vente');
    final debt = mode == PaymentMode.debt;
    await _change(() {
      final sale = Sale(
        id: id,
        type: 'sale',
        shopId: seller.shopId ?? '',
        sellerId: seller.id,
        lines: lines,
        total: lines.fold(0, (s, l) => s + l.total),
        paymentMode: paymentModeKey(mode),
        status: debt ? 'pending_debt' : 'completed',
        createdAt: DateTime.now(),
      );
      if (!debt) return _completeSale(sale);
      _sales[id] = _DemoSale(sale);
      final customer = (customerName ?? '').isEmpty ? 'Client' : customerName!;
      _addRequest('debt', sale.shopId, seller.name, '$customer · ${usd(sale.total)}',
          {'saleId': id, 'amount': sale.total, 'customer': {'name': customer, 'phone': customerPhone ?? ''}}, DateTime.now());
    });
    return id;
  }

  @override
  Future<void> createRequest({
    required UserProfile by,
    required String type,
    required String summary,
    required Map<String, dynamic> payload,
  }) =>
      _change(() => _addRequest(type, by.shopId ?? '', by.name, summary, payload, DateTime.now()));

  void _addRequest(
      String type, String shopId, String by, String summary, Map<String, dynamic> payload, DateTime date) {
    final id = _id('demande');
    _requests[id] = AppRequest(
      id: id,
      type: type,
      status: 'pending',
      shopId: shopId,
      createdByName: by,
      summary: summary,
      payload: payload,
      createdAt: date,
    );
  }

  @override
  Future<void> addDemandedProduct({
    required UserProfile by,
    required String name,
    required String details,
    required int qty,
    String? customer,
  }) =>
      _change(() => _addDemanded(name, details, qty, by.shopId ?? '', by.name));

  void _addDemanded(String name, String details, int qty, String shopId, String by) {
    final id = _id('recherche');
    _demanded[id] =
        DemandedProduct(id: id, name: name, details: details, qty: qty, shopId: shopId, createdByName: by);
  }

  /// Aucun écran ne relit les commandes de clients.
  @override
  Future<void> addCustomerOrder({
    required UserProfile by,
    required String item,
    required int qty,
    required String customerName,
    required String customerPhone,
    required double deposit,
  }) async {}

  @override
  Future<void> createSupplierOrder({
    required String supplier,
    required String destShopId,
    required List<QtyLine> lines,
    required List<String> demandedIds,
    required String uid,
    List<Map<String, dynamic>> extraItems = const [],
  }) =>
      _change(() {
        _addOrder(supplier, destShopId, lines, DateTime.now());
        demandedIds.forEach(_demanded.remove);
      });

  void _addOrder(String supplier, String shopId, List<QtyLine> lines, DateTime date, {String status = 'sent'}) {
    final id = _id('commande');
    _orders[id] = SupplierOrder(
        id: id, supplier: supplier, destShopId: shopId, lines: lines, status: status, createdAt: date);
  }

  @override
  Future<void> createStockEntry({
    required String shopId,
    required String uid,
    required List<QtyLine> lines,
    String? supplierOrderId,
  }) =>
      _change(() {
        for (final l in lines) {
          _move('entry', shopId, l.productId, l.qty.abs(), unitCost: l.unitCost ?? 0);
        }
        final o = _orders[supplierOrderId];
        if (o != null) {
          _orders[o.id] = SupplierOrder(
              id: o.id,
              supplier: o.supplier,
              destShopId: o.destShopId,
              lines: o.lines,
              status: 'received',
              createdAt: o.createdAt);
        }
      });

  @override
  Future<void> createTransfer({
    required String fromShopId,
    required String toShopId,
    required String uid,
    required List<QtyLine> lines,
  }) =>
      _change(() => _addTransfer(fromShopId, toShopId, lines, DateTime.now()));

  void _addTransfer(String from, String to, List<QtyLine> lines, DateTime date) {
    final id = _id('transfert');
    _transfers[id] =
        Transfer(id: id, fromShopId: from, toShopId: to, lines: lines, status: 'sent', createdAt: date);
    for (final l in lines) {
      _move('transfer_out', from, l.productId, -l.qty.abs(), date: date);
    }
  }

  @override
  Future<void> receiveTransfer(String transferId, String uid) => _change(() {
        final t = _transfers.remove(transferId);
        if (t == null) return;
        for (final l in t.lines) {
          _move('transfer_in', t.toShopId, l.productId, l.qty.abs());
        }
      });

  @override
  Future<void> createDamage({
    required String shopId,
    required String uid,
    required String productId,
    required int qty,
    required String reason,
  }) =>
      _change(() => _move('damaged', shopId, productId, -qty.abs()));

  /// Aucun écran ne relit les fermetures de caisse.
  @override
  Future<void> closeCashSession({
    required UserProfile seller,
    required double salesCash,
    required double salesMobile,
    required double expensesCash,
    required double counted,
  }) async {}

  @override
  Future<void> saveFixedCharge({
    String? id,
    required String label,
    required String kind,
    required double amount,
    required String? shopId,
  }) =>
      _change(() => _saveCharge(id ?? _id('charge'), label, kind, amount, shopId));

  void _saveCharge(String id, String label, String kind, double amount, String? shopId, [List<String>? paid]) {
    _charges[id] = FixedCharge(
      id: id,
      label: label,
      kind: kind,
      amount: amount,
      shopId: shopId,
      paidMonths: paid ?? _charges[id]?.paidMonths ?? const [],
    );
  }

  @override
  Future<void> payFixedCharge(FixedCharge charge, String month, UserProfile owner) =>
      _change(() => _payCharge(charge, month, DateTime.now(), owner.name));

  void _payCharge(FixedCharge c, String month, DateTime date, String by) {
    _saveCharge(c.id, c.label, c.kind, c.amount, c.shopId, [..._charges[c.id]!.paidMonths, month]);
    _addExpense(c.amount, c.kindLabel, c.shopId, 'fixed', '${c.label} · $month', date, by);
  }

  // ---------------------------------------------------------------- effets du serveur

  void _completeSale(Sale sale) {
    var cost = 0.0;
    var pieces = 0;
    for (final l in sale.lines) {
      cost += l.qty * _products[l.productId]!.avgCost;
      pieces += l.qty;
      _move(switch (sale.type) { 'refund' => 'return', 'exchange' => 'exchange', _ => 'sale' }, sale.shopId,
          l.productId, -l.qty);
    }
    _sales[sale.id] = _DemoSale(sale, cost: cost, pieces: pieces);
  }

  /// Un mouvement de stock : quantités, coût moyen pondéré pour une entrée, historique.
  void _move(String type, String shopId, String productId, int qty, {double? unitCost, DateTime? date}) {
    final p = _products[productId]!;
    var avg = p.avgCost;
    if (unitCost != null && qty > 0) {
      final base = max(p.totalQty, 0);
      avg = (base * p.avgCost + qty * unitCost) / (base + qty);
    }
    _products[productId] = _copyProduct(p, avgCost: avg, totalQty: p.totalQty + qty);
    final key = '${shopId}_$productId';
    _stock[key] = StockLevel(shopId: shopId, productId: productId, qty: (_stock[key]?.qty ?? 0) + qty);
    _addMovement(type, shopId, productId, qty, date ?? DateTime.now());
  }

  void _addMovement(String type, String shopId, String productId, int qty, DateTime date) => _movements.add((
        productId: productId,
        movement: Movement(id: _id('mouvement'), type: type, shopId: shopId, qty: qty, createdAt: date),
      ));

  @override
  Future<void> decideRequest(String requestId, {required bool approve, String? note}) => _change(() {
        final r = _requests[requestId]!;
        final p = r.payload;
        if (r.type == 'debt') {
          final s = _sales[p['saleId']]!.sale;
          if (approve) {
            _completeSale(_copySale(s, 'completed'));
          } else {
            _sales[s.id] = _DemoSale(_copySale(s, 'rejected'));
          }
        } else if (approve && r.type == 'return') {
          _completeDecided(r, 'refund',
              [SaleLine(productId: p['productId'], name: p['productName'], qty: -(p['qty'] as int), unitPrice: p['unitPrice'])]);
        } else if (approve && r.type == 'exchange') {
          _completeDecided(r, 'exchange', [
            SaleLine(productId: p['inProductId'], name: p['inName'], qty: -(p['inQty'] as int), unitPrice: p['inPrice']),
            SaleLine(productId: p['outProductId'], name: p['outName'], qty: p['outQty'], unitPrice: p['outPrice']),
          ]);
        } else if (approve && p['action'] == 'setPrice') {
          _products[p['productId']] = _copyProduct(_products[p['productId']]!, price: p['price']);
        } else if (approve && p['action'] == 'createProduct') {
          final n = p['product'] as Map<String, dynamic>;
          final id = _id('produit');
          _products[id] = Product(
              id: id,
              name: n['name'],
              reference: n['reference'],
              engine: n['engine'],
              brand: n['brand'],
              category: n['category'],
              price: n['price'],
              avgCost: 0,
              totalQty: 0);
        }
        _requests[requestId] = AppRequest(
          id: r.id,
          type: r.type,
          status: approve ? 'approved' : 'rejected',
          shopId: r.shopId,
          createdByName: r.createdByName,
          summary: r.summary,
          payload: p,
          createdAt: r.createdAt,
        );
      });

  void _completeDecided(AppRequest r, String type, List<SaleLine> lines) => _completeSale(Sale(
        id: _id('vente'),
        type: type,
        shopId: r.shopId,
        sellerId: demoUserId,
        lines: lines,
        total: lines.fold(0, (s, l) => s + l.total),
        paymentMode: 'cash',
        status: 'completed',
        createdAt: DateTime.now(),
      ));

  /// Même calcul que profitReport et computeProfit (functions/src/index.ts et profit.ts).
  @override
  Future<ProfitReport> profitReport({required DateTime from, required DateTime to, String? shopId}) async {
    final sales = _sales.values.where((s) => s.sale.isCompleted && _within(s.sale.createdAt!, from, to)).toList();
    double revenueOf(Iterable<_DemoSale> s) => s.fold(0, (a, x) => a + x.sale.total);
    final revenue = revenueOf(sales.where((s) => shopId == null || s.sale.shopId == shopId));
    final commonShare = shopId == null
        ? 1.0
        : sales.isEmpty
            ? 1 / _shops.length
            : revenue / revenueOf(sales);

    var expenses = 0.0;
    final bySource = <String, double>{'cash': 0, 'owner': 0, 'fixed': 0};
    for (final e in _expenses.where((e) => _within(e.date!, from, to))) {
      if (e.shopId != null && shopId != null && e.shopId != shopId) continue;
      expenses += e.shopId == null ? e.amount * commonShare : e.amount;
      bySource[e.source] = bySource[e.source]! + e.amount;
    }

    var stockValue = 0.0;
    var stockPieces = 0;
    for (final s in _stock.values.where((s) => shopId == null || s.shopId == shopId)) {
      final qty = max(s.qty, 0);
      stockPieces += qty;
      stockValue += qty * _products[s.productId]!.avgCost;
    }

    final shops = _shops.where((s) => shopId == null || s.id == shopId).toList();
    final mine = {for (final s in shops) s.id: sales.where((x) => x.sale.shopId == s.id).toList()};
    double costOf(Iterable<_DemoSale> s) => s.fold(0, (a, x) => a + x.cost);
    int piecesOf(Iterable<_DemoSale> s) => s.fold(0, (a, x) => a + x.pieces);
    final sold = mine.values.expand((s) => s);
    final cogs = costOf(sold);
    final base = cogs + stockValue;
    final soldShare = base > 0 ? cogs / base : (expenses > 0 ? 1.0 : 0.0);
    final allocated = expenses * soldShare;

    return ProfitReport(
      revenue: revenue,
      pieces: piecesOf(sold),
      cogs: cogs,
      expenses: expenses,
      stockValue: stockValue,
      soldShare: soldShare,
      allocatedExpenses: allocated,
      expensesLeftOnStock: expenses - allocated,
      realProfit: revenue - cogs - allocated,
      simpleResult: revenue - cogs - expenses,
      salesCount: sold.where((s) => s.sale.type == 'sale').length,
      stockPieces: stockPieces,
      expensesBySource: bySource,
      byShop: [
        for (final s in shops)
          ShopProfit(
            shopId: s.id,
            shopName: s.name,
            revenue: revenueOf(mine[s.id]!),
            pieces: piecesOf(mine[s.id]!),
            realProfit: revenueOf(mine[s.id]!) -
                costOf(mine[s.id]!) -
                allocated * (cogs > 0 ? costOf(mine[s.id]!) / cogs : 1 / shops.length),
          ),
      ],
    );
  }

  @override
  Future<void> refreshStockAlerts() => _change(() => _computeAlerts(DateTime.now()));

  /// Même règle que stockAlert (functions/src/stock.ts) : rupture, ou moins de 7 jours de vente.
  void _computeAlerts(DateTime now) {
    const windowDays = 28;
    final since = now.subtract(const Duration(days: windowDays));
    final sold = <String, int>{};
    for (final m in _movements) {
      if (m.movement.type != 'sale' || m.movement.createdAt!.isBefore(since)) continue;
      sold.update('${m.movement.shopId}_${m.productId}', (q) => q + m.movement.qty.abs(),
          ifAbsent: () => m.movement.qty.abs());
    }
    final alerts = <StockAlert>[];
    for (final MapEntry(key: key, value: s) in _stock.entries) {
      final daily = (sold[key] ?? 0) / windowDays;
      final daysLeft = s.qty <= 0 ? 0.0 : (daily > 0 ? s.qty / daily : null);
      if (daysLeft == null || daysLeft >= 7) continue;
      final p = _products[s.productId]!;
      alerts.add(StockAlert(
        shopId: s.shopId,
        shopName: _shops.firstWhere((x) => x.id == s.shopId).name,
        productId: p.id,
        productName: p.name,
        brand: p.brand,
        category: p.category,
        qty: s.qty,
        isOut: s.qty <= 0,
        daysLeft: (daysLeft * 10).round() / 10,
      ));
    }
    _alerts = alerts..sort((a, b) => a.daysLeft!.compareTo(b.daysLeft!));
  }

  // ---------------------------------------------------------------- comptes

  @override
  Future<void> createStaffUser({
    required String name,
    required String email,
    required String password,
    required String phone,
    required Role role,
    String? shopId,
  }) =>
      _change(() => _addUser(name, email, role, shopId, phone: phone));

  void _addUser(String name, String email, Role role, String? shopId,
      {String phone = '', List<String> permissions = const []}) {
    _users.add(UserProfile(
      id: _id('compte'),
      name: name,
      email: email,
      phone: phone,
      role: role,
      shopId: shopId,
      homeShopId: shopId,
      active: true,
      permissions: permissions,
    ));
  }

  Future<void> _updateUser(String uid,
          {Role? role, Role? viewRole, String? Function()? shopId, bool? active, List<String>? permissions}) =>
      _change(() {
        final i = _users.indexWhere((u) => u.id == uid);
        final u = _users[i];
        final shop = shopId == null ? u.shopId : shopId();
        _users[i] = UserProfile(
          id: u.id,
          name: u.name,
          email: u.email,
          phone: u.phone,
          role: viewRole ?? role ?? u.role,
          realRole: role ?? u.realRole,
          shopId: shop,
          homeShopId: viewRole == null ? shop : u.homeShopId,
          active: active ?? u.active,
          permissions: permissions ?? u.permissions,
        );
      });

  @override
  Future<void> setUserRole(String uid, Role role, String? shopId) =>
      _updateUser(uid, role: role, shopId: () => shopRoles.contains(role) ? shopId : null);

  @override
  Future<void> setView(String uid, Role role, String? shopId) =>
      _updateUser(uid, viewRole: role, shopId: () => shopRoles.contains(role) ? shopId : null);

  @override
  Future<void> setUserActive(String uid, bool active) => _updateUser(uid, active: active);

  @override
  Future<void> setManagerPermissions(String uid, List<String> permissions) =>
      _updateUser(uid, permissions: permissions);

  // ---------------------------------------------------------------- données de départ

  void _seed(DateTime now) {
    final random = Random(7); // toujours les mêmes données
    final today = DateTime(now.year, now.month, now.day);
    DateTime daysAgo(int d, [int hour = 10]) {
      final date = DateTime(now.year, now.month, now.day - d, hour);
      return date.isAfter(now) ? now : date;
    }

    _shops.addAll(const [
      Shop(id: 'kananga', name: 'Kananga', city: 'Kananga'),
      Shop(id: 'kolwezi-centre', name: 'Kolwezi Centre', city: 'Kolwezi'),
      Shop(id: 'kolwezi-manika', name: 'Kolwezi Manika', city: 'Kolwezi'),
    ]);

    _users.add(const UserProfile(
      id: demoUserId,
      name: 'Compte test',
      email: 'test@exemple.com',
      phone: '',
      role: Role.owner,
      realRole: Role.admin,
      shopId: null,
      active: true,
      permissions: [],
    ));
    _addUser('Patrick Ilunga', 'gerant@exemple.com', Role.manager, 'kolwezi-centre',
        permissions: [ManagerPermission.dashboard, ManagerPermission.createProduct]);
    _addUser('Joël Kabeya', 'vendeur@exemple.com', Role.seller, 'kolwezi-centre');
    _addUser('Sarah Kalenga', 'magasin@exemple.com', Role.storekeeper, 'kolwezi-centre');
    _addUser('Grâce Mwamba', 'manika@exemple.com', Role.seller, 'kolwezi-manika');
    _addUser('Dieudonné Tshimanga', 'kananga@exemple.com', Role.seller, 'kananga');

    // Quantités dans l'ordre des boutiques ci-dessus ; quelques-unes sont en rupture ou presque.
    void product(String id, String name, String ref, String engine, String brand, String category, double price,
        double cost, List<int> qty) {
      _products[id] = Product(
        id: id,
        name: name,
        reference: ref,
        engine: engine,
        brand: brand,
        category: category,
        price: price,
        avgCost: cost,
        totalQty: qty.fold(0, (a, b) => a + b),
      );
      for (var i = 0; i < qty.length; i++) {
        _stock['${_shops[i].id}_$id'] = StockLevel(shopId: _shops[i].id, productId: id, qty: qty[i]);
        _addMovement('entry', _shops[i].id, id, qty[i] + 60, daysAgo(76));
      }
    }

    product('plaquettes', 'Plaquettes de frein avant', 'BJ-PF-150', 'Moto', 'Bajaj Boxer', 'Freinage', 12, 8.4, [28, 46, 35]);
    product('machoires', 'Mâchoires de frein arrière', 'TV-MF-02', 'Tricycle', 'TVS King', 'Freinage', 14, 9.2, [24, 38, 30]);
    product('chaine', 'Chaîne de distribution 428H', 'TV-CH-428', 'Tricycle', 'TVS King', 'Transmission', 18, 12.5, [26, 34, 3]);
    product('kit-chaine', 'Kit chaîne complet', 'BJ-KC-100', 'Moto', 'Bajaj Boxer', 'Transmission', 32, 22, [18, 27, 21]);
    product('bougie', 'Bougie NGK C7HSA', 'NGK-C7HSA', 'Moto', 'Haojue', 'Électricité', 3, 1.6, [60, 94, 76]);
    product('batterie', 'Batterie 12V 7Ah', 'BT-12-7', 'Moto', 'Haojue', 'Électricité', 28, 19.5, [16, 25, 20]);
    product('ampoule', 'Ampoule phare 12V', 'BR-AP-12', 'Tricycle', 'Bajaj RE', 'Électricité', 4, 2.2, [33, 45, 40]);
    product('pneu', 'Pneu arrière 3.00-18', 'PN-300-18', 'Moto', 'Bajaj Boxer', 'Roues', 35, 26, [15, 2, 18]);
    product('chambre-air', 'Chambre à air 3.00-18', 'CA-300-18', 'Moto', 'Bajaj Boxer', 'Roues', 6, 3.8, [42, 58, 47]);
    product('filtre-huile', 'Filtre à huile', 'TV-FH-01', 'Tricycle', 'TVS King', 'Filtres', 5, 3.1, [0, 40, 32]);
    product('filtre-air', 'Filtre à air', 'HJ-FA-03', 'Moto', 'Haojue', 'Filtres', 7, 4.3, [25, 36, 29]);
    product('cable', 'Câble d’embrayage', 'HJ-CE-01', 'Moto', 'Haojue', 'Commandes', 6, 3.9, [22, 0, 27]);
    product('piston', 'Kit piston et segments', 'BJ-PS-150', 'Moto', 'Bajaj Boxer', 'Moteur', 40, 29, [12, 19, 14]);
    product('retroviseur', 'Paire de rétroviseurs', 'BR-RV-01', 'Tricycle', 'Bajaj RE', 'Carrosserie', 9, 5.5, [20, 31, 24]);

    // 75 jours de ventes : les filtres jour, semaine et mois ont toujours des chiffres.
    final catalog = _products.values.toList();
    const salesPerDay = {'kananga': 4, 'kolwezi-centre': 8, 'kolwezi-manika': 5};
    for (var d = 75; d >= 0; d--) {
      final midnight = DateTime(now.year, now.month, now.day - d);
      for (final MapEntry(key: shopId, value: average) in salesPerDay.entries) {
        final count = average - 1 + random.nextInt(4);
        for (var i = 0; i < count; i++) {
          final open = midnight.add(Duration(hours: 8, minutes: random.nextInt(600)));
          // Aujourd'hui, rien dans le futur : les ventes sont réparties jusqu'à maintenant.
          final date = d > 0 ? open : today.add(now.difference(today) * random.nextDouble());
          final lines = [
            for (final p in (List.of(catalog)..shuffle(random)).take(1 + random.nextInt(2)))
              SaleLine(
                  productId: p.id, name: p.name, qty: p.price < 10 ? 1 + random.nextInt(3) : 1, unitPrice: p.price),
          ];
          final sale = Sale(
            id: _id('vente'),
            type: 'sale',
            shopId: shopId,
            sellerId: '',
            lines: lines,
            total: lines.fold(0, (s, l) => s + l.total),
            paymentMode: random.nextInt(3) == 0 ? 'mobile_money' : 'cash',
            status: 'completed',
            createdAt: date,
          );
          _sales[sale.id] = _DemoSale(
            sale,
            cost: lines.fold(0, (s, l) => s + l.qty * _products[l.productId]!.avgCost),
            pieces: lines.fold(0, (s, l) => s + l.qty),
          );
          for (final l in lines) {
            _addMovement('sale', shopId, l.productId, -l.qty, date);
          }
        }
        if (d % 3 == 0) {
          _addExpense(4 + random.nextInt(9).toDouble(), d.isEven ? 'Transport' : 'Carburant et électricité', shopId, 'cash', '',
              daysAgo(d, 15), 'Caisse');
        }
      }
      if (d % 14 == 5) _addExpense(85, 'Transport', null, 'owner', 'Livraison depuis Lubumbashi', daysAgo(d), 'Compte test');
    }

    void charge(String label, String kind, double amount, String? shopId, {bool paid = true}) {
      final id = _id('charge');
      _saveCharge(id, label, kind, amount, shopId);
      final previous = DateTime(now.year, now.month - 1, 2);
      _payCharge(_charges[id]!, monthKey(previous), previous, 'Compte test');
      if (paid) _payCharge(_charges[id]!, monthKey(now), DateTime(now.year, now.month), 'Compte test');
    }

    charge('Loyer Kolwezi Centre', 'rent', 250, 'kolwezi-centre');
    charge('Loyer Kolwezi Manika', 'rent', 180, 'kolwezi-manika');
    charge('Loyer Kananga', 'rent', 150, 'kananga');
    charge('Salaire Patrick Ilunga', 'salary', 220, 'kolwezi-centre');
    charge('Salaire Joël Kabeya', 'salary', 150, 'kolwezi-centre', paid: false);
    charge('Salaire Sarah Kalenga', 'salary', 150, 'kolwezi-centre', paid: false);

    // Demandes à valider, une de chaque sorte.
    _addRequest('return', 'kolwezi-manika', 'Grâce Mwamba', 'Batterie 12V 7Ah × 1 · ${usd(28)}',
        {'productId': 'batterie', 'productName': 'Batterie 12V 7Ah', 'qty': 1, 'unitPrice': 28.0, 'reason': 'Ne tient pas la charge'},
        daysAgo(0, 9));
    _addRequest('exchange', 'kolwezi-centre', 'Joël Kabeya', 'Filtre à huile contre Filtre à air', {
      'inProductId': 'filtre-huile', 'inName': 'Filtre à huile', 'inQty': 1, 'inPrice': 5.0, //
      'outProductId': 'filtre-air', 'outName': 'Filtre à air', 'outQty': 1, 'outPrice': 7.0, //
      'reason': 'Mauvais modèle',
    }, daysAgo(1, 16));
    final debt = Sale(
      id: _id('vente'),
      type: 'sale',
      shopId: 'kolwezi-centre',
      sellerId: '',
      lines: const [SaleLine(productId: 'kit-chaine', name: 'Kit chaîne complet', qty: 2, unitPrice: 32)],
      total: 64,
      paymentMode: 'debt',
      status: 'pending_debt',
      createdAt: daysAgo(0, 11),
    );
    _sales[debt.id] = _DemoSale(debt);
    _addRequest('debt', 'kolwezi-centre', 'Joël Kabeya', 'Garage Mutombo · ${usd(64)}',
        {'saleId': debt.id, 'amount': 64.0, 'customer': {'name': 'Garage Mutombo', 'phone': ''}}, daysAgo(0, 11));
    _addRequest('manager_change', 'kolwezi-centre', 'Patrick Ilunga', 'Nouveau prix : Pneu arrière 3.00-18',
        {'action': 'setPrice', 'permission': ManagerPermission.setPrice, 'productId': 'pneu', 'price': 38.0}, daysAgo(1));

    _addDemanded('Carburateur PZ27', 'Moto · Haojue', 2, 'kolwezi-centre', 'Joël Kabeya');
    _addDemanded('Pare-brise tricycle', 'Tricycle · Bajaj RE', 1, 'kananga', 'Dieudonné Tshimanga');

    QtyLine line(String id, int qty) =>
        QtyLine(productId: id, name: _products[id]!.name, qty: qty, unitCost: _products[id]!.avgCost);
    _addOrder('Katanga Moto Pièces', 'kolwezi-centre', [line('pneu', 20), line('cable', 30)], daysAgo(2));
    _addOrder('Lubumbashi Import', 'kananga', [line('filtre-huile', 40)], daysAgo(12), status: 'received');
    _addTransfer('kolwezi-manika', 'kolwezi-centre', [line('cable', 5)], daysAgo(1));

    _computeAlerts(now);
  }
}

class _DemoSale {
  const _DemoSale(this.sale, {this.cost = 0, this.pieces = 0});
  final Sale sale;
  final double cost;
  final int pieces;
}

bool _within(DateTime d, DateTime from, DateTime to) => !d.isBefore(from) && d.isBefore(to);

Sale _copySale(Sale s, String status) => Sale(
      id: s.id,
      type: s.type,
      shopId: s.shopId,
      sellerId: s.sellerId,
      lines: s.lines,
      total: s.total,
      paymentMode: s.paymentMode,
      status: status,
      createdAt: s.createdAt,
    );

Product _copyProduct(Product p, {String? id, double? price, double? avgCost, int? totalQty, String? photoUrl}) =>
    Product(
      id: id ?? p.id,
      name: p.name,
      reference: p.reference,
      engine: p.engine,
      brand: p.brand,
      category: p.category,
      price: price ?? p.price,
      avgCost: avgCost ?? p.avgCost,
      totalQty: totalQty ?? p.totalQty,
      photoUrl: photoUrl ?? p.photoUrl,
      active: p.active,
    );
