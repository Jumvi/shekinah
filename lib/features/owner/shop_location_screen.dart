import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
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
import '../../data/punch_device.dart';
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

  /// Mesure en cours : la terminer garde la meilleure position reçue.
  Completer<void>? _measuring;

  /// Point touché sur la carte pendant la mesure : il l'emporte sur le GPS.
  bool _manual = false;

  void _stopMeasuring() {
    final m = _measuring;
    if (m != null && !m.isCompleted) m.complete();
  }

  @override
  void dispose() {
    _stopMeasuring();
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
    // Une position imprécise se voit mieux de plus haut, avec son cercle d'imprécision.
    if (move) _map.move(p, gps == null ? 17 : _zoomFor(gps));
    _fillFromPoint(p);
  }

  /// Adresse du point : remplit les champs vides ; « Remplacer par l'adresse trouvée » écrase les autres.
  Future<void> _fillFromPoint(LatLng p) async {
    final ticket = ++_lookup;
    final gps = accuracy;
    setState(() => reversing = true);
    final g = await reverseAddress(p.latitude, p.longitude);
    if (!mounted || ticket != _lookup) return;
    setState(() {
      reversing = false;
      guess = g != null && g.inDrc ? g : null;
    });
    final precision = gps == null ? '' : ' (position à ${gps.round()} m près)';
    const advice = 'Sur un ordinateur, la position vient souvent de la connexion internet et peut être très loin : '
        'faites-le avec le téléphone, dans la boutique, ou touchez la carte à l’emplacement exact.';
    if (g == null) {
      return _say('Point placé$precision. La carte ne connaît pas d’adresse ici (ou pas de connexion) : complétez les champs.',
          Tone.warning);
    }
    if (!g.inDrc) {
      return _say(
          'La position mesurée est hors de la RDC : ${g.label.isEmpty ? g.country.toUpperCase() : g.label}$precision. '
          'Rien n’a été rempli. $advice',
          Tone.danger);
    }
    final filled = _apply(g, overwrite: false);
    final todo = _missing();
    _say(
      [
        'Point placé$precision.',
        if (g.label.isNotEmpty) 'Trouvé sur la carte : ${g.label}.',
        filled.isEmpty ? 'Aucun champ vide à remplir (« Remplacer par l’adresse trouvée » écrase).' : 'Rempli : ${filled.join(', ')}.',
        if (todo.isNotEmpty) 'À compléter vous-même (la carte ne les connaît pas ici) : ${todo.join(', ')}.',
        if (gps != null && gps > 100) 'Attention, position imprécise. $advice',
      ].join(' '),
      gps != null && gps > 100 ? Tone.danger : (todo.isEmpty ? Tone.success : Tone.warning),
    );
  }

  /// Champs d'adresse encore vides.
  List<String> _missing() => [
        if (place.province.isEmpty) 'province',
        if (place.city.isEmpty && place.territoire.isEmpty) 'ville ou territoire',
        if (place.commune.isEmpty) place.city.isEmpty && place.territoire.isNotEmpty ? 'cité ou secteur' : 'commune',
        if (_quartier.text.trim().isEmpty) 'quartier',
        if (_avenue.text.trim().isEmpty) 'avenue',
        if (_numero.text.trim().isEmpty) 'numéro',
      ];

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
    // Le point est dans une autre province : la province suit, sinon l'adresse serait incohérente.
    final String province;
    if (!sameProvince) {
      province = g.province;
      filled.add('province');
    } else {
      province = take('province', place.province, g.province);
    }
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

  /// Échecs où réessayer avec le réseau ne servirait à rien.
  static const _final = {LocationIssue.blocked, LocationIssue.denied, LocationIssue.insecure, LocationIssue.serviceOff};

  static double _zoomFor(double gps) => gps <= 100 ? 17 : (gps <= 1000 ? 15 : 12);

  /// La position s'affine pendant quelques secondes : le point et son cercle suivent sur la carte.
  /// On s'arrête à 20 m près, après 8 s sans mieux, après 30 s, ou sur « Garder ce point ».
  Future<void> _locate() async {
    final device = ref.read(punchDeviceProvider);
    setState(() => locating = true);
    _say('Autorisation de la position…');
    final access = await device.locationAccess();
    if (!mounted) return;
    if (access != null) {
      setState(() => locating = false);
      return _say(_problemText(access), Tone.danger);
    }
    _say('Mesure de la position… Restez immobile, de préférence dehors ou près d’une fenêtre.');

    _manual = false;
    final done = _measuring = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    PunchPosition? best;
    Object? failure;
    var idle = Timer(const Duration(seconds: 15), finish); // première position : un peu plus de temps
    final limit = Timer(const Duration(seconds: 30), finish);
    final sub = device.watchPosition().listen((p) {
      if (!mounted || done.isCompleted || (best != null && p.accuracy >= best!.accuracy)) return;
      best = p;
      final at = LatLng(p.lat, p.lng);
      setState(() {
        point = at;
        accuracy = p.accuracy;
      });
      _map.move(at, _zoomFor(p.accuracy));
      _say('Mesure en cours : position à ${p.accuracy.round()} m près… '
          'Touchez « Garder ce point » quand le cercle est sur la boutique.');
      if (p.accuracy <= 20) return finish();
      idle.cancel();
      idle = Timer(const Duration(seconds: 8), finish);
    }, onError: (Object e) {
      failure ??= e;
      finish();
    }, onDone: finish);
    await done.future;
    idle.cancel();
    limit.cancel();
    unawaited(sub.cancel());
    if (!mounted) return;
    _measuring = null;
    if (_manual) return setState(() => locating = false);

    // Accès refusé ou site non sûr : inutile d'insister, on dit pourquoi.
    final refused = failure == null ? null : locationProblemOf(failure!);
    if (best == null && refused != null && _final.contains(refused.issue)) {
      setState(() => locating = false);
      return _say(_problemText(refused), Tone.danger);
    }
    // Pas de réponse du GPS : position approximative (réseau), signalée comme telle.
    LocationProblem? problem = refused;
    if (best == null) {
      final rough = await device.roughPosition();
      best = rough.position;
      problem = rough.problem ?? problem;
    }
    if (!mounted) return;
    setState(() => locating = false);
    final found = best;
    if (found == null) {
      return _say(
          problem != null
              ? _problemText(problem)
              : 'Aucune position reçue. Vérifiez que la localisation est activée, sortez ou approchez-vous d’une fenêtre, '
                  'puis réessayez. Vous pouvez aussi toucher la carte sur la boutique ou coller des coordonnées.',
          Tone.warning);
    }
    _place(LatLng(found.lat, found.lng), gps: found.accuracy);
  }

  /// Raison précise, avec où régler, et le détail technique s'il y en a un.
  String _problemText(LocationProblem p) {
    const browserTip = 'Si le site est déjà autorisé, c’est l’appareil qui bloque le navigateur : '
        'Mac › Réglages Système › Confidentialité et sécurité › Service de localisation › activez-le, et votre navigateur ; '
        'Windows › Paramètres › Confidentialité › Localisation ; '
        'Android › Paramètres › Applications › Chrome › Autorisations › Position › Autoriser ; '
        'iPhone › Réglages › Confidentialité › Service de localisation › Sites Safari › « Lorsque l’app est active ».';
    const fallback = 'Vous pouvez aussi toucher la carte sur la boutique ou « Coller des coordonnées ».';
    final text = switch (p.issue) {
      LocationIssue.serviceOff =>
        'La localisation de l’appareil est éteinte. Activez-la (« Position » dans les réglages rapides), puis réessayez.',
      LocationIssue.denied => 'L’accès à la position n’a pas été accordé. Touchez de nouveau « Je suis sur place » '
          'et choisissez « Autoriser ».',
      LocationIssue.blocked => kIsWeb
          ? 'Le navigateur n’a pas donné la position. Touchez le cadenas (ou ⓘ) à gauche de l’adresse du site, '
              'mettez « Position » sur « Autoriser », rechargez la page, puis réessayez. $browserTip'
          : 'La position est bloquée pour l’application. Ouvrez Réglages › Applications › La Shekinah GFS › '
              'Autorisations › Position › « Autoriser », puis réessayez.',
      LocationIssue.insecure => 'Ce site est ouvert sans « https » : le navigateur interdit alors la position. '
          'Ouvrez l’adresse officielle qui commence par https://.',
      LocationIssue.unavailable => 'L’appareil n’arrive pas à se situer (ni GPS, ni wifi, ni réseau). '
          'Activez la localisation et le wifi, approchez-vous d’une fenêtre, puis réessayez. $fallback',
      LocationIssue.timeout => 'La position n’est pas arrivée à temps. Approchez-vous d’une fenêtre ou sortez, puis réessayez. '
          '$fallback',
      LocationIssue.failed => 'La position n’a pas pu être obtenue. $fallback',
    };
    return p.detail == null ? text : '$text\n(Détail technique : ${p.detail})';
  }

  Future<void> _pasteCoordinates() async {
    final value = await showDialog<LatLng>(context: context, builder: (_) => const _CoordinatesDialog());
    if (value == null || !mounted) return;
    _stopMeasuring();
    _manual = true;
    _place(value);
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
    // Après une recherche sur la carte, ce qui reste vide est signalé.
    final flag = guess != null;
    Widget field(TextEditingController c, String label, {TextInputType? type}) => TextField(
          controller: c,
          keyboardType: type,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: label,
            helperText: flag && c.text.trim().isEmpty ? 'À compléter' : null,
            helperStyle: const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600),
          ),
          onChanged: (_) => setState(() {}),
        );

    return Scaffold(
      appBar: appBar('Adresse et emplacement', subtitle: widget.shop.name),
      body: PageBody(maxWidth: 760, children: [
        const SectionTitle('Adresse'),
        PlaceFields(
            value: place, revision: revision, flagEmpty: flag, onChanged: (v) => setState(() => place = v)),
        AdaptiveGrid(minItemWidth: 220, maxColumns: 3, children: [
          field(_quartier, 'Quartier'),
          field(_avenue, 'Avenue'),
          field(_numero, 'Numéro', type: TextInputType.text),
        ]),
        Wrap(spacing: 12, runSpacing: 12, children: [
          if (locating && point != null && _measuring != null)
            FilledButton.icon(
              onPressed: _stopMeasuring,
              icon: const Icon(Icons.check),
              label: Text('Garder ce point${accuracy == null ? '' : ' (${accuracy!.round()} m près)'}'),
            )
          else
            FilledButton.icon(
              onPressed: locating ? null : _locate,
              icon: const Icon(Icons.my_location),
              label: Text(locating ? 'Mesure de la position…' : 'Je suis sur place : ma position'),
            ),
          OutlinedButton.icon(
            onPressed: _pasteCoordinates,
            icon: const Icon(Icons.pin_drop_outlined),
            label: const Text('Coller des coordonnées'),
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
                onTap: (_, p) {
                  if (_measuring != null) {
                    _manual = true;
                    _stopMeasuring();
                  }
                  _place(p, move: false);
                },
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'cd.gestionboutiques.gestion_boutiques',
                ),
                if (point != null) ...[
                  CircleLayer(circles: [
                    // Imprécision du GPS : la boutique est quelque part dans ce cercle.
                    if (accuracy != null && accuracy! > radius)
                      CircleMarker(
                        point: point!,
                        radius: accuracy!,
                        useRadiusInMeter: true,
                        color: AppColors.warning.withValues(alpha: 0.12),
                        borderColor: AppColors.warning,
                        borderStrokeWidth: 1,
                      ),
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

/// Coordonnées ou lien Google Maps ; le dialogue garde son champ jusqu'à la fin de son animation.
class _CoordinatesDialog extends StatefulWidget {
  const _CoordinatesDialog();

  @override
  State<_CoordinatesDialog> createState() => _CoordinatesDialogState();
}

class _CoordinatesDialogState extends State<_CoordinatesDialog> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parsed = parseCoordinates(controller.text);
    return AlertDialog(
      title: const Text('Coller des coordonnées'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Dans Google Maps, appuyez longuement sur la boutique : les coordonnées s’affichent '
            '(par exemple -10.716700, 25.466700). Copiez-les, ou copiez le lien partagé, et collez ici.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        const SizedBox(height: 12),
        TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Coordonnées ou lien',
            hintText: '-10.716700, 25.466700',
            errorText: controller.text.trim().isNotEmpty && parsed == null ? 'Coordonnées non reconnues' : null,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(
          onPressed: parsed == null ? null : () => Navigator.pop(context, LatLng(parsed.lat, parsed.lng)),
          child: const Text('Placer la boutique ici'),
        ),
      ],
    );
  }
}
