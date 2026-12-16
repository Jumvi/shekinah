import '../models/models.dart';

/// Bénéfice prévu d'une commande, si toutes ses pièces sont vendues au prix prévu.
class OrderProfit {
  const OrderProfit({required this.purchases, required this.sales, required this.fees, required this.chargesShare});

  final double purchases;
  final double sales;

  /// Frais propres à la commande : transport, douane…
  final double fees;

  /// Part des charges fixes d'un mois (loyers, salaires…) que cette commande doit couvrir.
  final double chargesShare;

  double get profit => sales - purchases;
  double get afterCharges => profit - fees - chargesShare;
}

/// Les charges d'un mois sont réparties selon le poids de la commande dans la marchandise
/// à vendre : achats ÷ (achats + valeur du stock actuel).
OrderProfit computeOrderProfit({
  required Iterable<OrderEstimateLine> lines,
  double fees = 0,
  double fixedCharges = 0,
  double stockValue = 0,
}) {
  final purchases = lines.fold<double>(0, (s, l) => s + l.purchases);
  final sales = lines.fold<double>(0, (s, l) => s + l.sales);
  return OrderProfit(
    purchases: purchases,
    sales: sales,
    fees: fees,
    chargesShare: purchases > 0 ? fixedCharges * purchases / (purchases + stockValue) : 0,
  );
}

/// Valeur du stock au coût moyen. Une quantité négative (vente avant l'entrée) ne compte pas.
double stockValueOf(Iterable<Product> products, Map<String, int> qtyByProduct) => products.fold(0, (s, p) {
      final qty = qtyByProduct[p.id] ?? 0;
      return qty > 0 ? s + qty * p.avgCost : s;
    });

Map<String, int> qtyByProductOf(Iterable<StockLevel> stock) {
  final result = <String, int>{};
  for (final s in stock) {
    result[s.productId] = (result[s.productId] ?? 0) + s.qty;
  }
  return result;
}
