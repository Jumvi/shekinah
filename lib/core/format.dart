import 'package:intl/intl.dart';

final _amount = NumberFormat('#,##0.##', 'fr_FR');
final _input = NumberFormat('0.##', 'fr_FR');
final _integer = NumberFormat('#,##0', 'fr_FR');
final _dayFormat = DateFormat('d MMM yyyy', 'fr_FR');
final _dayTimeFormat = DateFormat('d MMM, HH:mm', 'fr_FR');

/// 18 400 $ · 8,4 $ · − 12 $
String usd(num value) {
  final sign = value < 0 ? '− ' : '';
  return '$sign${_amount.format(value.abs())} \$';
}

/// 85 500 FC (arrondi au franc).
String cdf(num valueUsd, double rate) => '${_integer.format((valueUsd * rate).round())} FC';

String integer(num value) => _integer.format(value);

String percent(double ratio) => '${NumberFormat('#,##0.#', 'fr_FR').format(ratio * 100)}\u00a0%';

String day(DateTime? d) => d == null ? '' : _dayFormat.format(d);

String dayTime(DateTime? d) => d == null ? '' : _dayTimeFormat.format(d);

/// Mois au format clé : 2026-12.
String monthKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

/// Montant prérempli dans un champ de saisie : 8,33.
String amountInput(double? value) => value == null ? '' : _input.format(value);

/// Lit un montant saisi au clavier français ou anglais (« 8,40 » ou « 8.40 »).
double? parseAmount(String input) => double.tryParse(input.trim().replaceAll(' ', '').replaceAll(',', '.'));
