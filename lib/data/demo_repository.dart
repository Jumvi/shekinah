import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../core/attendance.dart';
import '../core/config.dart';
import '../core/discount.dart';
import '../core/format.dart';
import '../core/order_profit.dart';
import '../models/models.dart';
import 'punch_device.dart';
import 'repository.dart';

/// Compte fictif du mode test : un super admin, pour pouvoir essayer tous les rôles.
const demoUserId = 'demo';

/// Code personnel de tous les comptes du mode test.
/// Code de toute l'équipe fictive ; le compte test peut changer le sien dans « Mon profil ».
const demoPunchCode = '4821';

/// En mode test, l'appareil sert à la fois de téléphone lié et de tablette enregistrée.
PunchDevice demoPunchDevice() => DemoPunchDevice({
      'phoneKey_$demoUserId': 'demo',
      'tablet': '{"tabletId":"demo","secret":"demo","shopId":"kolwezi-centre"}',
    });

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
  String _myPunchCode = demoPunchCode;
  final _products = <String, Product>{};
  final _photos = <String, Uint8List>{};
  final _stock = <String, StockLevel>{};
  final _movements = <({String productId, Movement movement})>[];
  final _sales = <String, _DemoSale>{};
  final _debtPayments = <DebtPayment>[];
  final _expenses = <Expense>[];
  final _requests = <String, AppRequest>{};
  final _charges = <String, FixedCharge>{};
  final _demanded = <String, DemandedProduct>{};
  final _orders = <String, SupplierOrder>{};
  final _estimates = <String, OrderEstimate>{};
  final _transfers = <String, Transfer>{};
  var _alerts = <StockAlert>[];
  final _attendance = <String, Attendance>{};
  final _cashSessions = <String, CashSession>{};
  final _punchResults = <String, PunchResult>{};
  final _rejected = <RejectedPunch>[];
  final _punchPhotos = <String, Uint8List>{};
  final _userPhotos = <String, Uint8List>{};
  final _tablets = <String, AttendanceTablet>{};
  var _attendanceSettings = const AttendanceSettings();
  var _settings = const AppSettings(usdToCdf: defaultUsdToCdf);
  var _catalog = const Catalog(
    engines: ['Moto', 'Tricycle', 'Autre'],
    brands: ['Bajaj Boxer', 'Bajaj RE', 'TVS King', 'Haojue'],
    categories: ['Freinage', 'Transmission', 'Électricité', 'Roues', 'Filtres', 'Commandes', 'Moteur', 'Carrosserie', 'Embrayage', 'Suspension & direction', 'Roulements'],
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
  Stream<List<Movement>> movements(String productId, {String? shopId}) => _watch(() => _recent(
          _movements
              .where((m) => m.productId == productId && (shopId == null || m.movement.shopId == shopId))
              .map((m) => m.movement),
          (m) => m.createdAt)
      .take(20)
      .toList());

  @override
  Stream<List<Sale>> discountedSales({String? shopId}) => _watch(() => _recent(
      _sales.values.map((s) => s.sale).where((s) => s.discountTotal > 0 && (shopId == null || s.shopId == shopId)),
      (s) => s.createdAt));

  @override
  Stream<List<Sale>> openDebts(String? shopId) => _watch(() => _sales.values
      .map((s) => s.sale)
      .where((s) => s.isOpenDebt && (shopId == null || s.shopId == shopId))
      .toList()
    ..sort((a, b) => a.createdAt!.compareTo(b.createdAt!)));

  @override
  Stream<List<Sale>> debtSales(DateTime from, DateTime to, {String? shopId}) => _watch(() => _recent(
      _sales.values.map((s) => s.sale).where((s) =>
          s.paymentMode == 'debt' &&
          s.isCompleted &&
          s.debt != null &&
          (shopId == null || s.shopId == shopId) &&
          _within(s.createdAt!, from, to)),
      (s) => s.createdAt));

  @override
  Stream<List<DebtPayment>> debtPaymentsBetween(DateTime from, DateTime to, {String? shopId}) => _watch(() => _recent(
      _debtPayments.where((p) => (shopId == null || p.shopId == shopId) && _within(p.createdAt!, from, to)),
      (p) => p.createdAt));

  @override
  Stream<Sale?> sale(String id) => _watch(() => _sales[id]?.sale);

  @override
  Stream<List<DebtPayment>> debtPayments(String shopId, String saleId) =>
      _watch(() => _debtPayments.where((p) => p.saleId == saleId).toList());

  @override
  Stream<List<DebtPayment>> myDebtPaymentsSince(String shopId, String uid, DateTime since) => _watch(() => _debtPayments
      .where((p) => p.shopId == shopId && p.sellerId == uid && !p.createdAt!.isBefore(since))
      .toList());

  @override
  Stream<List<DebtPayment>> recentDebtPayments({String? shopId}) =>
      _watch(() => _recent(_debtPayments.where((p) => shopId == null || p.shopId == shopId), (p) => p.createdAt));

  @override
  Stream<List<Movement>> stockCorrections({String? shopId}) => _watch(() => _recent(
      _movements.map((m) => m.movement).where((m) => m.type == 'adjustment' && (shopId == null || m.shopId == shopId)),
      (m) => m.createdAt));

  @override
  Stream<List<StockAlert>> stockAlerts() => _watch(() => List.of(_alerts));

  @override
  Stream<List<Expense>> expenses(DateTime from, DateTime to, {String? shopId}) => _watch(() => _recent(
      _expenses.where((e) => _within(e.date!, from, to) && (shopId == null || e.shopId == shopId)), (e) => e.date));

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
  Stream<List<AppRequest>> pendingRequests({String? shopId}) => _watch(() => _recent(
      _requests.values.where((r) => r.status == 'pending' && (shopId == null || r.shopId == shopId)), (r) => r.createdAt));

  @override
  Stream<List<AppRequest>> myRequests(String uid) =>
      _watch(() => _recent(_requests.values.where((r) => r.shopId == _me.shopId), (r) => r.createdAt).take(30).toList());

  @override
  Stream<List<UserProfile>> users({String? shopId}) => _watch(
      () => _users.where((u) => shopId == null || u.shopId == shopId).toList()..sort((a, b) => a.name.compareTo(b.name)));

  @override
  Stream<List<FixedCharge>> fixedCharges({String? shopId}) => _watch(() =>
      _charges.values.where((c) => shopId == null || c.shopId == shopId).toList()..sort((a, b) => a.label.compareTo(b.label)));

  @override
  Stream<List<DemandedProduct>> openDemandedProducts() => _watch(() => _demanded.values.toList());

  @override
  Stream<List<SupplierOrder>> supplierOrders({String? shopId}) => _watch(() =>
      _recent(_orders.values.where((o) => shopId == null || o.destShopIds.contains(shopId)), (o) => o.createdAt));

  @override
  Stream<Map<String, OrderEstimate>> supplierOrderEstimates({String? shopId}) => _watch(() => {
        for (final e in _estimates.entries)
          if (shopId == null || (_orders[e.key]?.destShopIds.contains(shopId) ?? false)) e.key: e.value,
      });

  @override
  Stream<List<SupplierOrder>> pendingOrdersFor(String shopId) =>
      _watch(() => _orders.values.where((o) => o.destShopIds.contains(shopId) && !o.isReceivedBy(shopId)).toList());

  @override
  Stream<List<Transfer>> incomingTransfers(String shopId) =>
      _watch(() => _transfers.values.where((t) => t.toShopId == shopId && t.status == 'sent').toList());

  @override
  Future<Uint8List?> productPhoto(String photoId) async => _photos[photoId];

  // ---------------------------------------------------------------- écritures

  @override
  Future<void> addExpense({
    required UserProfile by,
    required double amount,
    required String category,
    required String? shopId,
    required String note,
    required DateTime date,
  }) async {
    _requireTill(by);
    await _change(() => _addExpense(amount, category, shopId, by.isOwner ? 'owner' : 'cash', note, date, by.name));
  }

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
  Future<void> updateExpense(Expense e, {required double amount, required String note}) => _change(() {
        final i = _expenses.indexWhere((x) => x.id == e.id);
        _expenses[i] = Expense(
          id: e.id,
          amount: amount,
          category: e.category,
          shopId: e.shopId,
          source: e.source,
          note: note,
          date: e.date,
          createdByName: e.createdByName,
        );
      });

  @override
  Future<void> deleteExpense(Expense e) => _change(() => _expenses.removeWhere((x) => x.id == e.id));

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
    late final String id;
    await _change(() => id = _addProduct(p, photo));
    return id;
  }

  @override
  Future<ImportResult> importStarterProducts(List<Product> parts) async {
    var added = 0;
    await _change(() {
      final known = {for (final p in _products.values) productKey(p)};
      final toAdd = [for (final p in parts) if (known.add(productKey(p))) p];
      for (final p in toAdd) {
        _addProduct(p, null);
      }
      List<String> merge(List<String> list, Iterable<String> values) =>
          [...list, ...values.toSet().where((v) => !list.contains(v))];
      _catalog = Catalog(
        engines: merge(_catalog.engines, toAdd.map((p) => p.engine)),
        brands: merge(_catalog.brands, toAdd.map((p) => p.brand)),
        categories: merge(_catalog.categories, toAdd.map((p) => p.category)),
      );
      added = toAdd.length;
    });
    return (added: added, skipped: parts.length - added);
  }

  String _addProduct(Product p, Uint8List? photo) {
    final id = _id('produit');
    if (photo != null) _photos[id] = photo;
    _products[id] = _copyProduct(p,
        id: id, avgCost: 0, totalQty: 0, photoUrl: photo == null ? p.photoUrl : '$firestorePhotoPrefix$id');
    return id;
  }

  @override
  Future<void> setProductPhoto(Product p, Uint8List photo) => _change(() {
        final id = _id('photo');
        _photos[id] = photo;
        _products[p.id] = _copyProduct(_products[p.id]!, photoUrl: '$firestorePhotoPrefix$id');
      });

  @override
  Future<void> updateProduct(Product before, Product after, {Uint8List? photo}) => _change(() {
        final current = _products[before.id]!;
        String? photoUrl;
        if (photo != null) {
          final id = _id('photo');
          _photos[id] = photo;
          photoUrl = '$firestorePhotoPrefix$id';
        }
        _products[before.id] = Product(
          id: current.id,
          name: after.name,
          reference: after.reference,
          engine: after.engine,
          brand: after.brand,
          category: after.category,
          price: after.price,
          avgCost: current.avgCost,
          totalQty: current.totalQty,
          photoUrl: photoUrl ?? current.photoUrl,
          active: current.active,
        );
      });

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
    String? discountReason,
  }) async {
    _requireTill(seller);
    final id = _id('vente');
    final discount = saleDiscount(lines, (id) => _products[id]?.price ?? 0);
    final debt = mode == PaymentMode.debt;
    await _change(() {
      final sale = Sale(
        id: id,
        type: 'sale',
        shopId: seller.shopId ?? '',
        sellerId: seller.id,
        sellerName: seller.name,
        lines: discount.lines,
        discountTotal: discount.total,
        discountReason: discountReason ?? '',
        discountUndeclared: discount.undeclared,
        total: lines.fold(0, (s, l) => s + l.total),
        paymentMode: paymentModeKey(mode),
        status: debt ? 'pending_debt' : 'completed',
        createdAt: DateTime.now(),
        customerName: customerName ?? '',
        customerPhone: customerPhone ?? '',
        dueDate: dueDate,
      );
      if (!debt) return _completeSale(sale);
      _sales[id] = _DemoSale(sale);
      final customer = (customerName ?? '').isEmpty ? 'Client' : customerName!;
      final reduced = sale.discountTotal > 0 ? ' · réduction ${money(sale.discountTotal)}' : '';
      _addRequest('debt', sale.shopId, seller.name, '$customer · ${money(sale.total)}$reduced', {
        'saleId': id,
        'amount': sale.total,
        'customer': {'name': customer, 'phone': customerPhone ?? ''},
        'discountTotal': sale.discountTotal,
        'discountReason': discountReason,
      }, DateTime.now());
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
    required List<String> destShopIds,
    required List<OrderDraftLine> lines,
    required double fees,
    required double fixedCharges,
    required double stockValue,
    required String uid,
  }) =>
      _change(() => _addOrder(supplier, destShopIds, lines, DateTime.now(),
          fees: fees, fixedCharges: fixedCharges, stockValue: stockValue));

  void _addOrder(String supplier, List<String> shopIds, List<OrderDraftLine> lines, DateTime date,
      {required double fees, required double fixedCharges, required double stockValue, String status = 'sent'}) {
    final id = _id('commande');
    final orderLines = <QtyLine>[];
    for (final l in lines) {
      final productId = l.isNew ? _addProduct(l.product, l.photo) : l.product.id;
      orderLines.add(QtyLine(
          productId: productId,
          name: l.product.name,
          qty: l.qty,
          unitCost: l.unitCost,
          byShop: shopIds.length > 1 ? {for (final e in l.byShop.entries) if (e.value > 0) e.key: e.value} : const {}));
      l.demandedIds.forEach(_demanded.remove);
    }
    _orders[id] = SupplierOrder(
        id: id, supplier: supplier, destShopIds: shopIds, lines: orderLines, status: status, createdAt: date);
    _estimates[id] = OrderEstimate(
        orderId: id,
        lines: lines.map((l) => l.toEstimate()).toList(),
        fees: fees,
        fixedCharges: fixedCharges,
        stockValue: stockValue);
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
        // Même règle que le serveur : reçue quand chaque boutique a réceptionné sa part.
        final o = _orders[supplierOrderId];
        if (o != null) {
          final received = {...o.receivedShopIds, shopId}.toList();
          final done = o.destShopIds.every(received.contains);
          _orders[o.id] = o.copyWith(receivedShopIds: received, status: done ? 'received' : o.status);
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

  @override
  Future<void> adjustStock({
    required String shopId,
    required String productId,
    required int expectedQty,
    required int newQty,
    required String reason,
  }) async {
    final key = '${shopId}_$productId';
    final current = _stock[key]?.qty ?? 0;
    if (current != expectedQty) throw 'Le stock a changé entre-temps : $current maintenant. Vérifiez puis recommencez.';
    await _change(() {
      final p = _products[productId]!;
      final delta = newQty - current;
      _stock[key] = StockLevel(shopId: shopId, productId: productId, qty: newQty);
      _products[productId] = _copyProduct(p, totalQty: p.totalQty + delta);
      _movements.add((
        productId: productId,
        movement: Movement(
          id: _id('mouvement'),
          type: 'adjustment',
          shopId: shopId,
          qty: delta,
          createdAt: DateTime.now(),
          productId: productId,
          productName: p.name,
          before: current,
          after: newQty,
          reason: reason,
          userName: _me.name,
        ),
      ));
    });
  }

  /// Mêmes conditions que tillOpen dans firestore.rules.
  void _requireTill(UserProfile by) {
    final id = cashSessionIdOf(by);
    if (id == null) return;
    if (!(_cashSessions[id]?.isOpen ?? false)) throw 'Caisse fermée : ouvrez votre caisse après avoir pointé.';
  }

  @override
  Stream<CashSession?> cashSession(String uid, String day) => _watch(() => _cashSessions[CashSession.idFor(uid, day)]);

  @override
  Stream<List<CashSession>> cashSessionsOn(String day, {String? shopId}) => _watch(() => _cashSessions.values
      .where((c) => c.day == day && (shopId == null || c.shopId == shopId))
      .toList()
    ..sort((a, b) => a.sellerName.compareTo(b.sellerName)));

  /// Mêmes conditions que la création de cashSessions dans firestore.rules.
  @override
  Future<void> openCashSession(UserProfile seller) async {
    final now = DateTime.now();
    final day = shopDay(now);
    final id = CashSession.idFor(seller.id, day);
    if (_cashSessions.containsKey(id)) throw 'Caisse déjà ouverte aujourd’hui : elle ne se rouvre que demain.';
    if (_attendance['${seller.id}_$day']?.checkIn == null) throw 'Pointez d’abord votre arrivée.';
    final schedule = _attendanceSettings.scheduleFor(seller.shopId ?? '');
    if (!schedule.cashAllowedAt(shopTime(now))) {
      throw 'La caisse s’ouvre entre ${schedule.cashOpen} et ${schedule.cashClose}.';
    }
    await _change(() => _cashSessions[id] = CashSession(
          id: id,
          uid: seller.id,
          shopId: seller.shopId ?? '',
          sellerName: seller.name,
          day: day,
          isOpen: true,
          openedAt: now,
        ));
  }

  @override
  Future<void> closeCashSession({
    required CashSession session,
    required double salesCash,
    required double salesMobile,
    required double expensesCash,
    required double counted,
    double debtCash = 0,
    double debtMobile = 0,
  }) async {
    final current = _cashSessions[session.id];
    if (current == null || !current.isOpen) throw 'Cette caisse n’est pas ouverte.';
    await _change(() => _cashSessions[session.id] = current.close(
          at: DateTime.now(),
          salesCash: salesCash,
          salesMobile: salesMobile,
          expensesCash: expensesCash,
          debtCash: debtCash,
          debtMobile: debtMobile,
          counted: counted,
        ));
  }

  @override
  Future<void> reopenCashSession(CashSession session, UserProfile owner) async {
    final current = _cashSessions[session.id];
    if (current == null || current.isOpen) throw 'Cette caisse n’est pas fermée.';
    await _change(() => _cashSessions[session.id] = current.reopen(DateTime.now()));
  }

  @override
  Future<void> payDebt({required UserProfile seller, required Sale sale, required double amount, required PaymentMode mode}) async {
    _requireTill(seller);
    await _change(() => _payDebt(sale.id, seller.id, seller.name, amount, paymentModeKey(mode), DateTime.now()));
  }

  /// Même règle que functions/src/debt.ts : un versement ne dépasse pas ce qui reste à payer.
  void _payDebt(String saleId, String sellerId, String sellerName, double amount, String mode, DateTime date) {
    final s = _sales[saleId]!;
    final debt = s.sale.debt;
    final value = (amount * 100).round() / 100;
    final remaining = debt == null ? 0.0 : ((debt.amount - debt.paid) * 100).round() / 100;
    final reason = !s.sale.isOpenDebt
        ? 'Cette dette n’est plus ouverte.'
        : value <= 0
            ? 'Montant invalide.'
            : value > remaining + 0.001
                ? 'Le client ne doit plus que ${money(remaining)}.'
                : '';
    _debtPayments.add(DebtPayment(
      id: _id('versement'),
      saleId: saleId,
      shopId: s.sale.shopId,
      sellerId: sellerId,
      sellerName: sellerName,
      customerName: s.sale.customerName,
      amount: value,
      paymentMode: mode,
      status: reason.isEmpty ? 'applied' : 'rejected',
      reason: reason,
      createdAt: date,
    ));
    if (reason.isNotEmpty) return;
    final paid = ((debt!.paid + value) * 100).round() / 100;
    final settled = paid >= debt.amount - 0.001;
    _sales[saleId] = _DemoSale(
      s.sale.copyWith(
          debt: DebtInfo(amount: debt.amount, paid: paid, status: settled ? 'paid' : 'open', paidAt: settled ? date : null)),
      cost: s.cost,
      pieces: s.pieces,
    );
  }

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
    final lines = [for (final l in sale.lines) l.copyWith(unitCost: _products[l.productId]!.avgCost)];
    for (final l in sale.lines) {
      cost += l.qty * _products[l.productId]!.avgCost;
      pieces += l.qty;
      _move(switch (sale.type) { 'refund' => 'return', 'exchange' => 'exchange', _ => 'sale' }, sale.shopId,
          l.productId, -l.qty);
    }
    _sales[sale.id] = _DemoSale(sale.copyWith(lines: lines), cost: cost, pieces: pieces);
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
            _completeSale(s.copyWith(status: 'completed', debt: DebtInfo(amount: s.total, paid: 0, status: 'open')));
          } else {
            _sales[s.id] = _DemoSale(s.copyWith(status: 'rejected'));
          }
        } else if (approve && r.type == 'return') {
          _completeDecided(r, 'refund',
              [SaleLine(productId: p['productId'], name: p['productName'], qty: -(p['qty'] as int), unitPrice: p['unitPrice'])]);
        } else if (approve && r.type == 'exchange') {
          _completeDecided(r, 'exchange', [
            SaleLine(productId: p['inProductId'], name: p['inName'], qty: -(p['inQty'] as int), unitPrice: p['inPrice']),
            SaleLine(productId: p['outProductId'], name: p['outName'], qty: p['outQty'], unitPrice: p['outPrice']),
          ]);
        } else if (approve && r.type == 'cash_reopen') {
          final till = _cashSessions[p['sessionId']];
          if (till == null || till.isOpen) throw 'Cette caisse n’est pas fermée.';
          if (till.day != shopDay(DateTime.now())) throw 'Cette caisse n’est pas celle d’aujourd’hui.';
          _cashSessions[till.id] = till.reopen(DateTime.now());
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

  /// Même calcul que le serveur (functions/src/debt.ts, summarizeDebts).
  DebtSummary _debtSummary(DateTime from, DateTime to, String? shopId) {
    bool mine(String shop) => shopId == null || shop == shopId;
    final debts = _sales.values
        .map((s) => s.sale)
        .where((s) => s.paymentMode == 'debt' && s.isCompleted && s.debt != null && mine(s.shopId))
        .toList();
    final period = debts.where((s) => _within(s.createdAt!, from, to)).toList();
    final payments =
        _debtPayments.where((p) => p.status == 'applied' && mine(p.shopId) && _within(p.createdAt!, from, to)).toList();
    final open = debts.where((s) => s.debt!.status == 'open').toList();
    double sum<T>(Iterable<T> items, double Function(T) value) => items.fold(0, (a, x) => a + value(x));
    return DebtSummary(
      granted: sum(period, (s) => s.debt!.amount),
      grantedCount: period.length,
      grantedPaid: sum(period, (s) => min(s.debt!.paid, s.debt!.amount)),
      unpaid: sum(period, (s) => s.debt!.remaining),
      settledCount: period.where((s) => s.debt!.status == 'paid').length,
      repaid: sum(payments, (p) => p.amount),
      repaidCount: payments.length,
      outstanding: sum(open, (s) => s.debt!.remaining),
      outstandingCount: open.length,
    );
  }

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
      debts: _debtSummary(from, to, shopId),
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

  String _newCode() => Random().nextInt(1000000).toString().padLeft(6, '0');

  @override
  Future<String> createStaffUser({
    required String name,
    required String email,
    required String phone,
    required Role role,
    List<String> shopIds = const [],
  }) async {
    await _change(() =>
        _addUser(name, email, role, shopIds.firstOrNull, shopIds: shopIds, phone: phone, activated: false));
    return _newCode();
  }

  @override
  Future<String> setStaffEmail(String uid, String email) async {
    await _updateUser(uid, email: email);
    return _newCode();
  }

  @override
  Future<void> setManagerShops(String uid, List<String> shopIds) =>
      _updateUser(uid, shopId: () => shopIds.first, shopIds: shopIds);

  @override
  Future<void> openShop(String uid, String shopId) => setView(uid, Role.manager, shopId);

  @override
  Future<void> markNoticesSeen(String uid) => _updateUser(uid, noticesSeenAt: DateTime.now());

  @override
  Future<void> setCurrency(String uid, String currency) => _updateUser(uid, currency: currency);

  @override
  Future<String> resetActivationCode(String uid) async => _newCode();

  @override
  Future<void> activateAccount({required String email, required String code, required String password}) async =>
      throw UnsupportedError('Pas de connexion en mode test.');

  @override
  Future<void> updateMyProfile({
    required String lastName,
    required String middleName,
    required String firstName,
    required String phone,
  }) =>
      _updateUser(demoUserId, profile: (lastName: lastName, middleName: middleName, firstName: firstName, phone: phone));

  @override
  Future<void> setPunchCode(String code) {
    _myPunchCode = code;
    return _updateUser(demoUserId, hasPunchCode: true);
  }

  @override
  Future<String> linkPhone(String installId) async {
    await _updateUser(demoUserId, phoneLinked: true);
    return 'demo';
  }

  @override
  Future<void> unlinkPhone(String uid) => _updateUser(uid, phoneLinked: false);

  void _addUser(String name, String email, Role role, String? shopId,
      {String phone = '', List<String>? shopIds, List<String> permissions = const [], bool activated = true}) {
    _users.add(UserProfile(
      id: _id('compte'),
      name: name,
      email: email,
      phone: phone,
      role: role,
      shopId: shopId,
      homeShopId: shopId,
      shopIds: shopIds,
      active: true,
      permissions: permissions,
      activated: activated,
      profileDone: activated,
      hasPunchCode: activated,
      phoneLinked: activated && role == Role.seller,
      createdAt: activated ? null : DateTime.now(),
    ));
  }

  Future<void> _updateUser(
    String uid, {
    Role? role,
    Role? viewRole,
    String? Function()? shopId,
    List<String>? shopIds,
    String? email,
    DateTime? noticesSeenAt,
    bool? active,
    List<String>? permissions,
    ({String lastName, String middleName, String firstName, String phone})? profile,
    bool? hasPunchCode,
    bool? phoneLinked,
    String? currency,
  }) =>
      _change(() {
        final i = _users.indexWhere((u) => u.id == uid);
        final u = _users[i];
        final shop = shopId == null ? u.shopId : shopId();
        _users[i] = UserProfile(
          id: u.id,
          name: profile == null ? u.name : '${profile.firstName} ${profile.lastName}',
          email: email ?? u.email,
          phone: profile?.phone ?? u.phone,
          role: viewRole ?? role ?? u.role,
          realRole: role ?? u.realRole,
          shopId: shop,
          homeShopId: viewRole == null ? shop : u.homeShopId,
          shopIds: shopIds ?? (shopId == null ? u.shopIds : null),
          noticesSeenAt: noticesSeenAt ?? u.noticesSeenAt,
          active: active ?? u.active,
          permissions: permissions ?? u.permissions,
          lastName: profile?.lastName ?? u.lastName,
          middleName: profile?.middleName ?? u.middleName,
          firstName: profile?.firstName ?? u.firstName,
          activated: u.activated,
          profileDone: profile != null || u.profileDone,
          hasPunchCode: hasPunchCode ?? u.hasPunchCode,
          phoneLinked: phoneLinked ?? u.phoneLinked,
          createdAt: u.createdAt,
          currency: currency ?? u.currency,
        );
      });

  @override
  Future<void> setUserRole(String uid, Role role, List<String> shopIds) =>
      _updateUser(uid, role: role, shopId: () => shopIds.firstOrNull, shopIds: shopIds);

  @override
  Future<void> setView(String uid, Role role, String? shopId) =>
      _updateUser(uid, viewRole: role, shopId: () => shopRoles.contains(role) ? shopId : null);

  @override
  Future<void> deleteUser(String uid) => _change(() {
        _users.removeWhere((u) => u.id == uid);
        _userPhotos.remove(uid);
      });

  @override
  Future<void> setUserActive(String uid, bool active) => _updateUser(uid, active: active);

  @override
  Future<void> setManagerPermissions(String uid, List<String> permissions) =>
      _updateUser(uid, permissions: permissions);

  // ---------------------------------------------------------------- présences

  @override
  Stream<List<UserProfile>> shopUsers(String shopId) =>
      _watch(() => _users.where((u) => u.homeShopId == shopId).toList()..sort((a, b) => a.name.compareTo(b.name)));

  @override
  Stream<List<Attendance>> attendance(String from, String to, {String? uid, String? shopId}) =>
      _watch(() => _attendance.values
          .where((a) =>
              a.day.compareTo(from) >= 0 &&
              a.day.compareTo(to) < 0 &&
              (uid == null || a.uid == uid) &&
              (shopId == null || a.shopId == shopId))
          .toList());

  @override
  Stream<AttendanceSettings> attendanceSettings() => _watch(() => _attendanceSettings);

  @override
  Future<void> saveAttendanceSettings(AttendanceSettings s) => _change(() => _attendanceSettings = s);

  @override
  Stream<List<RejectedPunch>> rejectedPunches(DateTime since, {String? shopId}) =>
      _watch(() => _recent(_rejected.where((r) => shopId == null || r.shopId == shopId), (r) => r.at));

  @override
  Stream<PunchResult> punchResult(String id) => _watch(() => _punchResults[id] ?? const PunchResult());

  @override
  Stream<List<AttendanceTablet>> tablets({String? shopId}) =>
      _watch(() => _tablets.values.where((t) => shopId == null || t.shopId == shopId).toList());

  @override
  Future<void> disableTablet(String id) => _change(() => _tablets.remove(id));

  @override
  Future<({String tabletId, String secret})> registerTablet(String shopId, String name) async {
    final id = _id('tablette');
    await _change(() => _tablets[id] = AttendanceTablet(id: id, shopId: shopId, name: name, createdAt: DateTime.now()));
    return (tabletId: id, secret: 'demo');
  }

  @override
  Future<List<TeamMember>> tabletTeam(String tabletId, String secret) async => [
        for (final u in _users)
          // Le compte test y figure aussi, pour essayer son propre code.
          if (u.id == demoUserId ||
              (u.active && u.isStaff && u.homeShopId == (_me.shopId ?? _tablets[tabletId]?.shopId)))
            TeamMember(uid: u.id, name: u.name, hasPunchCode: u.hasPunchCode),
      ];

  @override
  Future<Uint8List?> punchPhoto(String id) async => _punchPhotos[id];

  @override
  Stream<Uint8List?> userPhoto(String uid) => _watch(() => _userPhotos[uid]);

  @override
  Future<void> saveUserPhoto(String uid, Uint8List photo) => _change(() => _userPhotos[uid] = photo);

  @override
  Future<String> saveShop(
      {String? id, required String name, required String city, String province = '', String territoire = ''}) async {
    final shopId = id ?? _id('boutique');
    await _change(() {
      final i = _shops.indexWhere((s) => s.id == shopId);
      final old = i < 0 ? null : _shops.removeAt(i);
      _shops
        ..add(old?.copyWith(name: name, city: city, province: province, territoire: territoire) ??
            Shop(id: shopId, name: name, city: city, province: province, territoire: territoire))
        ..sort((a, b) => a.name.compareTo(b.name));
    });
    return shopId;
  }

  @override
  Future<void> setShopLocation(Shop shop) => _change(() {
        final i = _shops.indexWhere((s) => s.id == shop.id);
        _shops[i] = shop.copyWith(name: _shops[i].name);
      });

  /// Mêmes règles que onPunchCreated, sans les signatures.
  @override
  String declarePunch(Punch p, {required String by, Uint8List? photo, void Function(Object error)? onError}) {
    final id = _id('pointage');
    final user = _users.firstWhere((u) => u.id == p.uid);
    final day = shopDay(p.at);
    final old = _attendance['${p.uid}_$day'];
    final arrival = p.type == PunchType.arrival;
    final shop = _shops.where((s) => s.id == p.shopId).firstOrNull;
    // Depuis son propre appareil : ni code ni périmètre, accepté puis vérifié (sauf position simulée).
    final reason = p.method == 'tablet' && p.code != (p.uid == demoUserId ? _myPunchCode : demoPunchCode)
        ? 'Code personnel incorrect.'
        : arrival && old?.checkIn != null
            ? 'Arrivée déjà pointée ce jour.'
            : !arrival && old?.checkOut != null
                ? 'Départ déjà pointé ce jour.'
                : p.browser
                    ? ((p.position?.mocked ?? false) ? positionRefusal(shop, p.position) : null)
                    : positionRefusal(shop, p.position);
    // Le mode test n'ouvre pas la caméra : on fait comme si la photo avait été prise.
    final flags = p.browser
        ? ownDevicePunchFlags(shop, p.position, hasPhoto: true)
        : [if (p.position == null) 'noGps', if (p.method != 'phone' && photo == null) 'noPhoto'];
    _change(() {
      if (photo != null) _punchPhotos[id] = photo;
      _punchResults[id] = PunchResult(accepted: reason == null, reason: reason ?? '', flags: flags);
      if (reason != null) {
        _rejected.add(RejectedPunch(
            id: id, userName: user.name, shopId: p.shopId, reason: reason, at: p.at, photoId: photo == null ? null : id));
        return;
      }
      final details = PunchDetails(method: p.method, distance: p.position == null ? null : 12, photoId: photo == null ? null : id);
      _attendance['${p.uid}_$day'] = Attendance(
        uid: p.uid,
        userName: user.name,
        shopId: p.shopId,
        day: day,
        checkIn: arrival ? p.at : old?.checkIn,
        checkOut: arrival ? old?.checkOut : p.at,
        arrival: arrival ? details : old?.arrival,
        departure: arrival ? old?.departure : details,
        lateMinutes: arrival ? lateMinutes(p.at, _attendanceSettings, p.shopId) : old?.lateMinutes ?? 0,
        flags: {...?old?.flags, ...flags}.toList(),
        reviewed: flags.isEmpty && (old?.reviewed ?? false),
        corrections: old?.corrections ?? const [],
      );
    });
    return id;
  }

  @override
  Future<void> correctAttendance({
    required String uid,
    required String day,
    required AttendanceStatus status,
    required String reason,
    String? checkIn,
    String? checkOut,
  }) =>
      _change(() {
        final old = _attendance['${uid}_$day'];
        final user = _users.firstWhere((u) => u.id == uid);
        final shopId = old?.shopId ?? user.homeShopId!;
        DateTime? time(String? t) => status != AttendanceStatus.present || t == null ? null : shopInstant(day, t);
        final arrival = time(checkIn);
        _attendance['${uid}_$day'] = Attendance(
          uid: uid,
          userName: user.name,
          shopId: shopId,
          day: day,
          status: status,
          checkIn: arrival,
          checkOut: time(checkOut),
          arrival: old?.arrival,
          departure: old?.departure,
          lateMinutes: arrival == null ? 0 : lateMinutes(arrival, _attendanceSettings, shopId),
          flags: old?.flags ?? const [],
          reviewed: true,
          corrections: [
            ...?old?.corrections,
            AttendanceCorrection(
              byName: _me.name,
              at: DateTime.now(),
              reason: reason,
              checkInBefore: old?.checkIn,
              checkOutBefore: old?.checkOut,
            ),
          ],
        );
      });

  void _seedAttendance(DateTime now, Random random) {
    DateTime day(int ago) => DateTime.utc(now.year, now.month, now.day - ago);
    _attendanceSettings = AttendanceSettings(startDay: dayKey(day(60)));
    _tablets['demo'] =
        AttendanceTablet(id: 'demo', shopId: 'kolwezi-centre', name: 'Tablette du comptoir', createdAt: day(60));
    for (final u in _users.where((u) => u.isStaff)) {
      for (var d = 60; d >= 0; d--) {
        final key = dayKey(day(d));
        if (!_attendanceSettings.isWorkingDay(key, u.homeShopId!) || (d > 0 && random.nextInt(14) == 0)) continue;
        if (d > 0 && random.nextInt(25) == 0) {
          _attendance['${u.id}_$key'] = Attendance(
              uid: u.id, userName: u.name, shopId: u.homeShopId!, day: key, status: AttendanceStatus.justified);
          continue;
        }
        final late = random.nextInt(7) == 0;
        final checkIn = shopInstant(key, '07:45').add(Duration(minutes: random.nextInt(20) + (late ? 35 : 0)));
        if (checkIn.isAfter(now)) continue;
        final checkOut = shopInstant(key, '17:00').add(Duration(minutes: random.nextInt(25)));
        final phone = u.phoneLinked;
        final far = d < 8 && random.nextInt(9) == 0;
        final details = PunchDetails(method: phone ? 'phone' : 'tablet', distance: far ? 840 : 5 + random.nextInt(40));
        _attendance['${u.id}_$key'] = Attendance(
          uid: u.id,
          userName: u.name,
          shopId: u.homeShopId!,
          day: key,
          checkIn: checkIn,
          checkOut: checkOut.isAfter(now) || random.nextInt(25) == 0 ? null : checkOut,
          arrival: details,
          departure: details,
          lateMinutes: lateMinutes(checkIn, _attendanceSettings, u.homeShopId!),
          flags: far ? const ['far'] : const [],
        );
      }
    }
    _rejected.add(RejectedPunch(
        id: _id('pointage'),
        userName: 'Sarah Kalenga',
        shopId: 'kolwezi-centre',
        reason: 'Code personnel incorrect.',
        at: now.subtract(const Duration(days: 1)),
        photoId: null));
  }

  // ---------------------------------------------------------------- données de départ

  void _seed(DateTime now) {
    final random = Random(7); // toujours les mêmes données
    final today = DateTime(now.year, now.month, now.day);
    DateTime daysAgo(int d, [int hour = 10]) {
      final date = DateTime(now.year, now.month, now.day - d, hour);
      return date.isAfter(now) ? now : date;
    }

    _shops.addAll(const [
      Shop(id: 'kananga', name: 'Kananga', city: 'Kananga', province: 'Kasaï-Central'),
      Shop(
          id: 'kolwezi-centre',
          name: 'Kolwezi Centre',
          province: 'Lualaba',
          city: 'Kolwezi',
          commune: 'Dilala',
          quartier: 'Centre-ville',
          avenue: 'Lumumba',
          numero: '12',
          lat: -10.7167,
          lng: 25.4667),
      Shop(id: 'kolwezi-manika', name: 'Kolwezi Manika', city: 'Kolwezi', province: 'Lualaba', commune: 'Manika'),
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
      hasPunchCode: true,
      phoneLinked: true,
    ));
    _addUser('Patrick Ilunga', 'gerant@exemple.com', Role.manager, 'kolwezi-centre',
        shopIds: ['kolwezi-centre', 'kolwezi-manika'], permissions: [ManagerPermission.dashboard, ManagerPermission.createProduct, ManagerPermission.attendance]);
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
    _addRequest('return', 'kolwezi-manika', 'Grâce Mwamba', 'Batterie 12V 7Ah × 1 · ${money(28)}',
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
      customerName: 'Garage Mutombo',
    );
    _sales[debt.id] = _DemoSale(debt);

    // Une dette déjà confirmée, en retard, avec un premier versement : à encaisser dans « Dettes clients ».
    final openDebt = Sale(
      id: _id('vente'),
      type: 'sale',
      shopId: 'kolwezi-centre',
      sellerId: '',
      sellerName: 'Joël Kabeya',
      lines: const [SaleLine(productId: 'pneu', name: 'Pneu arrière 3.00-18', qty: 2, unitPrice: 35, unitCost: 26)],
      total: 70,
      paymentMode: 'debt',
      status: 'completed',
      createdAt: daysAgo(9, 14),
      customerName: 'Moto-taxi Kasongo',
      customerPhone: '0991234567',
      dueDate: daysAgo(2),
      debt: const DebtInfo(amount: 70, paid: 0, status: 'open'),
    );
    _sales[openDebt.id] = _DemoSale(openDebt, cost: 52, pieces: 2);
    _payDebt(openDebt.id, '', 'Joël Kabeya', 20, 'cash', daysAgo(5, 16));
    _addRequest('debt', 'kolwezi-centre', 'Joël Kabeya', 'Garage Mutombo · ${money(64)}',
        {'saleId': debt.id, 'amount': 64.0, 'customer': {'name': 'Garage Mutombo', 'phone': ''}}, daysAgo(0, 11));
    _addRequest('manager_change', 'kolwezi-centre', 'Patrick Ilunga', 'Nouveau prix : Pneu arrière 3.00-18',
        {'action': 'setPrice', 'permission': ManagerPermission.setPrice, 'productId': 'pneu', 'price': 38.0}, daysAgo(1));

    // Une réduction et une correction de quantité, pour l'écran du propriétaire.
    final reduced = Sale(
      id: _id('vente'),
      type: 'sale',
      shopId: 'kolwezi-centre',
      sellerId: '',
      sellerName: 'Joël Kabeya',
      lines: const [
        SaleLine(productId: 'bougie', name: 'Bougie NGK C7HSA', qty: 20, unitPrice: 2.5, listPrice: 3, unitCost: 1.6),
      ],
      total: 50,
      paymentMode: 'cash',
      status: 'completed',
      createdAt: daysAgo(0, 10),
      discountTotal: 10,
      discountReason: 'Grande quantité',
    );
    _sales[reduced.id] = _DemoSale(reduced, cost: 32, pieces: 20);
    _movements.add((
      productId: 'chaine',
      movement: Movement(
        id: _id('mouvement'),
        type: 'adjustment',
        shopId: 'kolwezi-centre',
        qty: -2,
        createdAt: daysAgo(1, 17),
        productId: 'chaine',
        productName: 'Chaîne de distribution 428H',
        before: 36,
        after: 34,
        reason: 'Inventaire du soir',
        userName: 'Patrick Ilunga',
      ),
    ));

    _addDemanded('Carburateur PZ27', 'Moto · Haojue', 2, 'kolwezi-centre', 'Joël Kabeya');
    _addDemanded('Pare-brise tricycle', 'Tricycle · Bajaj RE', 1, 'kananga', 'Dieudonné Tshimanga');

    QtyLine line(String id, int qty) =>
        QtyLine(productId: id, name: _products[id]!.name, qty: qty, unitCost: _products[id]!.avgCost);
    OrderDraftLine draft(String id, int qty) =>
        OrderDraftLine(product: _products[id]!, qty: qty, unitCost: _products[id]!.avgCost);
    final charges = _charges.values.fold<double>(0, (s, c) => s + c.amount);
    final value = stockValueOf(_products.values, qtyByProductOf(_stock.values));
    _addOrder('Katanga Moto Pièces', ['kolwezi-centre'], [draft('pneu', 20), draft('cable', 30)], daysAgo(2),
        fees: 45, fixedCharges: charges, stockValue: value);
    _addOrder('Lubumbashi Import', ['kananga'], [draft('filtre-huile', 40)], daysAgo(12),
        fees: 0, fixedCharges: charges, stockValue: value, status: 'received');
    // Une commande répartie : chaque boutique réceptionne sa part.
    _addOrder('Kinshasa Pièces Auto', ['kolwezi-centre', 'kolwezi-manika', 'kananga'], [
      draft('bougie', 0).withSplit({'kolwezi-centre': 6, 'kolwezi-manika': 4, 'kananga': 2}),
      draft('filtre-air', 0).withSplit({'kolwezi-centre': 3, 'kananga': 2}),
    ], daysAgo(1), fees: 30, fixedCharges: charges, stockValue: value);
    _addTransfer('kolwezi-manika', 'kolwezi-centre', [line('cable', 5)], daysAgo(1));

    _computeAlerts(now);
    _seedAttendance(now, random);
  }
}

class _DemoSale {
  const _DemoSale(this.sale, {this.cost = 0, this.pieces = 0});
  final Sale sale;
  final double cost;
  final int pieces;
}

bool _within(DateTime d, DateTime from, DateTime to) => !d.isBefore(from) && d.isBefore(to);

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
