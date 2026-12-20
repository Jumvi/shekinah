import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../core/attendance.dart';
import '../core/config.dart';
import '../core/discount.dart';
import '../models/models.dart';
import 'server.dart';

/// Accès aux données. Les écritures sensibles (stock, coût moyen, décisions)
/// sont faites par les Cloud Functions : l'application déclare, le serveur applique.
/// Caisse du jour à laquelle se rattache une vente, une dépense ou un encaissement d'un vendeur ;
/// null pour les autres rôles, qui n'ont pas de caisse.
String? cashSessionIdOf(UserProfile by) =>
    by.role == Role.seller ? CashSession.idFor(by.id, shopDay(DateTime.now())) : null;

class Repository {
  Repository(this.db, this.functions);

  final FirebaseFirestore db;
  final FirebaseFunctions functions;

  CollectionReference<Map<String, dynamic>> _c(String name) => db.collection(name);

  List<T> _list<T>(QuerySnapshot<Map<String, dynamic>> s, T Function(Doc) f) => s.docs.map(f).toList();

  /// Un gérant ne lit que sa boutique (voir firestore.rules) ; null = toutes, pour le propriétaire.
  Query<Map<String, dynamic>> _inShop(Query<Map<String, dynamic>> q, String? shopId, [String field = 'shopId']) =>
      shopId == null ? q : q.where(field, isEqualTo: shopId);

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

  /// [shopId] est obligatoire hors du propriétaire : les règles limitent chacun à sa boutique.
  Stream<List<Movement>> movements(String productId, {String? shopId}) {
    Query<Map<String, dynamic>> q = _c('movements').where('productId', isEqualTo: productId);
    if (shopId != null) q = q.where('shopId', isEqualTo: shopId);
    return q
        .orderBy('createdAt', descending: true)
        .limit(20)
        .snapshots()
        .map((s) => _list(s, Movement.fromDoc));
  }

  /// Dernières ventes avec réduction, pour le propriétaire.
  Stream<List<Sale>> discountedSales({String? shopId}) => _inShop(_c('sales'), shopId)
      .where('hasDiscount', isEqualTo: true)
      .orderBy('createdAt', descending: true)
      .limit(100)
      .snapshots()
      .map((s) => _list(s, Sale.fromDoc));

  /// Dettes confirmées pas encore soldées : d'une boutique, ou de toutes pour le propriétaire.
  Stream<List<Sale>> openDebts(String? shopId) {
    Query<Map<String, dynamic>> q = _c('sales').where('paymentMode', isEqualTo: 'debt').where('debt.status', isEqualTo: 'open');
    if (shopId != null) q = q.where('shopId', isEqualTo: shopId);
    return q.snapshots().map((s) => _list(s, Sale.fromDoc)
      ..sort((a, b) => (a.createdAt ?? DateTime.now()).compareTo(b.createdAt ?? DateTime.now())));
  }

  /// Historique : dettes accordées entre deux dates (soldées ou non), les plus récentes d'abord.
  Stream<List<Sale>> debtSales(DateTime from, DateTime to, {String? shopId}) {
    Query<Map<String, dynamic>> q = _c('sales').where('paymentMode', isEqualTo: 'debt');
    if (shopId != null) q = q.where('shopId', isEqualTo: shopId);
    return q
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('createdAt', isLessThan: Timestamp.fromDate(to))
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((s) => _list(s, Sale.fromDoc).where((x) => x.isCompleted && x.debt != null).toList());
  }

  /// Historique : versements reçus entre deux dates, les plus récents d'abord.
  Stream<List<DebtPayment>> debtPaymentsBetween(DateTime from, DateTime to, {String? shopId}) =>
      _inShop(_c('debtPayments'), shopId)
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
          .where('createdAt', isLessThan: Timestamp.fromDate(to))
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((s) => _list(s, DebtPayment.fromDoc));

  Stream<Sale?> sale(String id) => _c('sales').doc(id).snapshots().map((d) => d.exists ? Sale.fromDoc(d) : null);

  /// Versements sur une dette, du plus ancien au plus récent.
  Stream<List<DebtPayment>> debtPayments(String shopId, String saleId) => _c('debtPayments')
      .where('shopId', isEqualTo: shopId)
      .where('saleId', isEqualTo: saleId)
      .snapshots()
      .map((s) => _list(s, DebtPayment.fromDoc)
        ..sort((a, b) => (a.createdAt ?? DateTime.now()).compareTo(b.createdAt ?? DateTime.now())));

  Stream<List<DebtPayment>> myDebtPaymentsSince(String shopId, String uid, DateTime since) => _c('debtPayments')
      .where('shopId', isEqualTo: shopId)
      .where('sellerId', isEqualTo: uid)
      .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
      .snapshots()
      .map((s) => _list(s, DebtPayment.fromDoc));

  /// Derniers remboursements, pour le propriétaire.
  Stream<List<DebtPayment>> recentDebtPayments({String? shopId}) => _inShop(_c('debtPayments'), shopId)
      .orderBy('createdAt', descending: true)
      .limit(100)
      .snapshots()
      .map((s) => _list(s, DebtPayment.fromDoc));

  /// Dernières corrections de quantité, pour le propriétaire.
  Stream<List<Movement>> stockCorrections({String? shopId}) => _inShop(_c('movements'), shopId)
      .where('type', isEqualTo: 'adjustment')
      .orderBy('createdAt', descending: true)
      .limit(100)
      .snapshots()
      .map((s) => _list(s, Movement.fromDoc));

  Stream<List<StockAlert>> stockAlerts() =>
      _c('stockAlerts').snapshots().map((s) => _list(s, StockAlert.fromDoc)
        ..sort((a, b) => (a.daysLeft ?? 0).compareTo(b.daysLeft ?? 0)));

  Stream<List<Expense>> expenses(DateTime from, DateTime to, {String? shopId}) => _inShop(_c('expenses'), shopId)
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

  Stream<List<AppRequest>> pendingRequests({String? shopId}) => _inShop(_c('requests'), shopId)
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

  Stream<List<UserProfile>> users({String? shopId}) => _inShop(_c('users'), shopId)
      .snapshots()
      .map((s) => _list(s, UserProfile.fromDoc)..sort((a, b) => a.name.compareTo(b.name)));

  Stream<List<FixedCharge>> fixedCharges({String? shopId}) => _inShop(_c('fixedCharges'), shopId)
      .snapshots()
      .map((s) => _list(s, FixedCharge.fromDoc)..sort((a, b) => a.label.compareTo(b.label)));

  Stream<List<DemandedProduct>> openDemandedProducts() => _c('demandedProducts')
      .where('status', isEqualTo: 'open')
      .snapshots()
      .map((s) => _list(s, DemandedProduct.fromDoc));

  /// Dernières commandes : toutes, ou celles qu'une boutique reçoit (gérant).
  Stream<List<SupplierOrder>> supplierOrders({String? shopId}) {
    Stream<List<SupplierOrder>> query(Query<Map<String, dynamic>> q) => q
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .map((s) => _list(s, SupplierOrder.fromDoc));
    if (shopId == null) return query(_c('supplierOrders'));
    // Les commandes d'avant la répartition n'ont que `destShopId`.
    return _mergeById(
      query(_c('supplierOrders').where('destShopIds', arrayContains: shopId)),
      query(_c('supplierOrders').where('destShopId', isEqualTo: shopId)),
      (o) => o.id,
    ).map((l) => l..sort((a, b) => (b.createdAt ?? DateTime.now()).compareTo(a.createdAt ?? DateTime.now())));
  }

  /// Bénéfice prévu de chaque commande. Absent des commandes d'avant cette fonction.
  Stream<Map<String, OrderEstimate>> supplierOrderEstimates({String? shopId}) => (shopId == null
          ? _c('supplierOrderEstimates')
          : _c('supplierOrderEstimates').where('shopIds', arrayContains: shopId))
      .orderBy('createdAt', descending: true)
      .limit(50)
      .snapshots()
      .map((s) => {for (final e in _list(s, OrderEstimate.fromDoc)) e.orderId: e});

  /// Commandes dont la boutique n'a pas encore réceptionné sa part.
  Stream<List<SupplierOrder>> pendingOrdersFor(String shopId) {
    // Les commandes d'avant la répartition n'ont que `destShopId`.
    Stream<List<SupplierOrder>> query(Query<Map<String, dynamic>> q) =>
        q.where('status', isEqualTo: 'sent').snapshots().map((s) => _list(s, SupplierOrder.fromDoc));
    return _mergeById(
      query(_c('supplierOrders').where('destShopIds', arrayContains: shopId)),
      query(_c('supplierOrders').where('destShopId', isEqualTo: shopId)),
      (o) => o.id,
    ).map((list) => list.where((o) => !o.isReceivedBy(shopId)).toList());
  }

  /// Deux listes réunies, sans doublon ; rien n'est émis avant d'avoir les deux.
  static Stream<List<T>> _mergeById<T>(Stream<List<T>> a, Stream<List<T>> b, String Function(T) id) {
    late final StreamController<List<T>> out;
    List<T>? la, lb;
    StreamSubscription<List<T>>? sa, sb;
    void emit() {
      if (la != null && lb != null) out.add({for (final x in [...la!, ...lb!]) id(x): x}.values.toList());
    }

    out = StreamController<List<T>>(
      onListen: () {
        sa = a.listen((v) {
          la = v;
          emit();
        }, onError: out.addError);
        sb = b.listen((v) {
          lb = v;
          emit();
        }, onError: out.addError);
      },
      onCancel: () async {
        await sa?.cancel();
        await sb?.cancel();
      },
    );
    return out.stream;
  }

  Stream<List<Transfer>> incomingTransfers(String shopId) => _c('transfers')
      .where('toShopId', isEqualTo: shopId)
      .where('status', isEqualTo: 'sent')
      .snapshots()
      .map((s) => _list(s, Transfer.fromDoc));

  /// Équipe d'une boutique, pour un gérant autorisé (le propriétaire lit [users]).
  Stream<List<UserProfile>> shopUsers(String shopId) => _c('users')
      .where('shopId', isEqualTo: shopId)
      .snapshots()
      .map((s) => _list(s, UserProfile.fromDoc)..sort((a, b) => a.name.compareTo(b.name)));

  /// Présences du jour [from] inclus au jour [to] exclu, d'une personne ou d'une boutique.
  Stream<List<Attendance>> attendance(String from, String to, {String? uid, String? shopId}) {
    Query<Map<String, dynamic>> q = _c('attendance');
    if (uid != null) q = q.where('uid', isEqualTo: uid);
    if (shopId != null) q = q.where('shopId', isEqualTo: shopId);
    return q
        .where('day', isGreaterThanOrEqualTo: from)
        .where('day', isLessThan: to)
        .snapshots()
        .map((s) => _list(s, Attendance.fromDoc));
  }

  Stream<AttendanceSettings> attendanceSettings() =>
      _c('settings').doc('attendance').snapshots().map((d) => AttendanceSettings.fromMap(d.data()));

  Stream<List<RejectedPunch>> rejectedPunches(DateTime since, {String? shopId}) {
    Query<Map<String, dynamic>> q = _c('attendancePunches').where('result', isEqualTo: 'rejected');
    if (shopId != null) q = q.where('shopId', isEqualTo: shopId);
    return q
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .map((s) => _list(s, RejectedPunch.fromDoc));
  }

  Stream<PunchResult> punchResult(String id) =>
      _c('attendancePunches').doc(id).snapshots().map(PunchResult.fromDoc);

  Stream<List<AttendanceTablet>> tablets({String? shopId}) => _inShop(_c('attendanceDevices'), shopId)
      .where('active', isEqualTo: true)
      .snapshots()
      .map((s) => _list(s, AttendanceTablet.fromDoc)..sort((a, b) => a.name.compareTo(b.name)));

  Future<Uint8List?> punchPhoto(String id) async =>
      ((await _c('punchPhotos').doc(id).get()).data()?['data'] as Blob?)?.bytes;

  Stream<Uint8List?> userPhoto(String uid) =>
      _c('userPhotos').doc(uid).snapshots().map((d) => (d.data()?['data'] as Blob?)?.bytes);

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
      if (cashSessionIdOf(by) case final till?) 'cashSessionId': till,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  /// Corriger le montant ou la note d'une dépense (pas une charge fixe payée).
  Future<void> updateExpense(Expense e, {required double amount, required String note}) =>
      _c('expenses').doc(e.id).update({'amount': amount, 'note': note, 'updatedAt': FieldValue.serverTimestamp()});

  Future<void> deleteExpense(Expense e) => _c('expenses').doc(e.id).delete();

  Future<void> setUsdToCdf(double rate) =>
      _c('settings').doc('app').set({'usdToCdf': rate}, SetOptions(merge: true));

  Future<void> addCatalogItem(String field, String value) => _c('settings').doc('catalog').set({
        field: FieldValue.arrayUnion([value.trim()]),
      }, SetOptions(merge: true));

  /// Produit et photo sont enregistrés ensemble, ou pas du tout.
  Future<String> createProduct(Product p, {Uint8List? photo}) async {
    final batch = db.batch();
    final id = _addProduct(batch, p, photo);
    await batch.commit();
    return id;
  }

  String _addProduct(WriteBatch batch, Product p, Uint8List? photo) {
    final ref = _c('products').doc();
    batch.set(ref, {
      ...p.toNewDocument(),
      if (photo != null) 'photoUrl': '$firestorePhotoPrefix${ref.id}',
    });
    if (photo != null) batch.set(_c('productPhotos').doc(ref.id), {'data': Blob(photo)});
    return ref.id;
  }

  /// Catalogue de départ : ajoute les pièces absentes (même nom, marque et engin), stock à 0,
  /// et complète les listes engins, marques et catégories.
  Future<ImportResult> importStarterProducts(List<Product> parts) async {
    final existing = await _c('products').get();
    final known = {for (final d in existing.docs) productKey(Product.fromDoc(d))};
    final toAdd = [for (final p in parts) if (known.add(productKey(p))) p];
    for (var i = 0; i < toAdd.length; i += 400) {
      final batch = db.batch();
      for (final p in toAdd.skip(i).take(400)) {
        _addProduct(batch, p, null);
      }
      await batch.commit();
    }
    if (toAdd.isNotEmpty) {
      await _c('settings').doc('catalog').set({
        'engines': FieldValue.arrayUnion(toAdd.map((p) => p.engine).toSet().toList()),
        'brands': FieldValue.arrayUnion(toAdd.map((p) => p.brand).toSet().toList()),
        'categories': FieldValue.arrayUnion(toAdd.map((p) => p.category).toSet().toList()),
      }, SetOptions(merge: true));
    }
    return (added: toAdd.length, skipped: parts.length - toAdd.length);
  }

  /// Une nouvelle photo prend un nouvel identifiant : les copies gardées sur les appareils restent justes.
  Future<void> setProductPhoto(Product p, Uint8List photo) async {
    final batch = db.batch();
    final id = '${p.id}_${DateTime.now().millisecondsSinceEpoch}';
    batch.set(_c('productPhotos').doc(id), {'data': Blob(photo)});
    batch.update(_c('products').doc(p.id),
        {'photoUrl': '$firestorePhotoPrefix$id', 'updatedAt': FieldValue.serverTimestamp()});
    final old = p.photoUrl;
    if (old != null && old.startsWith(firestorePhotoPrefix)) {
      batch.delete(_c('productPhotos').doc(old.substring(firestorePhotoPrefix.length)));
    }
    await batch.commit();
  }

  /// Photo rangée dans Firestore. Elle ne change jamais : la copie de l'appareil suffit.
  Future<Uint8List?> productPhoto(String photoId) async {
    final ref = _c('productPhotos').doc(photoId);
    Doc doc;
    try {
      doc = await ref.get(const GetOptions(source: Source.cache));
      if (!doc.exists) doc = await ref.get();
    } on FirebaseException {
      doc = await ref.get();
    }
    return (doc.data()?['data'] as Blob?)?.bytes;
  }

  /// Fiche produit modifiée : nom, référence, engin, marque, catégorie ; prix et photo s'ils changent.
  /// Trois écritures séparées, car le gérant n'a souvent le droit que sur une partie (voir firestore.rules).
  Future<void> updateProduct(Product before, Product after, {Uint8List? photo}) async {
    final info = {
      if (after.name != before.name) 'name': after.name,
      if (after.reference != before.reference) 'reference': after.reference,
      if (after.engine != before.engine) 'engine': after.engine,
      if (after.brand != before.brand) 'brand': after.brand,
      if (after.category != before.category) 'category': after.category,
    };
    if (info.isNotEmpty) {
      await _c('products').doc(before.id).update({...info, 'updatedAt': FieldValue.serverTimestamp()});
    }
    if (after.price != before.price) await setPrice(before.id, after.price);
    if (photo != null) await setProductPhoto(before, photo);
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
    String? discountReason,
  }) async {
    final ref = _c('sales').doc();
    final discount = declaredDiscount(lines);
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
      'hasDiscount': discount > 0,
      if (discount > 0) ...{'discountTotal': discount, 'discountReason': discountReason ?? ''},
      'stockApplied': false,
      if (cashSessionIdOf(seller) case final till?) 'cashSessionId': till,
      'createdAt': FieldValue.serverTimestamp(),
    });
    wakeServer();
    return ref.id;
  }

  /// Le client rembourse tout ou partie de sa dette ; le serveur l'applique à la vente.
  Future<void> payDebt({required UserProfile seller, required Sale sale, required double amount, required PaymentMode mode}) async {
    await _c('debtPayments').add({
      'saleId': sale.id,
      'shopId': sale.shopId,
      'sellerId': seller.id,
      'sellerName': seller.name,
      'customerName': sale.customerName,
      'amount': amount,
      'paymentMode': paymentModeKey(mode),
      'applied': false,
      if (cashSessionIdOf(seller) case final till?) 'cashSessionId': till,
      'createdAt': FieldValue.serverTimestamp(),
    });
    wakeServer();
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

  /// En un seul lot : nouveaux produits du catalogue, commande, estimation du bénéfice
  /// et demandes de clients servies.
  Future<void> createSupplierOrder({
    required String supplier,
    required List<String> destShopIds,
    required List<OrderDraftLine> lines,
    required double fees,
    required double fixedCharges,
    required double stockValue,
    required String uid,
  }) async {
    final batch = db.batch();
    final order = _c('supplierOrders').doc();
    final orderLines = <QtyLine>[];
    for (final l in lines) {
      var productId = l.product.id;
      if (l.isNew) productId = _addProduct(batch, l.product, l.photo);
      orderLines.add(QtyLine(
        productId: productId,
        name: l.product.name,
        qty: l.qty,
        unitCost: l.unitCost,
        byShop: destShopIds.length > 1 ? {for (final e in l.byShop.entries) if (e.value > 0) e.key: e.value} : const {},
      ));
      for (final id in l.demandedIds) {
        batch.update(_c('demandedProducts').doc(id), {'status': 'ordered'});
      }
    }
    batch.set(order, {
      'supplier': supplier,
      'destShopIds': destShopIds,
      'receivedShopIds': <String>[],
      'lines': orderLines.map((l) => l.toMap()).toList(),
      'status': 'sent',
      'createdBy': uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    // À part : le magasinier lit les commandes, mais pas le poids des salaires.
    batch.set(
      _c('supplierOrderEstimates').doc(order.id),
      OrderEstimate(
        orderId: order.id,
        lines: lines.map((l) => l.toEstimate()).toList(),
        fees: fees,
        fixedCharges: fixedCharges,
        stockValue: stockValue,
      ).toNewDocument()..['shopIds'] = destShopIds,
    );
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

  /// Caisse du vendeur pour un jour de la boutique (null si elle n'est pas encore ouverte).
  Stream<CashSession?> cashSession(String uid, String day) => _c('cashSessions')
      .doc(CashSession.idFor(uid, day))
      .snapshots()
      .map((d) => d.exists ? CashSession.fromDoc(d) : null);

  /// Caisses d'un jour, de toutes les boutiques ou d'une seule.
  Stream<List<CashSession>> cashSessionsOn(String day, {String? shopId}) => _inShop(_c('cashSessions'), shopId)
      .where('day', isEqualTo: day)
      .snapshots()
      // Les fermetures enregistrées avant l'ouverture obligatoire (identifiant automatique) sont écartées.
      .map((s) => _list(s, CashSession.fromDoc).where((c) => c.id == CashSession.idFor(c.uid, c.day)).toList()
        ..sort((a, b) => a.sellerName.compareTo(b.sellerName)));

  /// Ouvre la caisse du jour. Les règles exigent un pointage d'arrivée accepté ce jour-là
  /// et refusent une seconde ouverture (le document du jour existe déjà).
  Future<void> openCashSession(UserProfile seller) {
    final day = shopDay(DateTime.now());
    return _c('cashSessions').doc(CashSession.idFor(seller.id, day)).set({
      'shopId': seller.shopId,
      'sellerId': seller.id,
      'sellerName': seller.name,
      'day': day,
      'status': 'open',
      'reopenCount': 0,
      'openedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Ferme la caisse : plus aucune vente, dépense ni encaissement jusqu'au lendemain.
  Future<void> closeCashSession({
    required CashSession session,
    required double salesCash,
    required double salesMobile,
    required double expensesCash,
    required double counted,
    double debtCash = 0,
    double debtMobile = 0,
  }) {
    final expected = salesCash + debtCash - expensesCash;
    return _c('cashSessions').doc(session.id).update({
      'status': 'closed',
      'salesCash': salesCash,
      'salesMobile': salesMobile,
      'expensesCash': expensesCash,
      'debtCash': debtCash,
      'debtMobile': debtMobile,
      'expected': expected,
      'counted': counted,
      'gap': counted - expected,
      'closedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Le propriétaire seul rouvre une caisse fermée ; la réouverture est comptée.
  Future<void> reopenCashSession(CashSession session, UserProfile owner) =>
      _c('cashSessions').doc(session.id).update({
        'status': 'open',
        'reopenCount': session.reopenCount + 1,
        'reopenedBy': owner.id,
        'reopenedAt': FieldValue.serverTimestamp(),
      });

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

  /// Déclare un pointage et rend son identifiant tout de suite : hors ligne, l'envoi attend le réseau.
  /// [onError] reçoit un refus des règles.
  String declarePunch(Punch p, {required String by, Uint8List? photo, void Function(Object error)? onError}) {
    final ref = _c('attendancePunches').doc();
    final batch = db.batch();
    batch.set(ref, {
      'uid': p.uid,
      'shopId': p.shopId,
      'type': p.type.key,
      'method': p.method,
      'at': Timestamp.fromDate(p.at),
      'position': p.position?.toMap(),
      'hasPhoto': photo != null,
      if (p.qr != null) 'qr': p.qr,
      if (p.tabletId != null) 'tabletId': p.tabletId,
      if (p.code != null) 'code': p.code,
      'signature': p.signature,
      'createdBy': by,
      'applied': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
    if (photo != null) {
      batch.set(_c('punchPhotos').doc(ref.id), {
        'data': Blob(photo),
        'shopId': p.shopId,
        'createdBy': by,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
    batch.commit().then((_) => wakeServer(), onError: (Object e) => onError?.call(e));
    return ref.id;
  }

  Future<void> saveAttendanceSettings(AttendanceSettings s) => _c('settings').doc('attendance').set(s.toMap());

  /// Crée la boutique si [id] est null ; rend son identifiant.
  Future<String> saveShop(
      {String? id, required String name, required String city, String province = '', String territoire = ''}) async {
    final doc = _c('shops').doc(id);
    await doc.set({
      'name': name,
      'province': province,
      'city': city,
      'territoire': territoire,
      if (id == null) 'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    return doc.id;
  }

  /// Adresse et point sur la carte : le pointage n'est accepté que dans le rayon autour de ce point.
  Future<void> setShopLocation(Shop shop) => _c('shops').doc(shop.id).update({
        'province': shop.province,
        'city': shop.city,
        'territoire': shop.territoire,
        'commune': shop.commune,
        'quartier': shop.quartier,
        'avenue': shop.avenue,
        'numero': shop.numero,
        'lat': shop.lat,
        'lng': shop.lng,
        'radius': shop.radius,
      });

  Future<void> disableTablet(String id) => _c('attendanceDevices').doc(id).update({'active': false});

  Future<void> saveUserPhoto(String uid, Uint8List photo) => _c('userPhotos').doc(uid).set({'data': Blob(photo)});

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

  /// Crée le compte et rend le code à 6 chiffres de la première connexion.
  Future<String> createStaffUser({
    required String name,
    required String email,
    required String phone,
    required Role role,
    List<String> shopIds = const [],
  }) async =>
      (await _call('createStaffUser', {
        'name': name,
        'email': email,
        'phone': phone,
        'role': role.name,
        'shopId': shopIds.firstOrNull,
        'shopIds': shopIds,
      }))['code'] as String;

  /// Corrige l'e-mail d'un compte jamais activé et rend son nouveau code.
  Future<String> setStaffEmail(String uid, String email) async =>
      (await _call('setStaffEmail', {'uid': uid, 'email': email}))['code'] as String;

  /// Boutiques d'un gérant, la principale en premier.
  Future<void> setManagerShops(String uid, List<String> shopIds) =>
      _call('setManagerShops', {'uid': uid, 'shopIds': shopIds});

  /// Remplace la quantité d'une boutique par celle comptée. Refusé si le stock n'est plus à [expectedQty].
  Future<void> adjustStock({
    required String shopId,
    required String productId,
    required int expectedQty,
    required int newQty,
    required String reason,
  }) =>
      _call('adjustStock', {
        'shopId': shopId,
        'productId': productId,
        'expectedQty': expectedQty,
        'newQty': newQty,
        'reason': reason,
      });

  /// Nouveau code de première connexion ; l'ancien ne marche plus.
  Future<String> resetActivationCode(String uid) async =>
      (await _call('resetActivationCode', {'uid': uid}))['code'] as String;

  /// Première connexion : le code est échangé contre un mot de passe choisi par la personne.
  Future<void> activateAccount({required String email, required String code, required String password}) =>
      _call('activateAccount', {'email': email, 'code': code, 'password': password});

  Future<void> updateMyProfile({
    required String lastName,
    required String middleName,
    required String firstName,
    required String phone,
  }) =>
      _call('updateMyProfile', {'lastName': lastName, 'middleName': middleName, 'firstName': firstName, 'phone': phone});

  Future<void> setPunchCode(String code) => _call('setPunchCode', {'code': code});

  /// Lie ce téléphone au compte et rend la clé qui signera ses pointages.
  Future<String> linkPhone(String installId) async =>
      (await _call('linkPhone', {'installId': installId}))['key'] as String;

  Future<void> unlinkPhone(String uid) => _call('unlinkPhone', {'uid': uid});

  Future<({String tabletId, String secret})> registerTablet(String shopId, String name) async {
    final r = await _call('registerTablet', {'shopId': shopId, 'name': name});
    return (tabletId: r['tabletId'] as String, secret: r['secret'] as String);
  }

  Future<List<TeamMember>> tabletTeam(String tabletId, String secret) async {
    final at = '${DateTime.now().millisecondsSinceEpoch}';
    final r = await _call('tabletTeam',
        {'tabletId': tabletId, 'at': at, 'signature': signMessage(secret, 'team.$tabletId.$at')});
    return [for (final m in r['team'] as List) TeamMember.fromMap(Map<String, dynamic>.from(m as Map))];
  }

  /// Corrige une journée ; les heures sont celles de la boutique (« 08:05 »).
  Future<void> correctAttendance({
    required String uid,
    required String day,
    required AttendanceStatus status,
    required String reason,
    String? checkIn,
    String? checkOut,
  }) =>
      _call('correctAttendance', {
        'uid': uid,
        'day': day,
        'status': status.name,
        'checkIn': checkIn,
        'checkOut': checkOut,
        'reason': reason,
      });

  /// Super admin : changer le rôle et les boutiques d'un compte.
  Future<void> setUserRole(String uid, Role role, List<String> shopIds) =>
      _call('setUserRole', {'uid': uid, 'role': role.name, 'shopId': shopIds.firstOrNull, 'shopIds': shopIds});

  /// Gérant de plusieurs boutiques : ouvrir l'une d'elles.
  Future<void> openShop(String uid, String shopId) => _c('users').doc(uid).update({'viewShopId': shopId});

  /// Propriétaire : réductions et corrections vues jusqu'à maintenant.
  /// Francs ou dollars à l'écran : un choix de chaque personne, gardé sur son compte.
  Future<void> setCurrency(String uid, String currency) => _c('users').doc(uid).update({'currency': currency});

  Future<void> markNoticesSeen(String uid) =>
      _c('users').doc(uid).update({'noticesSeenAt': FieldValue.serverTimestamp()});

  /// Super admin : choisir le rôle (et la boutique) dans lequel il voit et agit.
  Future<void> setView(String uid, Role role, String? shopId) =>
      _c('users').doc(uid).update({'viewRole': role.name, 'viewShopId': shopRoles.contains(role) ? shopId : null});

  /// Super admin : suppression définitive ; l'historique garde le nom de la personne.
  Future<void> deleteUser(String uid) => _call('deleteUser', {'uid': uid});

  Future<void> setUserActive(String uid, bool active) => _call('setUserActive', {'uid': uid, 'active': active});

  Future<void> setManagerPermissions(String uid, List<String> permissions) =>
      _call('setManagerPermissions', {'uid': uid, 'permissions': permissions});

  Future<void> refreshStockAlerts() => _call('refreshStockAlerts', {});
}
