import 'dart:math';

import '../models/models.dart';

/// Motifs proposés au vendeur ; « Autre » demande une précision.
const discountReasons = ['Grande quantité', 'Client fidèle', 'Pièce défraîchie', otherDiscountReason];
const otherDiscountReason = 'Autre';

double _cents(double n) => (n * 100).round() / 100;

/// Réduction d'une vente, comparée au prix catalogue. [undeclared] : une ligne est sous le
/// catalogue sans avoir été signalée. Même calcul que saleDiscount() dans functions/src/stock.ts.
({List<SaleLine> lines, double total, bool undeclared}) saleDiscount(
    List<SaleLine> lines, double Function(String productId) catalogPrice) {
  var total = 0.0;
  var undeclared = false;
  final priced = [
    for (final l in lines)
      () {
        final reference = max(l.listPrice ?? 0, catalogPrice(l.productId)).toDouble();
        final gap = _cents(reference - l.unitPrice);
        if (l.qty <= 0 || gap <= 0) return l.copyWith(listPrice: l.unitPrice);
        total += gap * l.qty;
        if (_cents((l.listPrice ?? 0) - l.unitPrice) <= 0) undeclared = true;
        return l.copyWith(listPrice: reference);
      }(),
  ];
  return (lines: priced, total: _cents(total), undeclared: undeclared);
}

/// Réduction déclarée par le vendeur, d'après les prix catalogue de son panier.
double declaredDiscount(List<SaleLine> lines) => _cents(lines.fold(0, (s, l) => s + l.discount * l.qty));
