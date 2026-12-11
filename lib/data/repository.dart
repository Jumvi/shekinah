import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../core/config.dart';
import '../core/format.dart';
import '../models/models.dart';
import 'server.dart';

/// Accès aux données. Les écritures sensibles (stock, coût moyen, décisions)
/// sont faites par les Cloud Functions : l'application déclare, le serveur applique.
class Repository {
  Repository(this.db, this.functions);

  final FirebaseFirestore db;
  final FirebaseFunctions functions;

  CollectionReference<Map<String, dynamic>> _c(String name) => db.collection(name);

  List<T> _list<T>(QuerySnapshot<Map<String, dynamic>> s, T Function(Doc) f) => s.docs.map(f).toList();

  // ---------------------------------------------------------------- lectures

  Stream<UserProfile?> profile(String uid) =>
      _c('users').doc(uid).snapshots().map((d) => d.exists ? UserProfile.fromDoc(d) : null);

  Stream<List<Shop>> shops() => _c('shops').orderBy('name').snapshots().map((s) => _list(s, Shop.fromDoc));

  Stream<AppSettings> settings() => _c('settings')
      .doc('app')
      .snapshots()
      .map((d) => AppSettings.fromMap(d.data(), defaultUsdToCdf));

  Stream<Catalog> catalog() => _c('settings').doc('catalog').snapshots().map((d) => Catalog.fromMap(d.data()));

  Stream<List<Product>> products() => _c('products')
      .where('active', isEqualTo: true)
      .snapshots()
      .map((s) => _list(s, Product.fromDoc)..sort((a, b) => a.name.compareTo(b.name)));

  Stream<Product?> product(String id) =>
      _c('products').doc(id).snapshots().map((d) => d.exists ? Product.fromDoc(d) : null);

  Stream<List<StockLevel>> stock({String? shopId}) {
    final q = shopId == null ? _c('stock') : _c('stock').where('shopId', isEqualTo: shopId);
    return q.snapshots().map((s) => _list(s, StockLevel.fromDoc));
  }

  Stream<List<StockLevel>> stockForProduct(String productId) =>
      _c('stock').where('productId', isEqualTo: productId).snapshots().map((s) => _list(s, StockLevel.fromDoc));

  Stream<List<Movement>> movements(String productId) => _c('movements')
      .where('productId', isEqualTo: productId)
      .orderBy('createdAt', descending: true)
      .limit(20)
      .snapshots()
      .map((s) => _list(s, Movement.fromDoc));

  Stream<List<StockAlert>> stockAlerts() =>
      _c('stockAlerts').snapshots().map((s) => _list(s, StockAlert.fromDoc)
        ..sort((a, b) => (a.daysLeft ?? 0).compareTo(b.daysLeft ?? 0)));

  Stream<List<Expense>> expenses(DateTime from, DateTime to) => _c('expenses')
      .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
      .where('date', isLessThan: Timestamp.fromDate(to))
      .orderBy('date', descending: true)
      .snapshots()
      .map((s) => _list(s, Expense.fromDoc));

  Stream<List<Expense>> myExpensesSince(String uid, DateTime since) => _c('expenses')
      .where('createdBy', isEqualTo: uid)
      .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
      .snapshots()
      .map((s) => _list(s, Expense.fromDoc));

  Stream<List<Sale>> mySalesSince(String shopId, String uid, DateTime since) => _c('sales')
      .where('shopId', isEqualTo: shopId)
      .where('sellerId', isEqualTo: uid)
      .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
      .snapshots()
      .map((s) => _list(s, Sale.fromDoc));

  Stream<List<AppRequest>> pendingRequests() => _c('requests')
      .where('status', isEqualTo: 'pending')
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((s) => _list(s, AppRequest.fromDoc));

  Stream<List<AppRequest>> myRequests(String uid) => _c('requests')
      .where('createdBy', isEqualTo: uid)
      .orderBy('createdAt', descending: true)
      .limit(30)
      .snapshots()
      .map((s) => _list(s, AppRequest.fromDoc));

  Stream<List<UserProfile>> users() =>
      _c('users').orderBy('name').snapshots().map((s) => _list(s, UserProfile.fromDoc));

  Stream<List<FixedCharge>> fixedCharges() =>
      _c('fixedCharges').orderBy('label').snapshots().map((s) => _list(s, FixedCharge.fromDoc));

  Stream<List<DemandedProduct>> openDemandedProducts() => _c('demandedProducts')
      .where('status', isEqualTo: 'open')
      .snapshots()
      .map((s) => _list(s, DemandedProduct.fromDoc));

  Stream<List<SupplierOrder>> supplierOrders() => _c('supplierOrders')
      .orderBy('createdAt', descending: true)
      .limit(50)
      .snapshots()
      .map((s) => _list(s, SupplierOrder.fromDoc));

  Stream<List<SupplierOrder>> pendingOrdersFor(String shopId) => _c('supplierOrders')
      .where('destShopId', isEqualTo: shopId)
      .where('status', isEqualTo: 'sent')
      .snapshots()
      .map((s) => _list(s, SupplierOrder.fromDoc));

  Stream<List<Transfer>> incomingTransfers(String shopId) => _c('transfers')
      .where('toShopId', isEqualTo: shopId)
      .where('status', isEqualTo: 'sent')
      .snapshots()
      .map((s) => _list(s, Transfer.fromDoc));

  // ---------------------------------------------------------------- écritures

  Future<void> addExpense({
    required UserProfile by,
    required double amount,
    required String category,
    required String? shopId,
    required String note,
    required DateTime date,
  }) {
    return _c('expenses').add({
      'amount': amount,
      'category': category,
      'shopId': shopId,
      'source': by.isOwner ? 'owner' : 'cash',
      'note': note,
      'date': Timestamp.fromDate(date),
      'createdBy': by.id,
      'createdByName': by.name,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> setUsdToCdf(double rate) =>
      _c('settings').doc('app').set({'usdToCdf': rate}, SetOptions(merge: true));

  Future<void> addCatalogItem(String field, String value) => _c('settings').doc('catalog').set({
        field: FieldValue.arrayUnion([value.trim()]),
      }, SetOptions(merge: true));

  /// Produit et photo sont enregistrés ensemble, ou pas du tout.
  Future<String> createProduct(Product p, {Uint8List? photo}) async {
    final ref = _c('products').doc();
    final batch = db.batch();
    batch.set(ref, {
      ...p.toNewDocument(),
      if (photo != null) 'photoUrl': '$firestorePhotoPrefix${ref.id}',
    });
    if (photo != null) batch.set(_c('productPhotos').doc(ref.id), {'data': Blob(photo)});
    await batch.commit();
    return ref.id;
  }

  /// Photo rangée dans Firestore. Elle ne change jamais : la copie de l'appareil suffit.
  Future<Uint8List?> productPhoto(String productId) async {
    final ref = _c('productPhotos').doc(productId);
    Doc doc;
    try {
      doc = await ref.get(const GetOptions(source: Source.cache));
      if (!doc.exists) doc = await ref.get();
    } on FirebaseException {
      doc = await ref.get();
    }
    return (doc.data()?['data'] as Blob?)?.bytes;
  }

  Future<void> setPrice(String productId, double price) =>
      _c('products').doc(productId).update({'price': price, 'updatedAt': FieldValue.serverTimestamp()});

  /// Une vente payée est appliquée au stock par le serveur ; une dette attend le propriétaire.
  Future<String> createSale({
    required UserProfile seller,
    required List<SaleLine> lines,
    required PaymentMode mode,
    String? customerName,
    String? customerPhone,
    DateTime? dueDate,
  }) async {
    final ref = _c('sales').doc();
    await ref.set({
      'type': 'sale',
      'shopId': seller.shopId,
      'sellerId': seller.id,
      'sellerName': seller.name,
      'lines': lines.map((l) => l.toMap()).toList(),
      'total': lines.fold<double>(0, (s, l) => s + l.total),
      'paymentMode': paymentModeKey(mode),
      'status': mode == PaymentMode.debt ? 'pending_debt' : 'completed',
      'customer': (customerName?.isNotEmpty ?? false) || (customerPhone?.isNotEmpty ?? false)
          ? {'name': customerName ?? '', 'phone': customerPhone ?? ''}
          : null,
      if (dueDate != null) 'dueDate': Timestamp.fromDate(dueDate),
      'stockApplied': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
    wakeServer();
    return ref.id;
  }

  Future<void> createRequest({
    required UserProfile by,
    required String type,
    required String summary,
    required Map<String, dynamic> payload,
  }) {
    return _c('requests').add({
      'type': type,
      'status': 'pending',
      'shopId': by.shopId,
      'createdBy': by.id,
      'createdByName': by.name,
      'summary': summary,
      'payload': payload,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> addDemandedProduct({
    required UserProfile by,
    required String name,
    required String details,
    required int qty,
    String? customer,
  }) {
    return _c('demandedProducts').add({
      'name': name,
      'details': details,
      'qty': qty,
      'customer': customer,
      'shopId': by.shopId,
      'createdBy': by.id,
      'createdByName': by.name,
      'status': 'open',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> addCustomerOrder({
    required UserProfile by,
    required String item,
    required int qty,
    required String customerName,
    required String customerPhone,
    required double deposit,
  }) {
    return _c('customerOrders').add({
      'item': item,
      'qty': qty,
      'customerName': customerName,
      'customerPhone': customerPhone,
      'deposit': deposit,
      'shopId': by.shopId,
      'createdBy': by.id,
      'createdByName': by.name,
      'status': 'open',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> createSupplierOrder({
    required String supplier,
    required String destShopId,
    required List<QtyLine> lines,
    required List<String> demandedIds,
    required String uid,
    List<Map<String, dynamic>> extraItems = const [],
  }) async {
    final batch = db.batch();
    batch.set(_c('supplierOrders').doc(), {
      'supplier': supplier,
      'destShopId': destShopId,
      'lines': lines.map((l) => l.toMap()).toList(),
      // Pièces demandées par des clients mais absentes du catalogue.
      'extraItems': extraItems,
      'status': 'sent',
      'createdBy': uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    for (final id in demandedIds) {
      batch.update(_c('demandedProducts').doc(id), {'status': 'ordered'});
    }
    await batch.commit();
  }

  Future<void> createStockEntry({
    required String shopId,
    required String uid,
    required List<QtyLine> lines,
    String? supplierOrderId,
  }) async {
    await _c('stockEntries').add({
      'shopId': shopId,
      'lines': lines.map((l) => l.toMap()).toList(),
      'supplierOrderId': supplierOrderId,
      'createdBy': uid,
      'applied': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
    wakeServer();
  }

  Future<void> createTransfer({
    required String fromShopId,
    required String toShopId,
    required String uid,
    required List<QtyLine> lines,
  }) async {
    await _c('transfers').add({
      'fromShopId': fromShopId,
      'toShopId': toShopId,
      'lines': lines.map((l) => l.toMap()).toList(),
      'status': 'sent',
      'createdBy': uid,
      'outApplied': false,
      'inApplied': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
    wakeServer();
  }

  Future<void> receiveTransfer(String transferId, String uid) async {
    await _c('transfers').doc(transferId).update({
      'status': 'received',
      'receivedBy': uid,
      'receivedAt': FieldValue.serverTimestamp(),
    });
    wakeServer();
  }

  Future<void> createDamage({
    required String shopId,
    required String uid,
    required String productId,
    required int qty,
    required String reason,
  }) async {
    await _c('damages').add({
      'shopId': shopId,
      'productId': productId,
      'qty': qty,
      'reason': reason,
      'createdBy': uid,
      'applied': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
    wakeServer();
  }

  Future<void> closeCashSession({
    required UserProfile seller,
    required double salesCash,
    required double salesMobile,
    required double expensesCash,
    required double counted,
  }) {
    final expected = salesCash - expensesCash;
    return _c('cashSessions').add({
      'shopId': seller.shopId,
      'sellerId': seller.id,
      'sellerName': seller.name,
      'day': monthKey(DateTime.now()) + '-${DateTime.now().day.toString().padLeft(2, '0')}',
      'salesCash': salesCash,
      'salesMobile': salesMobile,
      'expensesCash': expensesCash,
      'expected': expected,
      'counted': counted,
      'gap': counted - expected,
      'closedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> saveFixedCharge({
    String? id,
    required String label,
    required String kind,
    required double amount,
    required String? shopId,
  }) {
    final ref = id == null ? _c('fixedCharges').doc() : _c('fixedCharges').doc(id);
    return ref.set({'label': label, 'kind': kind, 'amount': amount, 'shopId': shopId}, SetOptions(merge: true));
  }

  /// Payer une charge fixe crée la dépense correspondante dans le même lot.
  Future<void> payFixedCharge(FixedCharge charge, String month, UserProfile owner) async {
    final batch = db.batch();
    batch.update(_c('fixedCharges').doc(charge.id), {
      'paidMonths': FieldValue.arrayUnion([month]),
    });
    batch.set(_c('expenses').doc(), {
      'amount': charge.amount,
      'category': charge.kindLabel,
      'shopId': charge.shopId,
      'source': 'fixed',
      'note': '${charge.label} · $month',
      'date': Timestamp.now(),
      'createdBy': owner.id,
      'createdByName': owner.name,
      'createdAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

  // ---------------------------------------------------------------- fonctions serveur

  Future<Map<String, dynamic>> _call(String name, Map<String, dynamic> data) async {
    final result = await serverFunction(functions, name).call<dynamic>(data);
    final d = result.data;
    return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
  }

  Future<ProfitReport> profitReport({required DateTime from, required DateTime to, String? shopId}) async {
    final data = await _call('profitReport', {
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
      'shopId': shopId,
    });
    return ProfitReport.fromMap(data);
  }

  Future<void> decideRequest(String requestId, {required bool approve, String? note}) =>
      _call('decideRequest', {'requestId': requestId, 'approve': approve, 'note': note});

  Future<void> createStaffUser({
    required String name,
    required String email,
    required String password,
    required String phone,
    required Role role,
    String? shopId,
  }) =>
      _call('createStaffUser', {
        'name': name,
        'email': email,
        'password': password,
        'phone': phone,
        'role': role.name,
        'shopId': shopId,
      });

  /// Super admin : changer le rôle et la boutique d'un compte.
  Future<void> setUserRole(String uid, Role role, String? shopId) =>
      _call('setUserRole', {'uid': uid, 'role': role.name, 'shopId': shopId});

  /// Super admin : choisir le rôle (et la boutique) dans lequel il voit et agit.
  Future<void> setView(String uid, Role role, String? shopId) =>
      _c('users').doc(uid).update({'viewRole': role.name, 'viewShopId': shopRoles.contains(role) ? shopId : null});

  Future<void> setUserActive(String uid, bool active) => _call('setUserActive', {'uid': uid, 'active': active});

  Future<void> setManagerPermissions(String uid, List<String> permissions) =>
      _call('setManagerPermissions', {'uid': uid, 'permissions': permissions});

  Future<void> refreshStockAlerts() => _call('refreshStockAlerts', {});
}
