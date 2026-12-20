import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/data/demo_repository.dart';
import 'package:gestion_boutiques/data/starter_catalog.dart';
import 'package:gestion_boutiques/models/models.dart';

void main() {
  test('chaque pièce est unique (nom, marque, engin) et a sa propre référence', () {
    final keys = starterCatalog.map((p) => productKey(p.toProduct())).toList();
    expect(keys.toSet().length, keys.length);
    final refs = starterCatalog.map((p) => p.reference).toList();
    expect(refs.toSet().length, refs.length);
    expect(refs.every((r) => r.isNotEmpty), isTrue);
  });

  test('classement : catégories connues, marques rangées sous leur engin', () {
    for (final p in starterCatalog) {
      expect(starterCategories, contains(p.category), reason: p.name);
      if (p.brand != universalBrand) expect(brandsByEngine[p.engine], contains(p.brand), reason: p.name);
    }
  });

  test('prix du cahier convertis au taux de 2 350 FC/\$', () {
    expect(fcToUsd(60000), 25.53);
    final carbu = starterCatalog.firstWhere((p) => p.brand == 'Bajaj RE' && p.name == 'Carburateur');
    expect(carbu.fromNotebook, isTrue);
    expect(carbu.toProduct().price, 25.53);
    final bearing = starterCatalog.firstWhere((p) => p.reference == '6204');
    expect(bearing.priceUsd, 1.06);
    // Les pièces ajoutées hors cahier sont à prix à fixer.
    expect(starterCatalog.where((p) => !p.fromNotebook).every((p) => p.priceFc == 0), isTrue);
  });

  test('import : stock à 0, listes complétées, un second import n\'ajoute rien', () async {
    final repo = DemoRepository();
    final before = (await repo.products().first).length;
    final parts = [for (final p in starterCatalog.where((p) => p.brand == 'SK')) p.toProduct()];

    final first = await repo.importStarterProducts(parts);
    expect(first.added + first.skipped, parts.length);
    expect(first.added, greaterThan(0));

    final products = await repo.products().first;
    expect(products.length, before + first.added);
    final sk = products.where((p) => p.brand == 'SK');
    expect(sk.every((p) => p.totalQty == 0 && p.avgCost == 0), isTrue);

    final catalog = await repo.catalog().first;
    expect(catalog.brands, contains('SK'));
    expect(catalog.categories, contains('Suspension & direction'));

    final second = await repo.importStarterProducts(parts);
    expect(second.added, 0);
    expect(second.skipped, parts.length);
  });
}
