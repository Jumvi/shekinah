import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/geocode.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';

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

  late final _city = TextEditingController(text: widget.shop.city);
  late final _commune = TextEditingController(text: widget.shop.commune);
  late final _quartier = TextEditingController(text: widget.shop.quartier);
  late final _avenue = TextEditingController(text: widget.shop.avenue);
  late final _numero = TextEditingController(text: widget.shop.numero);
  late final _radius = TextEditingController(text: '${widget.shop.radius}');
  final _map = MapController();

  late LatLng? point = widget.shop.hasLocation ? LatLng(widget.shop.lat!, widget.shop.lng!) : null;
  bool searching = false;
  bool locating = false;
  bool busy = false;
  String? message;
  Tone tone = Tone.info;

  @override
  void dispose() {
    for (final c in [_city, _commune, _quartier, _avenue, _numero, _radius]) {
      c.dispose();
    }
    super.dispose();
  }

  void _say(String text, [Tone t = Tone.info]) => setState(() {
        message = text;
        tone = t;
      });

  void _place(LatLng p, {bool move = true}) {
    setState(() => point = p);
    if (move) _map.move(p, 17);
  }

  /// Du plus précis au plus large : si l'avenue est inconnue de la carte, on cherche le quartier, etc.
  Future<void> _search() async {
    final parts = [
      if (_avenue.text.trim().isNotEmpty) 'avenue ${_avenue.text.trim()}',
      _quartier.text.trim(),
      _commune.text.trim(),
      _city.text.trim(),
    ].where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return _say('Indiquez au moins la ville.', Tone.warning);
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
    _place(LatLng(found.lat, found.lng));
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
    _place(LatLng(p.lat, p.lng));
    _say('Position mesurée à ${p.accuracy.round()} m près.${p.accuracy > 50 ? ' Réessayez dehors pour plus de précision.' : ''}');
  }

  Future<void> _save() async {
    final radius = int.tryParse(_radius.text.trim());
    if (point == null) return _say('Placez la boutique sur la carte.', Tone.warning);
    if (radius == null || radius < 20 || radius > 5000) return _say('Rayon entre 20 et 5 000 mètres.', Tone.warning);
    setState(() => busy = true);
    final ok = await runAction(
      context,
      () => ref.read(repositoryProvider).setShopLocation(widget.shop.copyWith(
            city: _city.text.trim(),
            commune: _commune.text.trim(),
            quartier: _quartier.text.trim(),
            avenue: _avenue.text.trim(),
            numero: _numero.text.trim(),
            lat: point!.latitude,
            lng: point!.longitude,
            radius: radius,
          )),
      success: 'Adresse et emplacement enregistrés.',
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.of(context).pop();
  }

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
        AdaptiveGrid(minItemWidth: 220, maxColumns: 2, children: [
          field(_city, 'Ville'),
          field(_commune, 'Commune'),
          field(_quartier, 'Quartier'),
          field(_avenue, 'Avenue'),
          field(_numero, 'Numéro'),
        ]),
        Wrap(spacing: 12, runSpacing: 12, children: [
          FilledButton.icon(
            onPressed: searching ? null : _search,
            icon: const Icon(Icons.travel_explore),
            label: Text(searching ? 'Recherche…' : 'Trouver sur la carte'),
          ),
          OutlinedButton.icon(
            onPressed: locating ? null : _locate,
            icon: const Icon(Icons.my_location),
            label: Text(locating ? 'Recherche…' : 'Je suis sur place : ma position'),
          ),
        ]),
        if (message != null) InfoNote(text: message!, tone: tone),
        const SectionTitle('Emplacement exact'),
        const Text('Touchez la carte à l’endroit de la boutique. Le cercle montre où le pointage est permis.',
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
          Text('Point : ${point!.latitude.toStringAsFixed(6)}, ${point!.longitude.toStringAsFixed(6)}',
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
