import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../app/theme.dart';
import '../../core/drc_places.dart';
import '../../core/format.dart';
import '../../core/geocode.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import 'place_fields.dart';

/// Ouvre l'adresse et l'emplacement d'une boutique.
Future<void> openShopLocation(BuildContext context, Shop shop) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ShopLocationScreen(shop: shop)));

/// Adresse de la boutique et point sur la carte. Le pointage n'est accepté
/// que dans le rayon autour de ce point (contrôlé par le serveur).
class ShopLocationScreen extends ConsumerStatefulWidget {
  const ShopLocationScreen({super.key, required this.shop});

  final Shop shop;

  @override
  ConsumerState<ShopLocationScreen> createState() => _ShopLocationScreenState();
}

class _ShopLocationScreenState extends ConsumerState<ShopLocationScreen> {
  /// Centre de Kolwezi, quand la boutique n'a pas encore de point.
  static const _fallback = LatLng(-10.7167, 25.4667);

  late Place place = (
    // Boutique créée avant les listes : la province se déduit de la ville quand elle est connue.
    province: widget.shop.province.isNotEmpty ? widget.shop.province : provinceOfCity(widget.shop.city)?.name ?? '',
    city: widget.shop.city,
    territoire: widget.shop.territoire,
    commune: widget.shop.commune,
  );
  late final _quartier = TextEditingController(text: widget.shop.quartier);
  late final _avenue = TextEditingController(text: widget.shop.avenue);
  late final _numero = TextEditingController(text: widget.shop.numero);
  late final _radius = TextEditingController(text: '${widget.shop.radius}');
  final _map = MapController();

  late LatLng? point = widget.shop.hasLocation ? LatLng(widget.shop.lat!, widget.shop.lng!) : null;

  /// Précision du GPS quand le point vient de « Je suis sur place » ; null s'il a été placé à la main.
  double? accuracy;
  AddressGuess? guess;
  int revision = 0;
  int _lookup = 0;
  bool searching = false;
  bool locating = false;
  bool reversing = false;
  bool busy = false;
  String? message;
  Tone tone = Tone.info;

  @override
  void dispose() {
    for (final c in [_quartier, _avenue, _numero, _radius]) {
      c.dispose();
    }
    super.dispose();
  }

  void _say(String text, [Tone t = Tone.info]) => setState(() {
        message = text;
        tone = t;
      });

  void _place(LatLng p, {bool move = true, double? gps}) {
    setState(() {
      point = p;
      accuracy = gps;
    });
    if (move) _map.move(p, 17);
    _fillFromPoint(p);
  }

  /// Adresse du point : remplit les champs vides, ou tous si [overwrite].
  Future<void> _fillFromPoint(LatLng p) async {
    final ticket = ++_lookup;
    setState(() => reversing = true);
    final g = await reverseAddress(p.latitude, p.longitude);
    if (!mounted || ticket != _lookup) return;
    setState(() {
      reversing = false;
      guess = g;
    });
    if (g == null) {
      return _say('Point placé. Adresse introuvable pour ce point (ou pas de connexion) : complétez les champs.', Tone.warning);
    }
    final filled = _apply(g, overwrite: false);
    _say(filled.isEmpty
        ? 'Point placé. Les champs étaient déjà remplis ; « Remplacer par l’adresse trouvée » les écrase.'
        : 'Point placé. Rempli d’après la carte : ${filled.join(', ')}. Vérifiez avant d’enregistrer.');
  }

  /// Rend les noms des champs remplis.
  List<String> _apply(AddressGuess g, {required bool overwrite}) {
    final filled = <String>[];
    String take(String label, String current, String found) {
      if (found.isEmpty || (!overwrite && current.isNotEmpty) || current == found) return current;
      filled.add(label);
      return found;
    }

    void field(String label, TextEditingController c, String found) => c.text = take(label, c.text.trim(), found);

    // La ville ou le territoire ne valent que dans leur province.
    final sameProvince = place.province.isEmpty || g.province.isEmpty || place.province == g.province;
    final province = take('province', place.province, g.province);
    final localityEmpty = place.city.isEmpty && place.territoire.isEmpty;
    final replaceLocality = (overwrite || localityEmpty || !sameProvince) && (g.city.isNotEmpty || g.territoire.isNotEmpty);
    if (replaceLocality && (g.city != place.city || g.territoire != place.territoire)) {
      filled.add(g.city.isNotEmpty ? 'ville' : 'territoire');
    }
    final city = replaceLocality ? g.city : place.city;
    final territoire = replaceLocality ? g.territoire : place.territoire;
    final commune = take('commune', replaceLocality && !overwrite && place.city != g.city ? '' : place.commune, g.commune);
    setState(() {
      place = (province: province, city: city, territoire: territoire, commune: commune);
      revision++;
    });
    field('quartier', _quartier, g.quartier);
    field('avenue', _avenue, g.avenue);
    field('numéro', _numero, g.numero);
    return filled;
  }

  /// Du plus précis au plus large : si l'avenue est inconnue de la carte, on cherche le quartier, etc.
  Future<void> _search() async {
    final parts = [
      if (_avenue.text.trim().isNotEmpty) '${_numero.text.trim()} avenue ${_avenue.text.trim()}'.trim(),
      _quartier.text.trim(),
      place.commune,
      place.city.isNotEmpty ? place.city : place.territoire,
      place.province,
    ].where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return _say('Choisissez au moins la province et la ville.', Tone.warning);
    setState(() => searching = true);
    GeoPoint? found;
    for (var i = 0; i < parts.length && found == null; i++) {
      found = await findAddress([...parts.sublist(i), 'RDC'].join(', '));
    }
    if (!mounted) return;
    setState(() => searching = false);
    if (found == null) {
      return _say('Adresse introuvable sur la carte. Déplacez la carte et touchez l’emplacement de la boutique.', Tone.warning);
    }
    setState(() {
      point = LatLng(found!.lat, found.lng);
      accuracy = null;
    });
    _map.move(point!, 17);
    _say('Zone trouvée : ${found.label}. Touchez la carte pour placer le point exactement sur la boutique.');
  }

  Future<void> _locate() async {
    setState(() => locating = true);
    final p = await ref.read(punchDeviceProvider).position(timeout: const Duration(seconds: 25));
    if (!mounted) return;
    setState(() => locating = false);
    if (p == null) {
      return _say('Position introuvable. Activez la localisation et autorisez l’application.', Tone.warning);
    }
    _place(LatLng(p.lat, p.lng), gps: p.accuracy);
  }

  Future<void> _save() async {
    final radius = int.tryParse(_radius.text.trim());
    if (point == null) return _say('Placez la boutique sur la carte.', Tone.warning);
    if (radius == null || radius < 20 || radius > 5000) return _say('Rayon entre 20 et 5 000 mètres.', Tone.warning);
    if (place.province.isEmpty || (place.city.isEmpty && place.territoire.isEmpty)) {
      return _say('Choisissez la province et la ville (ou le territoire).', Tone.warning);
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enregistrer cet emplacement ?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_preview().address),
          const SizedBox(height: 8),
          Text('Point : ${point!.latitude.toStringAsFixed(6)}, ${point!.longitude.toStringAsFixed(6)} · rayon ${integer(radius)} m'),
          if (accuracy != null && accuracy! > 50) ...[
            const SizedBox(height: 8),
            Text('Position GPS imprécise (${accuracy!.round()} m) : le point peut être décalé et faire refuser des pointages. '
                'Réessayez dehors, ou touchez la carte sur la boutique.',
                style: const TextStyle(color: AppColors.danger)),
          ],
          const SizedBox(height: 8),
          const Text('Le pointage ne sera accepté que dans ce cercle.', style: TextStyle(color: AppColors.muted)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Corriger')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(accuracy != null && accuracy! > 50 ? 'Enregistrer quand même' : 'Enregistrer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => busy = true);
    final saved = await runAction(
      context,
      () => ref.read(repositoryProvider).setShopLocation(_preview()),
      success: 'Adresse et emplacement enregistrés.',
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (saved) Navigator.of(context).pop();
  }

  Shop _preview() => widget.shop.copyWith(
        province: place.province,
        city: place.city,
        territoire: place.territoire,
        commune: place.commune,
        quartier: _quartier.text.trim(),
        avenue: _avenue.text.trim(),
        numero: _numero.text.trim(),
        lat: point?.latitude,
        lng: point?.longitude,
        radius: int.tryParse(_radius.text.trim()) ?? widget.shop.radius,
      );

  @override
  Widget build(BuildContext context) {
    final radius = (int.tryParse(_radius.text.trim()) ?? widget.shop.radius).toDouble();
    Widget field(TextEditingController c, String label, {TextInputType? type}) => TextField(
          controller: c,
          keyboardType: type,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: label),
        );

    return Scaffold(
      appBar: appBar('Adresse et emplacement', subtitle: widget.shop.name),
      body: PageBody(maxWidth: 760, children: [
        const SectionTitle('Adresse'),
        PlaceFields(value: place, revision: revision, onChanged: (v) => setState(() => place = v)),
        AdaptiveGrid(minItemWidth: 220, maxColumns: 3, children: [
          field(_quartier, 'Quartier'),
          field(_avenue, 'Avenue'),
          field(_numero, 'Numéro', type: TextInputType.text),
        ]),
        Wrap(spacing: 12, runSpacing: 12, children: [
          FilledButton.icon(
            onPressed: locating ? null : _locate,
            icon: const Icon(Icons.my_location),
            label: Text(locating ? 'Mesure de la position…' : 'Je suis sur place : ma position'),
          ),
          OutlinedButton.icon(
            onPressed: searching ? null : _search,
            icon: const Icon(Icons.travel_explore),
            label: Text(searching ? 'Recherche…' : 'Trouver l’adresse sur la carte'),
          ),
          if (guess != null)
            TextButton.icon(
              onPressed: () {
                final filled = _apply(guess!, overwrite: true);
                _say(filled.isEmpty ? 'Rien à remplacer.' : 'Remplacé d’après la carte : ${filled.join(', ')}.');
              },
              icon: const Icon(Icons.auto_fix_high),
              label: const Text('Remplacer par l’adresse trouvée'),
            ),
        ]),
        if (reversing) const LinearProgressIndicator(),
        if (message != null) InfoNote(text: message!, tone: tone),
        const SectionTitle('Emplacement exact'),
        const Text('Touchez la carte à l’endroit exact de la boutique : l’adresse se remplit d’elle-même. '
            'Le cercle montre où le pointage est permis.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: context.isPhone ? 340 : 440,
            child: FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: point ?? _fallback,
                initialZoom: point == null ? 13 : 17,
                onTap: (_, p) => _place(p, move: false),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'cd.gestionboutiques.gestion_boutiques',
                ),
                if (point != null) ...[
                  CircleLayer(circles: [
                    CircleMarker(
                      point: point!,
                      radius: radius,
                      useRadiusInMeter: true,
                      color: AppColors.navy.withValues(alpha: 0.15),
                      borderColor: AppColors.navy,
                      borderStrokeWidth: 2,
                    ),
                  ]),
                  MarkerLayer(markers: [
                    Marker(
                      point: point!,
                      width: 40,
                      height: 40,
                      alignment: Alignment.topCenter,
                      child: const Icon(Icons.location_on, color: AppColors.danger, size: 40),
                    ),
                  ]),
                ],
                // Mention exigée par OpenStreetMap.
                const Align(
                  alignment: Alignment.bottomRight,
                  child: ColoredBox(
                    color: Color(0xCCFFFFFF),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Text('© OpenStreetMap', style: TextStyle(fontSize: 11)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (point != null)
          Text('Point : ${point!.latitude.toStringAsFixed(6)}, ${point!.longitude.toStringAsFixed(6)}'
              '${accuracy == null ? '' : ' · GPS à ${accuracy!.round()} m près'}',
              style: const TextStyle(color: AppColors.muted, fontSize: 12)),
        TextField(
          controller: _radius,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Rayon autorisé pour pointer',
            suffixText: 'm',
            helperText: 'Hors de ce cercle, ou sans position GPS, le pointage est refusé.',
          ),
          onChanged: (_) => setState(() {}),
        ),
        FilledButton(onPressed: busy ? null : _save, child: const Text('Enregistrer')),
        if (widget.shop.hasLocation)
          Text('Actuellement : ${widget.shop.lat!.toStringAsFixed(5)}, ${widget.shop.lng!.toStringAsFixed(5)} · '
              'rayon ${integer(widget.shop.radius)} m',
              style: const TextStyle(color: AppColors.muted, fontSize: 12)),
      ]),
    );
  }
}
