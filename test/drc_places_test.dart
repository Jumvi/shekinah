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
