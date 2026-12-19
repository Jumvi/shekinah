import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/drc_places.dart';

/// Province, ville ou territoire, et commune d'une boutique.
typedef Place = ({String province, String city, String territoire, String commune});

const _other = '\u0000autre';
const _todoStyle = TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600);

/// Choix en cascade dans les listes de la RDC : province ▸ ville ou territoire ▸ commune.
/// « Autre… » permet de saisir un nom absent des listes.
class PlaceFields extends StatefulWidget {
  const PlaceFields(
      {super.key,
      required this.value,
      required this.onChanged,
      this.withCommune = true,
      this.revision = 0,
      this.flagEmpty = false});

  /// Signale « À compléter » sous les champs vides (après une recherche sur la carte).
  final bool flagEmpty;

  final Place value;

  /// À augmenter quand [value] change de l'extérieur (adresse trouvée sur la carte) : les saisies libres se relisent.
  final int revision;
  final ValueChanged<Place> onChanged;
  final bool withCommune;

  @override
  State<PlaceFields> createState() => _PlaceFieldsState();
}

class _PlaceFieldsState extends State<PlaceFields> {
  /// Saisie libre choisie par « Autre… ».
  bool freeProvince = false, freeLocality = false, freeCommune = false;

  Place get v => widget.value;
  DrcProvince? get province => provinceNamed(v.province);

  void _set({String? province, String? city, String? territoire, String? commune}) => widget.onChanged((
        province: province ?? v.province,
        city: city ?? v.city,
        territoire: territoire ?? v.territoire,
        commune: commune ?? v.commune,
      ));

  Widget _select({
    required String label,
    required String? current,
    required List<(String, String)> items,
    required ValueChanged<String> onPick,
    String? helper,
  }) {
    final known = items.any((i) => i.$1 == current);
    return DropdownButtonFormField<String>(
      key: ValueKey('$label|$current|${items.length}'),
      initialValue: known ? current : null,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper ?? (widget.flagEmpty && !known ? 'À compléter' : null),
        helperStyle: _todoStyle,
      ),
      items: [
        for (final (key, text) in items) DropdownMenuItem(value: key, child: Text(text, overflow: TextOverflow.ellipsis)),
        const DropdownMenuItem(value: _other, child: Text('Autre…', style: TextStyle(color: AppColors.muted))),
      ],
      onChanged: (k) {
        if (k != null) onPick(k);
      },
    );
  }

  Widget _free(String label, String value, ValueChanged<String> onChanged, VoidCallback backToList) => TextFormField(
        key: ValueKey('free|$label|${widget.revision}'),
        initialValue: value,
        autofocus: value.isEmpty,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(
          labelText: label,
          helperText: widget.flagEmpty && value.isEmpty ? 'À compléter' : null,
          helperStyle: _todoStyle,
          suffixIcon: IconButton(tooltip: 'Revenir à la liste', icon: const Icon(Icons.list), onPressed: backToList),
        ),
        onChanged: (t) => onChanged(t.trim()),
      );

  @override
  Widget build(BuildContext context) {
    final p = province;
    // Un nom déjà enregistré mais absent des listes s'affiche en saisie libre.
    final showFreeProvince = freeProvince || (v.province.isNotEmpty && p == null);
    final cityName = p == null ? null : matchName(p.cities.keys, v.city);
    final territoireName = p == null ? null : matchName(p.territoires, v.territoire);
    final localityKey = cityName != null ? 'v:$cityName' : (territoireName != null ? 't:$territoireName' : null);
    final hasLocality = v.city.isNotEmpty || v.territoire.isNotEmpty;
    final showFreeLocality = freeLocality || p == null || (hasLocality && localityKey == null);
    final communes = cityName == null ? const <String>[] : p!.cities[cityName]!;
    final showFreeCommune = freeCommune || communes.isEmpty || (v.commune.isNotEmpty && !communes.contains(v.commune));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showFreeProvince)
        _free('Province', v.province, (t) => _set(province: t), () {
          setState(() => freeProvince = false);
          _set(province: '', city: '', territoire: '', commune: '');
        })
      else
        _select(
          label: 'Province',
          current: p?.name,
          items: [for (final x in drcProvinces) (x.name, x.name)],
          onPick: (k) {
            if (k == _other) {
              setState(() => freeProvince = true);
              return _set(province: '', city: '', territoire: '', commune: '');
            }
            setState(() => freeLocality = freeCommune = false);
            _set(province: k, city: '', territoire: '', commune: '');
          },
        ),
      const SizedBox(height: 12),
      if (showFreeLocality)
        _free(p == null ? 'Ville ou territoire' : 'Ville', v.city.isNotEmpty ? v.city : v.territoire,
            (t) => _set(city: t, territoire: ''), () {
          setState(() => freeLocality = false);
          _set(city: '', territoire: '', commune: '');
        })
      else
        _select(
          label: 'Ville ou territoire',
          current: localityKey,
          items: [
            for (final c in p.cities.keys) ('v:$c', 'Ville de $c'),
            for (final t in p.territoires) ('t:$t', 'Territoire de $t'),
          ],
          onPick: (k) {
            if (k == _other) {
              setState(() => freeLocality = true);
              return _set(city: '', territoire: '', commune: '');
            }
            setState(() => freeCommune = false);
            final name = k.substring(2);
            k.startsWith('v:') ? _set(city: name, territoire: '', commune: '') : _set(city: '', territoire: name, commune: '');
          },
        ),
      if (widget.withCommune) ...[
        const SizedBox(height: 12),
        if (showFreeCommune)
          _free(
            v.territoire.isNotEmpty && v.city.isEmpty ? 'Cité, secteur ou chefferie' : 'Commune',
            v.commune,
            (t) => _set(commune: t),
            communes.isEmpty ? () {} : () => setState(() => freeCommune = false),
          )
        else
          _select(
            label: 'Commune',
            current: v.commune.isEmpty ? null : v.commune,
            items: [for (final c in communes) (c, c)],
            onPick: (k) {
              if (k == _other) {
                setState(() => freeCommune = true);
                return _set(commune: '');
              }
              _set(commune: k);
            },
          ),
      ],
    ]);
  }
}
