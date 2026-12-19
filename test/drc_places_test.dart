import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/core/drc_places.dart';
import 'package:gestion_boutiques/features/owner/place_fields.dart';
import 'package:gestion_boutiques/models/models.dart';

void main() {
  test('26 provinces, sans doublon, Kinshasa et ses 24 communes', () {
    expect(drcProvinces.length, 26);
    expect(drcProvinces.map((p) => placeKey(p.name)).toSet().length, 26);
    expect(provinceNamed('kinshasa')!.cities['Kinshasa']!.length, 24);
    expect(provinceNamed('Lualaba')!.cities['Kolwezi'], ['Dilala', 'Manika']);
  });

  test('les noms se rapprochent sans accents ni « ville de »', () {
    expect(provinceNamed('Kasai-Central')?.name, 'Kasaï-Central');
    expect(provinceNamed('Province du Haut-Katanga')?.name, 'Haut-Katanga');
    expect(matchName(['Mbuji-Mayi'], 'Ville de Mbuji Mayi'), 'Mbuji-Mayi');
    expect(provinceOfCity('Kolwezi')?.name, 'Lualaba');
    expect(provinceNamed('Atlantide'), isNull);
  });

  test('adresse d’un point en ville (réponse OpenStreetMap)', () {
    final g = AddressGuess.fromNominatim({
      'address': {
        'house_number': '12',
        'road': 'Avenue Lumumba',
        'neighbourhood': 'Mutoshi',
        'suburb': 'Dilala',
        'city': 'Kolwezi',
        'state': 'Lualaba',
        'country': 'République démocratique du Congo',
      },
    });
    expect((g.province, g.city, g.territoire, g.commune, g.quartier, g.avenue, g.numero),
        ('Lualaba', 'Kolwezi', '', 'Dilala', 'Mutoshi', 'Lumumba', '12'));
  });

  test('réponses réelles d’OpenStreetMap (Kolwezi et Kinshasa-Gombe)', () {
    final kolwezi = AddressGuess.fromNominatim({
      'address': {'road': 'Avenue Lusanga', 'city': 'Kolwezi', 'county': 'Mutshatsha', 'state': 'Lualaba', 'country_code': 'cd'},
    });
    expect((kolwezi.province, kolwezi.city, kolwezi.territoire, kolwezi.avenue), ('Lualaba', 'Kolwezi', '', 'Lusanga'));
    final gombe = AddressGuess.fromNominatim({
      'address': {
        'house_number': '34',
        'road': 'Avenue Colonel Ebeya',
        'city': 'Révolution',
        'municipality': 'Gombe',
        'state': 'Kinshasa',
      },
    });
    expect((gombe.province, gombe.city, gombe.commune, gombe.quartier, gombe.avenue, gombe.numero),
        ('Kinshasa', 'Kinshasa', 'Gombe', 'Révolution', 'Colonel Ebeya', '34'));
  });

  test('autres réponses réelles : Lubumbashi, Selembao, Pende, Lemba', () {
    AddressGuess g(Map<String, dynamic> a) => AddressGuess.fromNominatim({'address': a});
    final lshi = g({
      'road': 'Avenue Mama Yemo', 'residential': 'avenue kapanga', 'suburb': 'Ujamara', 'city_district': 'Kiwele',
      'city': 'Lubumbashi', 'county': 'Ville de Lubumbashi', 'state': 'Haut-Katanga', 'country_code': 'cd',
    });
    expect((lshi.province, lshi.city, lshi.commune, lshi.quartier, lshi.avenue),
        ('Haut-Katanga', 'Lubumbashi', 'Lubumbashi', 'Ujamara', 'Mama Yemo'));
    final selembao = g({'road': 'Rue Kinsiona', 'suburb': 'Selembao', 'municipality': 'Selembao', 'state': 'Kinshasa'});
    expect((selembao.city, selembao.commune, selembao.quartier), ('Kinshasa', 'Selembao', ''));
    final pende = g({'road': 'Avenue Kabambare', 'city': 'Pende', 'municipality': 'Kinshasa', 'state': 'Kinshasa'});
    expect((pende.commune, pende.quartier, pende.avenue), ('Kinshasa', 'Pende', 'Kabambare'));
    final lemba = g({
      'road': 'Boulevard Salongo', 'residential': 'Cité Salongo-Sud', 'quarter': 'Livulu', 'city': 'Livulu',
      'municipality': 'Lemba', 'state': 'Kinshasa',
    });
    expect((lemba.commune, lemba.quartier), ('Lemba', 'Livulu'));
  });

  test('province par son code ISO ; position hors de la RDC signalée, rien repris', () {
    final iso = AddressGuess.fromNominatim({
      'address': {'road': 'Avenue Mitwaba', 'city': 'Kolwezi', 'ISO3166-2-lvl4': 'CD-LU', 'country_code': 'cd'},
    });
    expect((iso.province, iso.city, iso.missing.join(', ')), ('Lualaba', 'Kolwezi', 'commune, quartier, numéro'));
    final zambia = AddressGuess.fromNominatim({
      'display_name': 'Kitwe, Copperbelt, Zambie',
      'address': {'road': 'Freedom Avenue', 'city': 'Kitwe', 'state': 'Copperbelt', 'country_code': 'zm'},
    });
    expect((zambia.inDrc, zambia.country, zambia.avenue, zambia.label), (false, 'zm', '', 'Kitwe, Copperbelt, Zambie'));
  });

  test('une recherche moins précise complète sans écraser', () {
    const fine = AddressGuess(province: 'Lualaba', city: 'Kolwezi', avenue: 'Lusanga', country: 'cd');
    const wide = AddressGuess(province: 'Lualaba', city: 'Kolwezi', commune: 'Dilala', quartier: 'Mutoshi', avenue: 'Autre', country: 'cd');
    final m = fine.merge(wide);
    expect((m.commune, m.quartier, m.avenue), ('Dilala', 'Mutoshi', 'Lusanga'));
    // Une autre ville plus loin ne donne pas sa commune.
    expect(fine.merge(const AddressGuess(province: 'Lualaba', city: 'Likasi', commune: 'Panda', country: 'cd')).commune, '');
    expect(fine.merge(const AddressGuess(commune: 'X', country: 'zm')).commune, '');
  });

  test('adresse d’un point en territoire, province absente de la réponse', () {
    final g = AddressGuess.fromNominatim({
      'address': {'village': 'Kasaji', 'county': 'Territoire de Dilolo', 'state': 'Lualaba'},
    });
    expect((g.province, g.city, g.territoire, g.commune), ('Lualaba', '', 'Dilolo', ''));
    final kinshasa = AddressGuess.fromNominatim({
      'address': {'city': 'Kinshasa', 'city_district': 'Gombe', 'road': 'Boulevard du 30 Juin'},
    });
    expect((kinshasa.province, kinshasa.city, kinshasa.commune, kinshasa.avenue),
        ('Kinshasa', 'Kinshasa', 'Gombe', 'Boulevard du 30 Juin'));
    expect(AddressGuess.fromNominatim({}).isEmpty, isTrue);
  });

  test('adresse complète d’une boutique', () {
    const s = Shop(
        id: 'k', name: 'K', province: 'Lualaba', city: 'Kolwezi', commune: 'Dilala', avenue: 'Lumumba', numero: '12');
    expect(s.address, 'N° 12, avenue Lumumba, commune Dilala, Kolwezi, Lualaba');
    const t = Shop(id: 't', name: 'T', province: 'Lualaba', city: '', territoire: 'Dilolo', commune: 'Kasaji');
    expect(t.address, 'Kasaji, territoire de Dilolo, Lualaba');
  });

  testWidgets('province, ville puis commune dans les listes, ou « Autre… »', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Place place = (province: '', city: '', territoire: '', commune: '');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) => SingleChildScrollView(
              child: PlaceFields(value: place, onChanged: (v) => setState(() => place = v))),
        ),
      ),
    ));
    Future<void> pick(String field, String item) async {
      await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, field));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    await pick('Province', 'Lualaba');
    await pick('Ville ou territoire', 'Ville de Kolwezi');
    await pick('Commune', 'Manika');
    expect(place, (province: 'Lualaba', city: 'Kolwezi', territoire: '', commune: 'Manika'));

    // Changer de province efface la ville et la commune.
    await pick('Province', 'Haut-Katanga');
    expect(place, (province: 'Haut-Katanga', city: '', territoire: '', commune: ''));
    await pick('Ville ou territoire', 'Territoire de Kasenga');
    expect(find.widgetWithText(TextFormField, 'Cité, secteur ou chefferie'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Cité, secteur ou chefferie'), 'Kasenga-centre');
    expect(place, (province: 'Haut-Katanga', city: '', territoire: 'Kasenga', commune: 'Kasenga-centre'));

    // Un lieu absent des listes.
    await pick('Ville ou territoire', 'Autre…');
    await tester.enterText(find.widgetWithText(TextFormField, 'Ville'), 'Lwambo');
    expect((place.city, place.territoire), ('Lwambo', ''));
  });
}
