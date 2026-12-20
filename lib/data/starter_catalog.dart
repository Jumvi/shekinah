import '../models/models.dart';

/// Catalogue de départ : pièces déjà classées (engin, marque, catégorie) que le propriétaire
/// importe en un geste, puis complète (quantités, photos, prix manquants).
///
/// Deux sources :
/// - le cahier de ventes du client (03/12/2026), prix de vente en FC ;
/// - des pièces courantes pour chaque engin, sans prix (0 : la caisse refuse de les vendre
///   tant que le propriétaire n'a pas fixé le prix).
///
/// Références : un code interne lisible (MARQUE-CAT-NNN), ou la référence standard
/// quand il en existe une (roulements). Aucun numéro d'origine constructeur n'est inventé.

/// Taux du cahier : 17 155 000 FC = 7 300 $.
const starterFcPerUsd = 2350.0;

const tricycle = 'Tricycle';
const moto = 'Moto';
const anyEngine = 'Toutes';

const universalBrand = 'Universel';

const brandsByEngine = {
  tricycle: ['Bajaj RE', 'TVS King', 'SK'],
  moto: ['Bajaj Boxer', 'Haojue'],
};

/// Catégories du catalogue de départ (les 8 d'origine et 3 nouvelles).
const starterCategories = [
  'Moteur',
  'Embrayage',
  'Transmission',
  'Freinage',
  'Roues',
  'Suspension & direction',
  'Roulements',
  'Électricité',
  'Filtres',
  'Commandes',
  'Carrosserie',
];

const _brandCodes = {
  'Bajaj RE': 'BRE',
  'TVS King': 'TVK',
  'SK': 'SK',
  'Bajaj Boxer': 'BXR',
  'Haojue': 'HJ',
  universalBrand: 'UNI',
};

const _categoryCodes = {
  'Moteur': 'MOT',
  'Embrayage': 'EMB',
  'Transmission': 'TRA',
  'Freinage': 'FRN',
  'Roues': 'ROU',
  'Suspension & direction': 'SUS',
  'Roulements': 'RLM',
  'Électricité': 'ELE',
  'Filtres': 'FIL',
  'Commandes': 'CMD',
  'Carrosserie': 'CAR',
};

class StarterPart {
  const StarterPart({
    required this.name,
    required this.engine,
    required this.brand,
    required this.category,
    required this.reference,
    this.priceFc = 0,
    this.fromNotebook = false,
    this.note,
  });

  final String name;
  final String engine;
  final String brand;
  final String category;
  final String reference;

  /// Prix de vente en francs congolais ; 0 = à fixer par le propriétaire.
  final double priceFc;
  final bool fromNotebook;

  /// Ce que le cahier disait mot pour mot, quand la lecture est à confirmer.
  final String? note;

  double get priceUsd => fcToUsd(priceFc);

  Product toProduct() => Product(
        id: '',
        name: name,
        reference: reference,
        engine: engine,
        brand: brand,
        category: category,
        price: priceUsd,
        avgCost: 0,
        totalQty: 0,
      );
}

/// Arrondi au centime : 60 000 FC → 25,53 $.
double fcToUsd(double fc) => (fc / starterFcPerUsd * 100).round() / 100;

// ---------------------------------------------------------------------------
// Relevé du cahier
// ---------------------------------------------------------------------------

typedef _Line = (String name, String category, double fc, String? note);

/// Pages « BAJAJ ORIGINAL » et leurs suites (articles 1 à 44). Classées en tricycle :
/// pare-brise, essuie-glace, maître-cylindre et triangle avant sont des pièces de Bajaj RE.
const List<_Line> _bajajNotebook = [
  ('Carburateur', 'Moteur', 60000, null),
  ('Culasse', 'Moteur', 125000, null),
  ('Rétroviseur', 'Carrosserie', 13000, null),
  ('Armature de démarreur', 'Électricité', 45000, 'Écrit « AMATIR » : à vérifier'),
  ('Démarreur', 'Électricité', 129000, null),
  ('Cylindre (kit)', 'Moteur', 105000, null),
  ('Disque d’embrayage simple', 'Embrayage', 35000, null),
  ('Triangle avant', 'Suspension & direction', 0, 'Prix non noté'),
  ('Disques d’embrayage complets (jeu)', 'Embrayage', 58500, null),
  ('Plateau d’embrayage simple', 'Embrayage', 60000, null),
  ('Maître-cylindre de frein', 'Freinage', 75000, null),
  ('Bendix', 'Électricité', 70000, null),
  ('Arbre à cames', 'Moteur', 35000, null),
  ('Amortisseur', 'Suspension & direction', 35000, null),
  ('Plateau d’embrayage complet', 'Embrayage', 130000, null),
  ('Piston', 'Moteur', 28500, null),
  ('Câble d’accélérateur', 'Commandes', 12000, null),
  ('Soupape', 'Moteur', 18000, null),
  ('Chaîne de distribution', 'Moteur', 21000, 'Écrit « chaîne tender »'),
  ('Coupelle de soupape', 'Moteur', 5000, 'Écrit « coupel »'),
  ('Poussoir de tendeur', 'Moteur', 25000, 'Écrit « pousse tender »'),
  ('Pompe à huile', 'Moteur', 25000, null),
  ('Roulement de cale', 'Roulements', 10000, null),
  ('Roulement de vilebrequin', 'Roulements', 15000, null),
  ('Pare-brise', 'Carrosserie', 185000, null),
  ('Faisceau électrique avant', 'Électricité', 45000, 'Écrit « instalat° AV »'),
  ('Faisceau électrique arrière', 'Électricité', 60000, 'Écrit « instalat° ARR »'),
  ('Guidon', 'Suspension & direction', 75000, null),
  ('Axe avant', 'Suspension & direction', 0, 'Prix non noté'),
  ('Filtre à huile', 'Filtres', 5000, null),
  ('Fourche', 'Suspension & direction', 220000, null),
  ('Culbuteur', 'Moteur', 13000, null),
  ('Engrenage', 'Transmission', 0, 'Prix non noté'),
];

/// Page « SK » (sens de « SK » à confirmer : marque ou qualité adaptable).
const List<_Line> _skNotebook = [
  ('Filtre à air', 'Filtres', 30000, null),
  ('Bocal de liquide de frein', 'Freinage', 15000, 'Écrit « bocal »'),
  ('Tambour de frein', 'Freinage', 35000, null),
  ('Jante', 'Roues', 45000, 'Écrit « gente »'),
  ('Récepteur de frein', 'Freinage', 13000, null),
  ('Disque d’embrayage simple', 'Embrayage', 15000, null),
  ('Soupape', 'Moteur', 12000, null),
  ('Triangle avant', 'Suspension & direction', 63000, null),
  ('Porte-disque', 'Embrayage', 35000, null),
  ('Nipple', 'Moteur', 8000, 'Écrit « niple » : à vérifier'),
  ('Essuie-glace', 'Carrosserie', 10000, null),
  ('Biellette', 'Suspension & direction', 15000, null),
  ('Disques d’embrayage complets (jeu)', 'Embrayage', 60000, null),
  ('Pivot', 'Suspension & direction', 10000, null),
  ('Roulement de cale', 'Roulements', 4000, null),
  ('Flasque', 'Roues', 25000, null),
  ('Pneu', 'Roues', 75000, null),
  ('Pare-brise', 'Carrosserie', 120000, null),
];

// ---------------------------------------------------------------------------
// Pièces courantes (sans prix)
// ---------------------------------------------------------------------------

typedef _Common = (String name, String category);

const List<_Common> _commonBoth = [
  ('Bougie', 'Électricité'),
  ('Filtre à air', 'Filtres'),
  ('Filtre à huile', 'Filtres'),
  ('Filtre à essence', 'Filtres'),
  ('Câble d’embrayage', 'Commandes'),
  ('Câble de frein', 'Commandes'),
  ('Câble de compteur', 'Commandes'),
  ('Câble d’accélérateur', 'Commandes'),
  ('Levier de frein', 'Commandes'),
  ('Levier d’embrayage', 'Commandes'),
  ('Poignée des gaz', 'Commandes'),
  ('Kit joints moteur', 'Moteur'),
  ('Segments de piston', 'Moteur'),
  ('Piston', 'Moteur'),
  ('Cylindre (kit)', 'Moteur'),
  ('Soupape', 'Moteur'),
  ('Culbuteur', 'Moteur'),
  ('Arbre à cames', 'Moteur'),
  ('Carburateur', 'Moteur'),
  ('Disque d’embrayage simple', 'Embrayage'),
  ('Ressorts d’embrayage', 'Embrayage'),
  ('Pneu', 'Roues'),
  ('Chambre à air', 'Roues'),
  ('Jante', 'Roues'),
  ('Amortisseur', 'Suspension & direction'),
  ('Rétroviseur', 'Carrosserie'),
  ('Ampoule de phare', 'Électricité'),
  ('Ampoule de clignotant', 'Électricité'),
  ('Régulateur', 'Électricité'),
  ('Bobine d’allumage', 'Électricité'),
  ('CDI', 'Électricité'),
  ('Stator (magnéto)', 'Électricité'),
  ('Klaxon', 'Électricité'),
  ('Commodo', 'Électricité'),
  ('Démarreur', 'Électricité'),
  ('Bendix', 'Électricité'),
  ('Batterie 12V', 'Électricité'),
];

const List<_Common> _commonTricycle = [
  ('Mâchoires de frein', 'Freinage'),
  ('Maître-cylindre de frein', 'Freinage'),
  ('Récepteur de frein', 'Freinage'),
  ('Tambour de frein', 'Freinage'),
  ('Flasque', 'Roues'),
  ('Triangle avant', 'Suspension & direction'),
  ('Croisillon', 'Transmission'),
  ('Câble de marche arrière', 'Commandes'),
  ('Levier de vitesse', 'Commandes'),
  ('Essuie-glace', 'Carrosserie'),
  ('Moteur d’essuie-glace', 'Électricité'),
  ('Pare-brise', 'Carrosserie'),
  ('Bâche', 'Carrosserie'),
];

const List<_Common> _commonMoto = [
  ('Plaquettes de frein avant', 'Freinage'),
  ('Mâchoires de frein arrière', 'Freinage'),
  ('Kit chaîne, pignon et couronne', 'Transmission'),
  ('Rayons', 'Roues'),
  ('Tube de fourche', 'Suspension & direction'),
  ('Joint spi de fourche', 'Suspension & direction'),
  ('Selle', 'Carrosserie'),
  ('Garde-boue avant', 'Carrosserie'),
];

/// Roulements à référence standard : les mêmes pour toutes les marques, une seule fiche chacun.
const List<(String ref, double fc, bool notebook)> _bearings = [
  ('6201', 0, false),
  ('6202', 0, false),
  ('6203', 0, false),
  ('6204', 2500, true), // Page « SK », article 19.
  ('6301', 0, false),
  ('6302', 0, false),
];

// ---------------------------------------------------------------------------
// Assemblage
// ---------------------------------------------------------------------------

/// Toutes les pièces du catalogue de départ, dans un ordre stable (les références en dépendent).
final List<StarterPart> starterCatalog = _build();

List<StarterPart> _build() {
  final parts = <StarterPart>[];
  final counters = <String, int>{};

  String nextRef(String brand, String category) {
    final prefix = '${_brandCodes[brand]}-${_categoryCodes[category]}';
    final n = (counters[prefix] ?? 0) + 1;
    counters[prefix] = n;
    return '$prefix-${n.toString().padLeft(3, '0')}';
  }

  void addBrand(String engine, String brand, List<_Line> notebook) {
    final seen = <String>{};
    for (final (name, category, fc, note) in notebook) {
      seen.add(normalizeProductName(name));
      parts.add(StarterPart(
        name: name,
        engine: engine,
        brand: brand,
        category: category,
        reference: nextRef(brand, category),
        priceFc: fc,
        fromNotebook: true,
        note: note,
      ));
    }
    final common = [..._commonBoth, ...(engine == tricycle ? _commonTricycle : _commonMoto)];
    for (final (name, category) in common) {
      if (!seen.add(normalizeProductName(name))) continue;
      parts.add(StarterPart(
        name: name,
        engine: engine,
        brand: brand,
        category: category,
        reference: nextRef(brand, category),
      ));
    }
  }

  addBrand(tricycle, 'Bajaj RE', _bajajNotebook);
  addBrand(tricycle, 'TVS King', const []);
  addBrand(tricycle, 'SK', _skNotebook);
  addBrand(moto, 'Bajaj Boxer', const []);
  addBrand(moto, 'Haojue', const []);

  for (final (ref, fc, notebook) in _bearings) {
    parts.add(StarterPart(
      name: 'Roulement $ref',
      engine: anyEngine,
      brand: universalBrand,
      category: 'Roulements',
      reference: ref,
      priceFc: fc,
      fromNotebook: notebook,
    ));
  }
  return parts;
}
