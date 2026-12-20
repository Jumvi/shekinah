import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import 'responsive.dart';

/// Affiche une valeur asynchrone avec un chargement et une erreur lisibles.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({super.key, required this.value, required this.builder, this.loadingHeight = 120});

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final double loadingHeight;

  @override
  Widget build(BuildContext context) {
    return value.when(
      data: builder,
      loading: () => SizedBox(height: loadingHeight, child: const Center(child: CircularProgressIndicator())),
      error: (e, _) => InfoNote(text: 'Impossible de charger les données : $e', tone: Tone.danger),
    );
  }
}

enum Tone { info, success, warning, danger, neutral }

Color toneColor(Tone t) => switch (t) {
      Tone.info => AppColors.info,
      Tone.success => AppColors.success,
      Tone.warning => AppColors.warning,
      Tone.danger => AppColors.danger,
      Tone.neutral => AppColors.muted,
    };

Color toneSoft(Tone t) => switch (t) {
      Tone.info => AppColors.infoSoft,
      Tone.success => AppColors.successSoft,
      Tone.warning => AppColors.warningSoft,
      Tone.danger => AppColors.dangerSoft,
      Tone.neutral => Colors.white,
    };

/// Encadré coloré : explication, alerte ou confirmation.
class InfoNote extends StatelessWidget {
  const InfoNote({super.key, required this.text, this.tone = Tone.info, this.onTap});

  final String text;
  final Tone tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: toneSoft(tone),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: Text(text, style: TextStyle(color: toneColor(tone), fontWeight: FontWeight.w500, fontSize: 13)),
            ),
            if (onTap != null) Icon(Icons.chevron_right, color: toneColor(tone)),
          ]),
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        Expanded(
          child: Text(text.toUpperCase(),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 0.4)),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// Carte blanche à bord fin, cliquable si `onTap` est fourni.
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(14), this.color});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color,
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
    );
  }
}

/// Chiffre clé du tableau de bord : pastille d'icône, valeur, libellé, indication.
class KpiCard extends StatelessWidget {
  const KpiCard({
    super.key,
    required this.label,
    required this.value,
    this.caption,
    this.captionTone = Tone.neutral,
    this.onTap,
    this.icon,
    this.tone = Tone.info,
  });

  final String label;
  final String value;
  final String? caption;
  final Tone captionTone;
  final VoidCallback? onTap;
  final IconData? icon;

  /// Couleur de la pastille d'icône.
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (icon != null) ...[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: toneSoft(tone), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 20, color: toneColor(tone)),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.muted)),
          ),
          if (onTap != null) const Icon(Icons.arrow_outward, size: 16, color: AppColors.muted),
        ]),
        const SizedBox(height: 12),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.ink, letterSpacing: -0.5)),
        ),
        if (caption != null) ...[
          const SizedBox(height: 4),
          Text(caption!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: toneColor(captionTone))),
        ],
      ]),
    );
  }
}

/// Monogramme La Shekinah dans un rond blanc, lisible sur le bleu nuit.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
        'assets/brand/logo_rond.png',
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'La Shekinah GFS',
      );
}

/// Barres horizontales simples (part de chaque élément dans le total).
class BarList extends StatelessWidget {
  const BarList({super.key, required this.items, this.color = AppColors.accent});

  final List<({String label, double value, String display})> items;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final max = items.fold<double>(0, (m, e) => e.value > m ? e.value : m);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final e in items)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(e.label, style: const TextStyle(fontWeight: FontWeight.w500))),
              const SizedBox(width: 8),
              // Les montants en francs sont longs : ils passent à la ligne plutôt que de déborder.
              Flexible(
                child: Text(e.display, textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: max <= 0 ? 0 : e.value / max,
                minHeight: 8,
                color: color,
                backgroundColor: AppColors.background,
              ),
            ),
          ]),
        ),
    ]);
  }
}

/// Ligne libellé / valeur alignée à droite.
class ValueRow extends StatelessWidget {
  const ValueRow(this.label, this.value, {super.key, this.bold = false, this.valueColor, this.onTap});

  final String label;
  final String value;
  final bool bold;
  final Color? valueColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Text(label, style: TextStyle(fontSize: bold ? 15 : 14, fontWeight: bold ? FontWeight.w600 : FontWeight.w400)),
        ),
        const SizedBox(width: 8),
        Text(value,
            textAlign: TextAlign.right,
            style: TextStyle(
                fontSize: bold ? 16 : 14,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
                color: valueColor ?? AppColors.ink)),
        if (onTap != null) const Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
      ]),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

/// Petite étiquette colorée (type de demande, statut).
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.tone = Tone.info});

  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: toneSoft(tone), borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: toneColor(tone))),
    );
  }
}

/// Rangée de puces à choix unique.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({super.key, required this.options, required this.selected, required this.label, required this.onSelected});

  final List<T> options;
  final T? selected;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final o in options)
        ChoiceChip(
          label: Text(label(o)),
          selected: o == selected,
          labelStyle: TextStyle(color: o == selected ? Colors.white : AppColors.ink, fontWeight: FontWeight.w500),
          onSelected: (_) => onSelected(o),
        ),
    ]);
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted))),
      );
}

/// Message lisible : les fonctions du serveur expliquent leurs refus en français.
String errorText(Object e) => e is FirebaseFunctionsException ? (e.message ?? e.code) : '$e';

/// Exécute une action, affiche un message de réussite ou l'erreur.
Future<bool> runAction(BuildContext context, Future<void> Function() action, {String? success}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    if (success != null) {
      messenger.showSnackBar(SnackBar(content: Text(success), backgroundColor: AppColors.success));
    }
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Échec : ${errorText(e)}'), backgroundColor: AppColors.danger));
    return false;
  }
}

/// Écriture qui doit marcher sans internet (vente, dépense de caisse, demande).
///
/// Firestore enregistre d'abord sur l'appareil puis synchronise : le Future ne se
/// termine qu'à la confirmation du serveur. On n'attend donc pas : la réussite est
/// affichée tout de suite et une erreur éventuelle (règle refusée) apparaît ensuite.
bool runOffline(BuildContext context, Future<void> Function() action, {required String success}) {
  final messenger = ScaffoldMessenger.of(context);
  action().catchError((Object e) {
    messenger.showSnackBar(SnackBar(content: Text('Échec de l’envoi : $e'), backgroundColor: AppColors.danger));
  });
  messenger.showSnackBar(SnackBar(content: Text(success), backgroundColor: AppColors.success));
  return true;
}

/// Barre d'application standard : bleu nuit sur téléphone, en-tête blanc sur grand écran.
/// [tabs] ajoute des onglets sous le titre (avec un DefaultTabController au-dessus).
PreferredSizeWidget appBar(String title, {String? subtitle, List<Widget>? actions, List<String>? tabs}) =>
    _AppHeader(title: title, subtitle: subtitle, actions: actions, tabs: tabs);

class _AppHeader extends StatelessWidget implements PreferredSizeWidget {
  const _AppHeader({required this.title, this.subtitle, this.actions, this.tabs});

  final String title;
  final String? subtitle;
  final List<Widget>? actions;
  final List<String>? tabs;

  double get _toolbar => subtitle == null ? kToolbarHeight + 8 : 76;

  @override
  Size get preferredSize => Size.fromHeight(_toolbar + (tabs == null ? 0 : kTextTabBarHeight));

  @override
  Widget build(BuildContext context) {
    final phone = context.isPhone;
    return AppBar(
      backgroundColor: phone ? AppColors.navy : Colors.white,
      foregroundColor: phone ? Colors.white : AppColors.ink,
      surfaceTintColor: Colors.transparent,
      shape: phone ? null : const Border(bottom: BorderSide(color: AppColors.line)),
      titleSpacing: phone ? null : 24,
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(fontSize: phone ? 20 : 22, fontWeight: FontWeight.w700)),
        if (subtitle != null)
          Text(subtitle!,
              style: TextStyle(
                  fontSize: 13, color: phone ? const Color(0xFFC9D3E3) : AppColors.muted, fontWeight: FontWeight.w400)),
      ]),
      toolbarHeight: _toolbar,
      actions: [...?actions, if (!phone) const SizedBox(width: 12)],
      bottom: tabs == null
          ? null
          : TabBar(
              isScrollable: !phone,
              tabAlignment: phone ? null : TabAlignment.start,
              labelColor: phone ? Colors.white : AppColors.navy,
              unselectedLabelColor: phone ? const Color(0xFFC9D3E3) : AppColors.muted,
              indicatorColor: phone ? Colors.white : AppColors.accentDark,
              tabs: [for (final t in tabs!) Tab(text: t)],
            ),
    );
  }
}
