import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

typedef Doc = DocumentSnapshot<Map<String, dynamic>>;

DateTime? _date(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);
double _num(dynamic v) => (v as num?)?.toDouble() ?? 0;
int _int(dynamic v) => (v as num?)?.round() ?? 0;
String _str(dynamic v) => v?.toString() ?? '';
List<String> _strings(dynamic v) => (v as List?)?.map((e) => e.toString()).toList() ?? const [];
Map<String, dynamic> _map(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

// ---------------------------------------------------------------------------
// Rôles et autorisations
// ---------------------------------------------------------------------------

enum Role { admin, owner, manager, storekeeper, seller }

/// Rôles tenus dans une boutique : ils exigent une boutique.
const shopRoles = [Role.manager, Role.storekeeper, Role.seller];

Role roleFrom(String? s) => Role.values.firstWhere((r) => r.name == s, orElse: () => Role.seller);

String roleLabel(Role r) => switch (r) {
      Role.admin => 'Super admin',
      Role.owner => 'Propriétaire',
      Role.manager => 'Gérant',
      Role.storekeeper => 'Magasinier',
      Role.seller => 'Vendeur',
    };

/// Fonctions que le propriétaire peut ouvrir au gérant (voir functions/src/config.ts).
class ManagerPermission {
  static const dashboard = 'dashboard';
  static const createProduct = 'createProduct';
  static const setPrice = 'setPrice';
  static const orders = 'orders';
  static const shopExpenses = 'shopExpenses';

  static const attendance = 'attendance';

  static const all = [dashboard, createProduct, setPrice, orders, shopExpenses, attendance];

  static String label(String p) => switch (p) {
        dashboard => 'Tableau de bord de sa boutique',
        createProduct => 'Ajouter des produits',
        setPrice => 'Fixer les prix',
        orders => 'Préparer les commandes',
        shopExpenses => 'Dépenses de sa boutique',
        attendance => 'Présences de son équipe',
        _ => p,
      };

  static String description(String p) => switch (p) {
        dashboard => 'Ventes, dépenses et bénéfice de sa boutique',
        createProduct => 'Nouveau produit avec son prix, validé par vous',
        setPrice => 'Proposer un nouveau prix, validé par vous',
        orders => 'Voir les ruptures et les produits demandés',
        shopExpenses => 'Voir toutes les dépenses de sa boutique',
        attendance => 'Voir et corriger les pointages, sans validation ; pas les siens',
        _ => '',
      };
}

/// Boutique ouverte : celle choisie si elle est toujours attribuée au gérant, sinon la principale.
/// Même règle que activeShop() dans functions/src/stock.ts et myShop() dans firestore.rules.
String? activeShop({required Role realRole, String? shopId, List<String> shopIds = const [], String? viewShopId}) {
  if (realRole == Role.admin) return viewShopId;
  return realRole == Role.manager && shopIds.contains(viewShopId) ? viewShopId : shopId;
}

class UserProfile {
  const UserProfile({
    required this.id,
    required this.name,
    required this.email,
    required this.phone,
    required this.role,
    required this.shopId,
    required this.active,
    required this.permissions,
    Role? realRole,
    this.homeShopId,
    List<String>? shopIds,
    this.noticesSeenAt,
    this.lastName = '',
    this.middleName = '',
    this.firstName = '',
    this.activated = true,
    this.profileDone = true,
    this.hasPunchCode = false,
    this.phoneLinked = false,
    this.createdAt,
  })  : realRole = realRole ?? role,
        _shopIds = shopIds;

  final String id;
  final String name;
  final String email;
  final String phone;

  /// Rôle effectif : pour un super admin, le rôle qu'il a choisi d'endosser.
  final Role role;

  /// Boutique effective (celle de la vue pour un super admin).
  final String? shopId;
  final bool active;
  final List<String> permissions;

  /// Rôle enregistré sur le compte.
  final Role realRole;

  /// Boutique enregistrée sur le compte (hors vue de l'admin).
  final String? homeShopId;

  final List<String>? _shopIds;

  /// Toutes les boutiques du compte, la principale en premier : un gérant peut en avoir plusieurs.
  List<String> get shopIds =>
      realRole == Role.manager && (_shopIds?.isNotEmpty ?? false) ? _shopIds! : [if (homeShopId != null) homeShopId!];

  /// Dernière ouverture de « Réductions et corrections ».
  final DateTime? noticesSeenAt;

  final String lastName;

  /// Postnom.
  final String middleName;
  final String firstName;

  /// Faux tant que la personne n'a pas utilisé son code de première connexion.
  final bool activated;
  final bool profileDone;

  /// Code personnel choisi, pour pointer sur la tablette.
  final bool hasPunchCode;

  /// Téléphone lié, pour pointer avec l'empreinte.
  final bool phoneLinked;
  final DateTime? createdAt;

  /// Membre d'une boutique : lui seul pointe (pas un super admin en vue vendeur).
  bool get isStaff => shopRoles.contains(realRole);

  bool get isOwner => role == Role.owner;
  bool get isAdmin => realRole == Role.admin;

  /// Super admin en train d'agir dans un autre rôle.
  bool get isActingAs => isAdmin && role != Role.admin;

  /// Le propriétaire a tous les droits ; le gérant seulement ceux qu'on lui a ouverts
  /// (tous pour un super admin en vue gérant).
  bool can(String permission) =>
      isOwner || (role == Role.manager && (isAdmin || permissions.contains(permission)));

  factory UserProfile.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    final realRole = roleFrom(m['role'] as String?);
    final admin = realRole == Role.admin;
    final viewRole = admin ? roleFrom((m['viewRole'] as String?) ?? 'admin') : realRole;
    return UserProfile(
      id: d.id,
      name: _str(m['name']),
      email: _str(m['email']),
      phone: _str(m['phone']),
      role: viewRole,
      realRole: realRole,
      shopId: activeShop(
        realRole: realRole,
        shopId: m['shopId'] as String?,
        shopIds: _strings(m['shopIds']),
        viewShopId: m['viewShopId'] as String?,
      ),
      shopIds: _strings(m['shopIds']),
      noticesSeenAt: _date(m['noticesSeenAt']),
      homeShopId: m['shopId'] as String?,
      active: m['active'] == true,
      permissions: _strings(m['permissions']),
      lastName: _str(m['lastName']),
      middleName: _str(m['middleName']),
      firstName: _str(m['firstName']),
      // Absents des comptes créés avant la première connexion par code.
      activated: m['activated'] != false,
      profileDone: m['profileDone'] != false,
      hasPunchCode: m['hasPunchCode'] == true,
      phoneLinked: m['phoneLinked'] == true,
      createdAt: _date(m['createdAt']),
    );
  }
}

// ---------------------------------------------------------------------------
// Boutiques, catalogue, réglages
// ---------------------------------------------------------------------------

class Shop {
  const Shop({required this.id, required this.name, required this.city, this.lat, this.lng, this.radius = defaultRadius});

  /// Distance admise pour pointer, en mètres.
  static const defaultRadius = 100;

  final String id;
  final String name;
  final String city;

  /// Emplacement, pour contrôler les pointages.
  final double? lat;
  final double? lng;
  final int radius;

  bool get hasLocation => lat != null && lng != null;

  factory Shop.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Shop(
      id: d.id,
      name: _str(m['name']),
      city: _str(m['city']),
      lat: (m['lat'] as num?)?.toDouble(),
      lng: (m['lng'] as num?)?.toDouble(),
      radius: (m['radius'] as num?)?.round() ?? defaultRadius,
    );
  }
}

class AppSettings {
  const AppSettings({required this.usdToCdf});
  final double usdToCdf;

  factory AppSettings.fromMap(Map<String, dynamic>? m, double fallbackRate) =>
      AppSettings(usdToCdf: (m?['usdToCdf'] as num?)?.toDouble() ?? fallbackRate);
}

/// Listes configurables par le propriétaire : engins, marques, catégories.
class Catalog {
  const Catalog({required this.engines, required this.brands, required this.categories});
  final List<String> engines;
  final List<String> brands;
  final List<String> categories;

  factory Catalog.fromMap(Map<String, dynamic>? m) => Catalog(
        engines: _strings(m?['engines']),
        brands: _strings(m?['brands']),
        categories: _strings(m?['categories']),
      );
}

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.reference,
    required this.engine,
    required this.brand,
    required this.category,
    required this.price,
    required this.avgCost,
    required this.totalQty,
    this.photoUrl,
    this.active = true,
  });

  final String id;
  final String name;
  final String reference;
  final String engine;
  final String brand;
  final String category;

  /// Prix de vente, unique pour toutes les boutiques.
  final double price;

  /// Coût de revient moyen pondéré, tenu par les Cloud Functions.
  final double avgCost;
  final int totalQty;
  final String? photoUrl;
  final bool active;

  double get margin => price - avgCost;
  double get marginRate => price > 0 ? margin / price : 0;
  String get subtitle => [engine, brand, category].where((s) => s.isNotEmpty).join(' · ');

  factory Product.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Product(
      id: d.id,
      name: _str(m['name']),
      reference: _str(m['reference']),
      engine: _str(m['engine']),
      brand: _str(m['brand']),
      category: _str(m['category']),
      price: _num(m['price']),
      avgCost: _num(m['avgCost']),
      totalQty: _int(m['totalQty']),
      photoUrl: m['photoUrl'] as String?,
      active: m['active'] != false,
    );
  }

  Map<String, dynamic> toNewDocument() => {
        'name': name,
        'reference': reference,
        'engine': engine,
        'brand': brand,
        'category': category,
        'price': price,
        'avgCost': 0,
        'totalQty': 0,
        'photoUrl': photoUrl,
        'active': true,
        'createdAt': FieldValue.serverTimestamp(),
      };

  Map<String, dynamic> toProposal() => {
        'name': name,
        'reference': reference,
        'engine': engine,
        'brand': brand,
        'category': category,
        'price': price,
      };
}

// ---------------------------------------------------------------------------
// Stock
// ---------------------------------------------------------------------------

class StockLevel {
  const StockLevel({required this.shopId, required this.productId, required this.qty});
  final String shopId;
  final String productId;
  final int qty;

  factory StockLevel.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return StockLevel(shopId: _str(m['shopId']), productId: _str(m['productId']), qty: _int(m['qty']));
  }
}

class Movement {
  const Movement({
    required this.id,
    required this.type,
    required this.shopId,
    required this.qty,
    required this.createdAt,
    this.productId = '',
    this.productName = '',
    this.before,
    this.after,
    this.reason = '',
    this.userName = '',
  });
  final String id;
  final String type;
  final String shopId;
  final int qty;
  final DateTime? createdAt;
  final String productId;

  /// Renseignés pour une correction de stock.
  final String productName;
  final int? before;
  final int? after;
  final String reason;
  final String userName;

  String get label => switch (type) {
        'sale' => 'Vente',
        'return' => 'Retour',
        'exchange' => 'Échange',
        'entry' => 'Entrée de stock',
        'damaged' => 'Pièce abîmée',
        'transfer_out' => 'Transfert envoyé',
        'transfer_in' => 'Transfert reçu',
        'adjustment' => 'Correction',
        _ => type,
      };

  factory Movement.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Movement(
      id: d.id,
      type: _str(m['type']),
      shopId: _str(m['shopId']),
      qty: _int(m['qty']),
      createdAt: _date(m['createdAt']),
      productId: _str(m['productId']),
      productName: _str(m['productName']),
      before: (m['before'] as num?)?.round(),
      after: (m['after'] as num?)?.round(),
      reason: _str(m['reason']),
      userName: _str(m['userName']),
    );
  }
}

class StockAlert {
  const StockAlert({
    required this.shopId,
    required this.shopName,
    required this.productId,
    required this.productName,
    required this.brand,
    required this.category,
    required this.qty,
    required this.isOut,
    required this.daysLeft,
  });

  final String shopId;
  final String shopName;
  final String productId;
  final String productName;
  final String brand;
  final String category;
  final int qty;
  final bool isOut;
  final double? daysLeft;

  factory StockAlert.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return StockAlert(
      shopId: _str(m['shopId']),
      shopName: _str(m['shopName']),
      productId: _str(m['productId']),
      productName: _str(m['productName']),
      brand: _str(m['brand']),
      category: _str(m['category']),
      qty: _int(m['qty']),
      isOut: m['level'] == 'out',
      daysLeft: (m['daysLeft'] as num?)?.toDouble(),
    );
  }
}

/// Ligne générique produit + quantité (commandes, transferts, entrées).
class QtyLine {
  const QtyLine({required this.productId, required this.name, required this.qty, this.unitCost});
  final String productId;
  final String name;
  final int qty;
  final double? unitCost;

  QtyLine copyWith({int? qty, double? unitCost}) =>
      QtyLine(productId: productId, name: name, qty: qty ?? this.qty, unitCost: unitCost ?? this.unitCost);

  Map<String, dynamic> toMap() => {
        'productId': productId,
        'name': name,
        'qty': qty,
        if (unitCost != null) 'unitCost': unitCost,
      };

  factory QtyLine.fromMap(Map<String, dynamic> m) => QtyLine(
        productId: _str(m['productId']),
        name: _str(m['name']),
        qty: _int(m['qty']),
        unitCost: (m['unitCost'] as num?)?.toDouble(),
      );
}

class SupplierOrder {
  const SupplierOrder({
    required this.id,
    required this.supplier,
    required this.destShopId,
    required this.lines,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String supplier;
  final String destShopId;
  final List<QtyLine> lines;
  final String status;
  final DateTime? createdAt;

  factory SupplierOrder.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return SupplierOrder(
      id: d.id,
      supplier: _str(m['supplier']),
      destShopId: _str(m['destShopId']),
      lines: ((m['lines'] as List?) ?? const []).map((e) => QtyLine.fromMap(_map(e))).toList(),
      status: _str(m['status']),
      createdAt: _date(m['createdAt']),
    );
  }
}

/// Ligne d'une commande en préparation. Un nouveau produit n'a pas encore d'identifiant :
/// il entre au catalogue en même temps que la commande est envoyée.
class OrderDraftLine {
  const OrderDraftLine({
    required this.product,
    required this.qty,
    this.unitCost,
    this.photo,
    this.demandedIds = const {},
  });

  final Product product;
  final int qty;

  /// Prix d'achat ; null tant qu'il n'est pas saisi.
  final double? unitCost;
  final Uint8List? photo;

  /// Demandes de clients servies par cette ligne.
  final Set<String> demandedIds;

  bool get isNew => product.id.isEmpty;
  bool get hasCost => (unitCost ?? 0) > 0;

  OrderDraftLine copyWith({Product? product, int? qty, Set<String>? demandedIds}) => OrderDraftLine(
        product: product ?? this.product,
        qty: qty ?? this.qty,
        unitCost: unitCost,
        photo: photo,
        demandedIds: demandedIds ?? this.demandedIds,
      );

  /// À part de `copyWith`, car le prix peut aussi être effacé.
  OrderDraftLine withCost(double? cost) =>
      OrderDraftLine(product: product, qty: qty, unitCost: cost, photo: photo, demandedIds: demandedIds);

  OrderEstimateLine toEstimate() =>
      OrderEstimateLine(name: product.name, qty: qty, unitCost: unitCost ?? 0, salePrice: product.price);
}

class OrderEstimateLine {
  const OrderEstimateLine({required this.name, required this.qty, required this.unitCost, required this.salePrice});

  final String name;
  final int qty;
  final double unitCost;
  final double salePrice;

  double get purchases => qty * unitCost;
  double get sales => qty * salePrice;
  double get profit => sales - purchases;

  Map<String, dynamic> toMap() => {'name': name, 'qty': qty, 'unitCost': unitCost, 'salePrice': salePrice};

  factory OrderEstimateLine.fromMap(Map<String, dynamic> m) => OrderEstimateLine(
        name: _str(m['name']),
        qty: _int(m['qty']),
        unitCost: _num(m['unitCost']),
        salePrice: _num(m['salePrice']),
      );
}

/// Prix, frais, charges et stock au jour de la commande. Figés : le bénéfice prévu ne bouge
/// plus si un prix ou un loyer change ensuite. Réservé au propriétaire.
class OrderEstimate {
  const OrderEstimate({
    required this.orderId,
    required this.lines,
    required this.fees,
    required this.fixedCharges,
    required this.stockValue,
  });

  final String orderId;
  final List<OrderEstimateLine> lines;
  final double fees;
  final double fixedCharges;
  final double stockValue;

  Map<String, dynamic> toNewDocument() => {
        'lines': lines.map((l) => l.toMap()).toList(),
        'fees': fees,
        'fixedCharges': fixedCharges,
        'stockValue': stockValue,
        'createdAt': FieldValue.serverTimestamp(),
      };

  factory OrderEstimate.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return OrderEstimate(
      orderId: d.id,
      lines: ((m['lines'] as List?) ?? const []).map((e) => OrderEstimateLine.fromMap(_map(e))).toList(),
      fees: _num(m['fees']),
      fixedCharges: _num(m['fixedCharges']),
      stockValue: _num(m['stockValue']),
    );
  }
}

class Transfer {
  const Transfer({
    required this.id,
    required this.fromShopId,
    required this.toShopId,
    required this.lines,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String fromShopId;
  final String toShopId;
  final List<QtyLine> lines;
  final String status;
  final DateTime? createdAt;

  factory Transfer.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Transfer(
      id: d.id,
      fromShopId: _str(m['fromShopId']),
      toShopId: _str(m['toShopId']),
      lines: ((m['lines'] as List?) ?? const []).map((e) => QtyLine.fromMap(_map(e))).toList(),
      status: _str(m['status']),
      createdAt: _date(m['createdAt']),
    );
  }
}

class DemandedProduct {
  const DemandedProduct({
    required this.id,
    required this.name,
    required this.details,
    required this.qty,
    required this.shopId,
    required this.createdByName,
  });

  final String id;
  final String name;
  final String details;
  final int qty;
  final String shopId;
  final String createdByName;

  factory DemandedProduct.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return DemandedProduct(
      id: d.id,
      name: _str(m['name']),
      details: _str(m['details']),
      qty: _int(m['qty']),
      shopId: _str(m['shopId']),
      createdByName: _str(m['createdByName']),
    );
  }
}

// ---------------------------------------------------------------------------
// Ventes, caisse, dépenses
// ---------------------------------------------------------------------------

enum PaymentMode { cash, mobileMoney, debt }

String paymentModeKey(PaymentMode m) => switch (m) {
      PaymentMode.cash => 'cash',
      PaymentMode.mobileMoney => 'mobile_money',
      PaymentMode.debt => 'debt',
    };

String paymentModeLabel(PaymentMode m) => switch (m) {
      PaymentMode.cash => 'Espèces',
      PaymentMode.mobileMoney => 'Mobile Money',
      PaymentMode.debt => 'Dette',
    };

class SaleLine {
  const SaleLine({
    required this.productId,
    required this.name,
    required this.qty,
    required this.unitPrice,
    this.listPrice,
    this.unitCost,
  });
  final String productId;
  final String name;
  final int qty;

  /// Prix payé.
  final double unitPrice;

  /// Prix catalogue au moment de la vente ; absent des ventes d'avant les réductions.
  final double? listPrice;

  /// Coût de revient, ajouté par le serveur.
  final double? unitCost;

  double get total => qty * unitPrice;

  /// Réduction par pièce.
  double get discount => listPrice == null || listPrice! <= unitPrice ? 0 : listPrice! - unitPrice;

  SaleLine copyWith({double? listPrice, double? unitCost}) => SaleLine(
        productId: productId,
        name: name,
        qty: qty,
        unitPrice: unitPrice,
        listPrice: listPrice ?? this.listPrice,
        unitCost: unitCost ?? this.unitCost,
      );

  Map<String, dynamic> toMap() => {
        'productId': productId,
        'name': name,
        'qty': qty,
        'unitPrice': unitPrice,
        if (listPrice != null) 'listPrice': listPrice,
      };

  factory SaleLine.fromMap(Map<String, dynamic> m) => SaleLine(
        productId: _str(m['productId']),
        name: _str(m['name']),
        qty: _int(m['qty']),
        unitPrice: _num(m['unitPrice']),
        listPrice: (m['listPrice'] as num?)?.toDouble(),
        unitCost: (m['unitCost'] as num?)?.toDouble(),
      );
}

class Sale {
  const Sale({
    required this.id,
    required this.type,
    required this.shopId,
    required this.sellerId,
    required this.lines,
    required this.total,
    required this.paymentMode,
    required this.status,
    required this.createdAt,
    this.sellerName = '',
    this.discountTotal = 0,
    this.discountReason = '',
    this.discountUndeclared = false,
  });

  final String id;
  final String type;
  final String shopId;
  final String sellerId;
  final String sellerName;
  final List<SaleLine> lines;
  final double total;
  final String paymentMode;
  final String status;
  final DateTime? createdAt;

  final double discountTotal;
  final String discountReason;

  /// Prix sous le catalogue que le vendeur n'a pas signalé : repéré par le serveur.
  final bool discountUndeclared;

  bool get isCompleted => status == 'completed';

  Sale copyWith({String? status, List<SaleLine>? lines}) => Sale(
        id: id,
        type: type,
        shopId: shopId,
        sellerId: sellerId,
        sellerName: sellerName,
        lines: lines ?? this.lines,
        total: total,
        paymentMode: paymentMode,
        status: status ?? this.status,
        createdAt: createdAt,
        discountTotal: discountTotal,
        discountReason: discountReason,
        discountUndeclared: discountUndeclared,
      );

  factory Sale.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Sale(
      id: d.id,
      type: _str(m['type']),
      shopId: _str(m['shopId']),
      sellerId: _str(m['sellerId']),
      sellerName: _str(m['sellerName']),
      lines: ((m['lines'] as List?) ?? const []).map((e) => SaleLine.fromMap(_map(e))).toList(),
      total: _num(m['total']),
      paymentMode: _str(m['paymentMode']),
      status: _str(m['status']),
      createdAt: _date(m['createdAt']),
      discountTotal: _num(m['discountTotal']),
      discountReason: _str(m['discountReason']),
      discountUndeclared: m['discountUndeclared'] == true,
    );
  }
}

class Expense {
  const Expense({
    required this.id,
    required this.amount,
    required this.category,
    required this.shopId,
    required this.source,
    required this.note,
    required this.date,
    required this.createdByName,
  });

  final String id;
  final double amount;
  final String category;
  final String? shopId;

  /// cash (caisse) · owner (propriétaire) · fixed (charge fixe payée)
  final String source;
  final String note;
  final DateTime? date;
  final String createdByName;

  String get sourceLabel => switch (source) {
        'cash' => 'Caisse',
        'fixed' => 'Charge fixe',
        _ => 'Propriétaire',
      };

  factory Expense.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Expense(
      id: d.id,
      amount: _num(m['amount']),
      category: _str(m['category']),
      shopId: m['shopId'] as String?,
      source: _str(m['source']),
      note: _str(m['note']),
      date: _date(m['date']),
      createdByName: _str(m['createdByName']),
    );
  }
}

class FixedCharge {
  const FixedCharge({
    required this.id,
    required this.label,
    required this.kind,
    required this.amount,
    required this.shopId,
    required this.paidMonths,
  });

  final String id;
  final String label;

  /// salary · rent · other
  final String kind;
  final double amount;
  final String? shopId;
  final List<String> paidMonths;

  String get kindLabel => switch (kind) {
        'salary' => 'Salaire',
        'rent' => 'Loyer',
        _ => 'Autre charge',
      };

  bool isPaid(String month) => paidMonths.contains(month);

  factory FixedCharge.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return FixedCharge(
      id: d.id,
      label: _str(m['label']),
      kind: _str(m['kind']),
      amount: _num(m['amount']),
      shopId: m['shopId'] as String?,
      paidMonths: _strings(m['paidMonths']),
    );
  }
}

// ---------------------------------------------------------------------------
// Demandes à valider
// ---------------------------------------------------------------------------

class AppRequest {
  const AppRequest({
    required this.id,
    required this.type,
    required this.status,
    required this.shopId,
    required this.createdByName,
    required this.summary,
    required this.payload,
    required this.createdAt,
  });

  final String id;

  /// return · exchange · debt · manager_change
  final String type;

  /// pending · approved · rejected
  final String status;
  final String shopId;
  final String createdByName;
  final String summary;
  final Map<String, dynamic> payload;
  final DateTime? createdAt;

  String get typeLabel => switch (type) {
        'return' => 'RETOUR',
        'exchange' => 'ÉCHANGE',
        'debt' => 'DETTE',
        'manager_change' => 'GÉRANT',
        _ => type.toUpperCase(),
      };

  String get statusLabel => switch (status) {
        'pending' => 'En attente',
        'approved' => 'Validée',
        'rejected' => 'Rejetée',
        _ => status,
      };

  factory AppRequest.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return AppRequest(
      id: d.id,
      type: _str(m['type']),
      status: _str(m['status']),
      shopId: _str(m['shopId']),
      createdByName: _str(m['createdByName']),
      summary: _str(m['summary']),
      payload: _map(m['payload']),
      createdAt: _date(m['createdAt']),
    );
  }
}

// ---------------------------------------------------------------------------
// Rapport de bénéfice (calculé par la Cloud Function profitReport)
// ---------------------------------------------------------------------------

class ShopProfit {
  const ShopProfit({required this.shopId, required this.shopName, required this.revenue, required this.pieces, required this.realProfit});
  final String shopId;
  final String shopName;
  final double revenue;
  final int pieces;
  final double realProfit;

  factory ShopProfit.fromMap(Map<String, dynamic> m) => ShopProfit(
        shopId: _str(m['shopId']),
        shopName: _str(m['shopName']),
        revenue: _num(m['revenue']),
        pieces: _int(m['pieces']),
        realProfit: _num(m['realProfit']),
      );
}

class ProfitReport {
  const ProfitReport({
    required this.revenue,
    required this.pieces,
    required this.cogs,
    required this.expenses,
    required this.stockValue,
    required this.soldShare,
    required this.allocatedExpenses,
    required this.expensesLeftOnStock,
    required this.realProfit,
    required this.simpleResult,
    required this.byShop,
    required this.expensesBySource,
    this.salesCount = 0,
    this.stockPieces = 0,
  });

  /// Nombre de ventes encaissées (hors retours et échanges).
  final int salesCount;

  /// Pièces en stock (boutique filtrée ou toutes).
  final int stockPieces;
  final double revenue;
  final int pieces;
  final double cogs;
  final double expenses;
  final double stockValue;
  final double soldShare;
  final double allocatedExpenses;
  final double expensesLeftOnStock;
  final double realProfit;
  final double simpleResult;
  final List<ShopProfit> byShop;
  final Map<String, double> expensesBySource;

  factory ProfitReport.fromMap(Map<String, dynamic> m) => ProfitReport(
        revenue: _num(m['revenue']),
        salesCount: _int(m['salesCount']),
        stockPieces: _int(m['stockPieces']),
        pieces: _int(m['pieces']),
        cogs: _num(m['cogs']),
        expenses: _num(m['expenses']),
        stockValue: _num(m['stockValue']),
        soldShare: _num(m['soldShare']),
        allocatedExpenses: _num(m['allocatedExpenses']),
        expensesLeftOnStock: _num(m['expensesLeftOnStock']),
        realProfit: _num(m['realProfit']),
        simpleResult: _num(m['simpleResult']),
        byShop: ((m['byShop'] as List?) ?? const []).map((e) => ShopProfit.fromMap(_map(e))).toList(),
        expensesBySource: _map(m['expensesBySource']).map((k, v) => MapEntry(k, _num(v))),
      );
}

// ---------------------------------------------------------------------------
// Présences
// ---------------------------------------------------------------------------

enum PunchType {
  arrival('in', 'Arrivée'),
  departure('out', 'Départ');

  const PunchType(this.key, this.label);
  final String key;
  final String label;
}

enum AttendanceStatus {
  present('Présent'),
  justified('Absence justifiée'),
  absent('Absent');

  const AttendanceStatus(this.label);
  final String label;
}

String punchFlagLabel(String flag) => switch (flag) {
      'far' => 'Loin de la boutique',
      'noGps' => 'Position inconnue',
      'mocked' => 'Position simulée',
      'clock' => 'Heure à vérifier',
      'noPhoto' => 'Sans photo',
      _ => flag,
    };

/// Position mesurée au moment du pointage.
class PunchPosition {
  const PunchPosition({required this.lat, required this.lng, this.accuracy = 0, this.mocked = false});
  final double lat;
  final double lng;
  final double accuracy;
  final bool mocked;

  Map<String, dynamic> toMap() => {'lat': lat, 'lng': lng, 'accuracy': accuracy, 'mocked': mocked};
}

/// Pointage déclaré par l'application ; le serveur le vérifie (onPunchCreated).
class Punch {
  const Punch({
    required this.uid,
    required this.shopId,
    required this.type,
    required this.at,
    required this.signature,
    this.position,
    this.qr,
    this.tabletId,
    this.code,
  });

  final String uid;
  final String shopId;
  final PunchType type;
  final DateTime at;
  final String signature;
  final PunchPosition? position;

  /// Avec le téléphone : contenu du QR scanné.
  final String? qr;

  /// Sur la tablette : tablette et code personnel.
  final String? tabletId;
  final String? code;

  String get method => qr != null ? 'phone' : 'tablet';
}

/// Réponse du serveur à un pointage ; [accepted] est null tant qu'il n'a pas répondu.
class PunchResult {
  const PunchResult({this.accepted, this.reason = '', this.flags = const []});
  final bool? accepted;
  final String reason;
  final List<String> flags;

  factory PunchResult.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return PunchResult(
      accepted: m['applied'] == true ? m['result'] == 'accepted' : null,
      reason: _str(m['reason']),
      flags: _strings(m['flags']),
    );
  }
}

/// Pointage refusé, montré au responsable.
class RejectedPunch {
  const RejectedPunch({
    required this.id,
    required this.userName,
    required this.shopId,
    required this.reason,
    required this.at,
    required this.photoId,
  });
  final String id;
  final String userName;
  final String shopId;
  final String reason;
  final DateTime? at;
  final String? photoId;

  factory RejectedPunch.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return RejectedPunch(
      id: d.id,
      userName: _str(m['userName']),
      shopId: _str(m['shopId']),
      reason: _str(m['reason']),
      at: _date(m['at']),
      photoId: m['hasPhoto'] == true ? d.id : null,
    );
  }
}

/// Comment une arrivée ou un départ a été pointé.
class PunchDetails {
  const PunchDetails({required this.method, this.distance, this.photoId});
  final String method;
  final int? distance;
  final String? photoId;

  String get label =>
      '${method == 'phone' ? 'Téléphone' : 'Tablette'}${distance == null ? '' : ' · à $distance m'}';

  static PunchDetails? from(dynamic v) {
    if (v is! Map) return null;
    return PunchDetails(method: _str(v['method']), distance: (v['distance'] as num?)?.round(), photoId: v['photoId'] as String?);
  }
}

class AttendanceCorrection {
  const AttendanceCorrection({
    required this.byName,
    required this.at,
    required this.reason,
    required this.checkInBefore,
    required this.checkOutBefore,
  });
  final String byName;
  final DateTime? at;
  final String reason;
  final DateTime? checkInBefore;
  final DateTime? checkOutBefore;

  factory AttendanceCorrection.fromMap(Map<String, dynamic> m) {
    final before = _map(m['before']);
    return AttendanceCorrection(
      byName: _str(m['byName']),
      at: _date(m['at']),
      reason: _str(m['reason']),
      checkInBefore: _date(before['checkIn']),
      checkOutBefore: _date(before['checkOut']),
    );
  }
}

/// Journée d'une personne, tenue par le serveur.
class Attendance {
  const Attendance({
    required this.uid,
    required this.userName,
    required this.shopId,
    required this.day,
    this.status = AttendanceStatus.present,
    this.checkIn,
    this.checkOut,
    this.arrival,
    this.departure,
    this.lateMinutes = 0,
    this.flags = const [],
    this.reviewed = false,
    this.corrections = const [],
  });

  final String uid;
  final String userName;
  final String shopId;

  /// 2026-12-15
  final String day;
  final AttendanceStatus status;
  final DateTime? checkIn;
  final DateTime? checkOut;
  final PunchDetails? arrival;
  final PunchDetails? departure;
  final int lateMinutes;
  final List<String> flags;

  /// Vérifié par un responsable.
  final bool reviewed;
  final List<AttendanceCorrection> corrections;

  bool get needsReview => flags.isNotEmpty && !reviewed;

  /// Durée entre arrivée et départ ; null si l'un des deux manque.
  Duration? get worked => checkIn == null || checkOut == null ? null : checkOut!.difference(checkIn!);

  factory Attendance.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Attendance(
      uid: _str(m['uid']),
      userName: _str(m['userName']),
      shopId: _str(m['shopId']),
      day: _str(m['day']),
      status: AttendanceStatus.values.firstWhere((s) => s.name == m['status'], orElse: () => AttendanceStatus.present),
      checkIn: _date(m['checkIn']),
      checkOut: _date(m['checkOut']),
      arrival: PunchDetails.from(m['in']),
      departure: PunchDetails.from(m['out']),
      lateMinutes: _int(m['lateMinutes']),
      flags: _strings(m['flags']),
      reviewed: m['reviewed'] == true,
      corrections: ((m['corrections'] as List?) ?? const []).map((e) => AttendanceCorrection.fromMap(_map(e))).toList(),
    );
  }
}

/// Horaire d'ouverture (mêmes valeurs par défaut que functions/src/attendance.ts).
class WorkSchedule {
  const WorkSchedule({this.open = '08:00', this.close = '17:00', this.days = const [1, 2, 3, 4, 5, 6], this.tolerance = 15});

  final String open;
  final String close;

  /// 1 = lundi … 7 = dimanche.
  final List<int> days;

  /// Minutes admises avant de compter un retard.
  final int tolerance;

  Map<String, dynamic> toMap() => {'open': open, 'close': close, 'days': days, 'tolerance': tolerance};

  factory WorkSchedule.fromMap(Map<String, dynamic> m, [WorkSchedule base = const WorkSchedule()]) => WorkSchedule(
        open: m['open'] as String? ?? base.open,
        close: m['close'] as String? ?? base.close,
        days: (m['days'] as List?)?.map((e) => (e as num).toInt()).toList() ?? base.days,
        tolerance: (m['tolerance'] as num?)?.toInt() ?? base.tolerance,
      );
}

class AttendanceSettings {
  const AttendanceSettings({
    this.startDay,
    this.general = const WorkSchedule(),
    this.shops = const {},
    this.closedDays = const [],
  });

  /// Mise en service : aucune absence avant ce jour. Null tant que rien n'est réglé.
  final String? startDay;
  final WorkSchedule general;

  /// Horaires propres à une boutique.
  final Map<String, WorkSchedule> shops;

  /// Jours fériés ou de fermeture.
  final List<String> closedDays;

  WorkSchedule scheduleFor(String shopId) => shops[shopId] ?? general;

  bool isWorkingDay(String day, String shopId) =>
      !closedDays.contains(day) && scheduleFor(shopId).days.contains(DateTime.parse('${day}T00:00:00Z').weekday);

  Map<String, dynamic> toMap() => {
        'startDay': startDay,
        'default': general.toMap(),
        'shops': {for (final e in shops.entries) e.key: e.value.toMap()},
        'closedDays': closedDays,
      };

  factory AttendanceSettings.fromMap(Map<String, dynamic>? m) {
    final general = WorkSchedule.fromMap(_map(m?['default']));
    return AttendanceSettings(
      startDay: m?['startDay'] as String?,
      general: general,
      shops: _map(m?['shops']).map((k, v) => MapEntry(k, WorkSchedule.fromMap(_map(v), general))),
      closedDays: [..._strings(m?['closedDays'])]..sort(),
    );
  }
}

/// Tablette de pointage enregistrée.
class AttendanceTablet {
  const AttendanceTablet({required this.id, required this.shopId, required this.name, required this.createdAt});
  final String id;
  final String shopId;
  final String name;
  final DateTime? createdAt;

  factory AttendanceTablet.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return AttendanceTablet(id: d.id, shopId: _str(m['shopId']), name: _str(m['name']), createdAt: _date(m['createdAt']));
  }
}

/// Personne affichée sur la tablette.
class TeamMember {
  const TeamMember({required this.uid, required this.name, required this.hasPunchCode});
  final String uid;
  final String name;
  final bool hasPunchCode;

  Map<String, dynamic> toMap() => {'uid': uid, 'name': name, 'hasPunchCode': hasPunchCode};

  factory TeamMember.fromMap(Map<String, dynamic> m) =>
      TeamMember(uid: _str(m['uid']), name: _str(m['name']), hasPunchCode: m['hasPunchCode'] == true);
}
