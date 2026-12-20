import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/providers.dart';
import '../models/models.dart';
import 'format.dart';
import 'responsive.dart';
import 'widgets.dart';

/// Applique la monnaie choisie par la personne connectée (et le taux du jour) à tous les montants.
///
/// [money] est une simple fonction : quand le choix ou le taux change, on redessine tout l'écran
/// (sans rien recréer : formulaires et paniers restent tels quels).
class CurrencyScope extends ConsumerStatefulWidget {
  const CurrencyScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CurrencyScope> createState() => _CurrencyScopeState();
}

class _CurrencyScopeState extends ConsumerState<CurrencyScope> {
  @override
  Widget build(BuildContext context) {
    final dollars = ref.watch(meProvider.select((me) => me.showsDollars));
    final rate = ref.watch(usdToCdfProvider);
    if (dollars != DisplayCurrency.dollars || rate != DisplayCurrency.rate) {
      final first = !_built;
      DisplayCurrency.dollars = dollars;
      DisplayCurrency.rate = rate;
      // Au premier passage, rien n'est encore affiché : inutile de redessiner.
      if (!first) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          void rebuild(Element e) {
            e.markNeedsBuild();
            e.visitChildren(rebuild);
          }

          (context as Element).visitChildren(rebuild);
        });
      }
    }
    _built = true;
    return widget.child;
  }

  bool _built = false;
}

/// Choix « FC | $ » de la page d'accueil : chacun voit les montants dans sa monnaie.
class CurrencyToggle extends ConsumerWidget {
  const CurrencyToggle({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final phone = context.isPhone;
    final dollars = me.showsDollars;
    final border = phone ? Colors.white54 : AppColors.line;

    Widget option(String label, String currency, String tooltip) {
      final selected = (currency == currencyUsd) == dollars;
      return Tooltip(
        message: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: selected || me.id.isEmpty
              ? null
              : () => runAction(context, () => ref.read(repositoryProvider).setCurrency(me.id, currency)),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? (phone ? Colors.white : AppColors.navy) : Colors.transparent,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(label,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: selected ? (phone ? AppColors.navy : Colors.white) : (phone ? Colors.white : AppColors.ink),
                )),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(border: Border.all(color: border), borderRadius: BorderRadius.circular(99)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            option('FC', currencyCdf, 'Montants en francs congolais'),
            option('\$', currencyUsd, 'Montants en dollars'),
          ]),
        ),
      ),
    );
  }
}

