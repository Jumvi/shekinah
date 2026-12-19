/// Découpage administratif de la RDC : 26 provinces, leurs villes (avec leurs communes quand elles
/// sont connues) et leurs territoires. Sans réseau. Un lieu absent se saisit avec « Autre… ».
class DrcProvince {
  const DrcProvince(this.name, {this.cities = const {}, this.territoires = const []});

  final String name;

  /// Ville → communes (liste vide : communes à saisir).
  final Map<String, List<String>> cities;
  final List<String> territoires;
}

const drcProvinces = <DrcProvince>[
  DrcProvince('Bas-Uele', cities: {'Buta': []}, territoires: ['Aketi', 'Ango', 'Bambesa', 'Bondo', 'Buta', 'Poko']),
  DrcProvince('Équateur',
      cities: {'Mbandaka': ['Mbandaka', 'Wangata']},
      territoires: ['Basankusu', 'Bikoro', 'Bolomba', 'Bomongo', 'Ingende', 'Lukolela', 'Makanza']),
  DrcProvince('Haut-Katanga', cities: {
    'Lubumbashi': ['Annexe', 'Kamalondo', 'Kampemba', 'Katuba', 'Kenya', 'Lubumbashi', 'Rwashi'],
    'Likasi': ['Kikula', 'Likasi', 'Panda', 'Shituru'],
    'Kipushi': [],
  }, territoires: [
    'Kambove',
    'Kasenga',
    'Kipushi',
    'Mitwaba',
    'Pweto',
    'Sakania'
  ]),
  DrcProvince('Haut-Lomami',
      cities: {'Kamina': []}, territoires: ['Bukama', 'Kabongo', 'Kamina', 'Kaniama', 'Malemba-Nkulu']),
  DrcProvince('Haut-Uele',
      cities: {'Isiro': []}, territoires: ['Dungu', 'Faradje', 'Niangara', 'Rungu', 'Wamba', 'Watsa']),
  DrcProvince('Ituri',
      cities: {'Bunia': ['Mbunya', 'Nyakasanza', 'Shari']},
      territoires: ['Aru', 'Djugu', 'Irumu', 'Mahagi', 'Mambasa']),
  DrcProvince('Kasaï',
      cities: {'Tshikapa': ['Dibumba I', 'Dibumba II', 'Kanzala', 'Mabondo', 'Mbumba']},
      territoires: ['Dekese', 'Ilebo', 'Kamonia', 'Luebo', 'Mweka']),
  DrcProvince('Kasaï-Central',
      cities: {'Kananga': ['Kananga', 'Katoka', 'Lukonga', 'Ndesha', 'Nganza']},
      territoires: ['Demba', 'Dibaya', 'Dimbelenge', 'Kazumba', 'Luiza']),
  DrcProvince('Kasaï-Oriental',
      cities: {'Mbuji-Mayi': ['Bipemba', 'Dibindi', 'Diulu', 'Kanshi', 'Muya']},
      territoires: ['Kabeya-Kamwanga', 'Katanda', 'Lupatapata', 'Miabi', 'Tshilenge']),
  DrcProvince('Kinshasa', cities: {
    'Kinshasa': [
      'Bandalungwa',
      'Barumbu',
      'Bumbu',
      'Gombe',
      'Kalamu',
      'Kasa-Vubu',
      'Kimbanseke',
      'Kinshasa',
      'Kintambo',
      'Kisenso',
      'Lemba',
      'Limete',
      'Lingwala',
      'Makala',
      'Maluku',
      'Masina',
      'Matete',
      'Mont-Ngafula',
      'Ndjili',
      'Ngaba',
      'Ngaliema',
      'Ngiri-Ngiri',
      'Nsele',
      'Selembao',
    ],
  }),
  DrcProvince('Kongo-Central', cities: {
    'Matadi': ['Matadi', 'Mvuzi', 'Nzanza'],
    'Boma': ['Boma', 'Kabondo', 'Nzadi'],
    'Mbanza-Ngungu': [],
  }, territoires: [
    'Kasangulu',
    'Kimvula',
    'Lukula',
    'Luozi',
    'Madimba',
    'Mbanza-Ngungu',
    'Moanda',
    'Seke-Banza',
    'Songololo',
    'Tshela'
  ]),
  DrcProvince('Kwango', cities: {'Kenge': []}, territoires: ['Feshi', 'Kahemba', 'Kasongo-Lunda', 'Kenge', 'Popokabaka']),
  DrcProvince('Kwilu', cities: {
    'Bandundu': ['Basoko', 'Disasi', 'Mayoyo'],
    'Kikwit': ['Kazamba', 'Lukemi', 'Lukolela', 'Nzinda'],
  }, territoires: [
    'Bagata',
    'Bulungu',
    'Gungu',
    'Idiofa',
    'Masi-Manimba'
  ]),
  DrcProvince('Lomami',
      cities: {'Kabinda': [], 'Mwene-Ditu': []},
      territoires: ['Kabinda', 'Kamiji', 'Lubao', 'Luilu', 'Ngandajika']),
  DrcProvince('Lualaba',
      cities: {'Kolwezi': ['Dilala', 'Manika']},
      territoires: ['Dilolo', 'Kapanga', 'Lubudi', 'Mutshatsha', 'Sandoa']),
  DrcProvince('Mai-Ndombe',
      cities: {'Inongo': []}, territoires: ['Bolobo', 'Inongo', 'Kiri', 'Kutu', 'Kwamouth', 'Mushie', 'Oshwe', 'Yumbi']),
  DrcProvince('Maniema',
      cities: {'Kindu': ['Alunguli', 'Kasuku', 'Mikelenge']},
      territoires: ['Kabambare', 'Kailo', 'Kasongo', 'Kibombo', 'Lubutu', 'Pangi', 'Punia']),
  DrcProvince('Mongala', cities: {'Lisala': []}, territoires: ['Bongandanga', 'Bumba', 'Lisala']),
  DrcProvince('Nord-Kivu', cities: {
    'Goma': ['Goma', 'Karisimbi'],
    'Butembo': ['Bulengera', 'Kimemi', 'Mususa', 'Vulamba'],
    'Beni': ['Beu', 'Bungulu', 'Mulekera', 'Ruwenzori'],
  }, territoires: [
    'Beni',
    'Lubero',
    'Masisi',
    'Nyiragongo',
    'Rutshuru',
    'Walikale'
  ]),
  DrcProvince('Nord-Ubangi',
      cities: {'Gbadolite': ['Gbadolite', 'Molegbe', 'Nganza']},
      territoires: ['Bosobolo', 'Businga', 'Mobayi-Mbongo', 'Yakoma']),
  DrcProvince('Sankuru',
      cities: {'Lusambo': []}, territoires: ['Katako-Kombe', 'Kole', 'Lodja', 'Lomela', 'Lubefu', 'Lusambo']),
  DrcProvince('Sud-Kivu', cities: {
    'Bukavu': ['Bagira', 'Ibanda', 'Kadutu'],
    'Uvira': ['Kalundu', 'Kavimvira', 'Mulongwe'],
  }, territoires: [
    'Fizi',
    'Idjwi',
    'Kabare',
    'Kalehe',
    'Mwenga',
    'Shabunda',
    'Uvira',
    'Walungu'
  ]),
  DrcProvince('Sud-Ubangi', cities: {'Gemena': [], 'Zongo': []}, territoires: ['Budjala', 'Gemena', 'Kungu', 'Libenge']),
  DrcProvince('Tanganyika',
      cities: {'Kalemie': []}, territoires: ['Kabalo', 'Kalemie', 'Kongolo', 'Manono', 'Moba', 'Nyunzu']),
  DrcProvince('Tshopo',
      cities: {'Kisangani': ['Kabondo', 'Kisangani', 'Lubunga', 'Makiso', 'Mangobo', 'Tshopo']},
      territoires: ['Bafwasende', 'Banalia', 'Basoko', 'Isangi', 'Opala', 'Ubundu', 'Yahuma']),
  DrcProvince('Tshuapa',
      cities: {'Boende': []}, territoires: ['Befale', 'Boende', 'Bokungu', 'Djolu', 'Ikela', 'Monkoto']),
];

/// Pour comparer des noms : sans accents, sans casse, sans « ville de », « commune de »…
String placeKey(String s) {
  const accents = {'à': 'a', 'â': 'a', 'ä': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c'};
  var k = s.toLowerCase().trim();
  k = k.split('').map((c) => accents[c] ?? c).join();
  k = k.replaceAll(RegExp(r'^(province|ville|commune|territoire|cite|cité)\s+(de\s+la\s+|du\s+|de\s+l.|de\s+|d.)?'), '');
  return k.replaceAll(RegExp(r'[^a-z0-9]+'), '');
}

/// Le nom de la liste qui correspond à [name], ou null.
String? matchName(Iterable<String> names, String? name) {
  if (name == null || name.trim().isEmpty) return null;
  final key = placeKey(name);
  for (final n in names) {
    if (placeKey(n) == key) return n;
  }
  return null;
}

DrcProvince? provinceNamed(String? name) {
  final n = matchName(drcProvinces.map((p) => p.name), name);
  return n == null ? null : drcProvinces.firstWhere((p) => p.name == n);
}

/// Province d'une ville connue (« Kolwezi » → Lualaba), pour les boutiques déjà créées sans province.
DrcProvince? provinceOfCity(String? city) {
  for (final p in drcProvinces) {
    if (matchName(p.cities.keys, city) != null) return p;
  }
  return null;
}

/// Adresse trouvée par OpenStreetMap à partir d'un point, rapprochée des listes ci-dessus.
class AddressGuess {
  const AddressGuess({
    this.province = '',
    this.city = '',
    this.territoire = '',
    this.commune = '',
    this.quartier = '',
    this.avenue = '',
    this.numero = '',
  });

  final String province;
  final String city;
  final String territoire;
  final String commune;
  final String quartier;
  final String avenue;
  final String numero;

  bool get isEmpty => [province, city, territoire, commune, quartier, avenue, numero].every((s) => s.isEmpty);

  /// Réponse de Nominatim /reverse (format jsonv2, addressdetails=1).
  /// Les champs d'OpenStreetMap varient selon la ville : à Kinshasa, `city` peut être le quartier et
  /// `municipality` la commune ; on rapproche donc chaque champ des listes avant de le placer.
  factory AddressGuess.fromNominatim(Map<String, dynamic> json) {
    final a = (json['address'] as Map?)?.cast<String, dynamic>() ?? const {};
    String raw(String k) => '${a[k] ?? ''}'.trim();
    String first(List<String> keys) => keys.map(raw).firstWhere((v) => v.isNotEmpty, orElse: () => '');
    const placeKeys = ['city', 'town', 'municipality', 'village', 'county', 'state_district'];
    const communeKeys = ['city_district', 'borough', 'municipality', 'suburb', 'city', 'town', 'village'];
    final used = <String>{};
    String? matchIn(Iterable<String> names, List<String> keys) {
      for (final k in keys) {
        final m = matchName(names, raw(k));
        if (m != null) {
          used.add(k);
          return m;
        }
      }
      return null;
    }

    var province = provinceNamed(first(['state', 'province', 'region']));
    // Province absente : celle de la ville trouvée.
    if (province == null) {
      for (final k in placeKeys) {
        province = provinceOfCity(raw(k));
        if (province != null) break;
      }
    }
    final p = province;
    var city = p == null ? null : matchIn(p.cities.keys, placeKeys);
    // Province-ville (Kinshasa) : une seule ville et pas de territoire.
    if (city == null && p != null && p.territoires.isEmpty && p.cities.length == 1) city = p.cities.keys.first;
    final territoire = city != null || p == null ? '' : matchIn(p.territoires, placeKeys) ?? '';
    final communes = city == null ? const <String>[] : p!.cities[city]!;
    var commune = matchIn(communes, communeKeys) ?? '';
    if (commune.isEmpty) {
      final k = ['city_district', 'borough', 'suburb'].firstWhere((k) => raw(k).isNotEmpty, orElse: () => '');
      if (k.isNotEmpty) {
        commune = raw(k);
        used.add(k);
      }
    }
    // Quartier : champ prévu pour, sinon un nom de lieu resté sans emploi (« Révolution » à la Gombe).
    var quartier = first(['neighbourhood', 'quarter', 'residential', 'hamlet']);
    if (quartier.isEmpty) {
      for (final k in ['suburb', 'city', 'town', 'village']) {
        if (!used.contains(k) && raw(k).isNotEmpty && (city != null || territoire.isNotEmpty)) {
          quartier = raw(k);
          used.add(k);
          break;
        }
      }
    }
    final road = first(['road', 'pedestrian', 'street']);
    return AddressGuess(
      province: p?.name ?? '',
      city: city ?? (territoire.isEmpty ? first(['city', 'town', 'village']) : ''),
      territoire: territoire,
      commune: commune,
      quartier: quartier,
      avenue: road.replaceFirst(RegExp(r'^(avenue|av\.?)\s+', caseSensitive: false), ''),
      numero: raw('house_number'),
    );
  }
}
