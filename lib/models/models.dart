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

  static const all = [dashboard, createProduct, setPrice, orders, shopExpenses];

  static String label(String p) => switch (p) {
        dashboard => 'Tableau de bord de sa boutique',
        createProduct => 'Ajouter des produits',
        setPrice => 'Fixer les prix',
        orders => 'Préparer les commandes',
        shopExpenses => 'Dépenses de sa boutique',
        _ => p,
      };

  static String description(String p) => switch (p) {
        dashboard => 'Ventes, dépenses et bénéfice de sa boutique',
        createProduct => 'Nouveau produit avec son prix, validé par vous',
        setPrice => 'Proposer un nouveau prix, validé par vous',
        orders => 'Voir les ruptures et les produits demandés',
        shopExpenses => 'Voir toutes les dépenses de sa boutique',
        _ => '',
      };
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
  }) : realRole = realRole ?? role;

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
      shopId: admin ? m['viewShopId'] as String? : m['shopId'] as String?,
      homeShopId: m['shopId'] as String?,
      active: m['active'] == true,
      permissions: _strings(m['permissions']),
    );
  }
}

// ---------------------------------------------------------------------------
// Boutiques, catalogue, réglages
// ---------------------------------------------------------------------------

class Shop {
  const Shop({required this.id, required this.name, required this.city});
  final String id;
  final String name;
  final String city;

  factory Shop.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Shop(id: d.id, name: _str(m['name']), city: _str(m['city']));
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
  const Movement({required this.id, required this.type, required this.shopId, required this.qty, required this.createdAt});
  final String id;
  final String type;
  final String shopId;
  final int qty;
  final DateTime? createdAt;

  String get label => switch (type) {
        'sale' => 'Vente',
        'return' => 'Retour',
        'exchange' => 'Échange',
        'entry' => 'Entrée de stock',
        'damaged' => 'Pièce abîmée',
        'transfer_out' => 'Transfert envoyé',
        'transfer_in' => 'Transfert reçu',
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
  const SaleLine({required this.productId, required this.name, required this.qty, required this.unitPrice});
  final String productId;
  final String name;
  final int qty;
  final double unitPrice;

  double get total => qty * unitPrice;

  Map<String, dynamic> toMap() => {'productId': productId, 'name': name, 'qty': qty, 'unitPrice': unitPrice};

  factory SaleLine.fromMap(Map<String, dynamic> m) =>
      SaleLine(productId: _str(m['productId']), name: _str(m['name']), qty: _int(m['qty']), unitPrice: _num(m['unitPrice']));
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
  });

  final String id;
  final String type;
  final String shopId;
  final String sellerId;
  final List<SaleLine> lines;
  final double total;
  final String paymentMode;
  final String status;
  final DateTime? createdAt;

  bool get isCompleted => status == 'completed';

  factory Sale.fromDoc(Doc d) {
    final m = d.data() ?? const {};
    return Sale(
      id: d.id,
      type: _str(m['type']),
      shopId: _str(m['shopId']),
      sellerId: _str(m['sellerId']),
      lines: ((m['lines'] as List?) ?? const []).map((e) => SaleLine.fromMap(_map(e))).toList(),
      total: _num(m['total']),
      paymentMode: _str(m['paymentMode']),
      status: _str(m['status']),
      createdAt: _date(m['createdAt']),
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
