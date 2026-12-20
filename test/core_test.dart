import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/core/format.dart';
import 'package:gestion_boutiques/core/period.dart';
import 'package:intl/date_symbol_data_local.dart';

String _plain(String s) => s.replaceAll(RegExp(r'\s'), ' ');

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  group('montants', () {
    test('dollars au format français', () {
      expect(_plain(usd(18400)), '18 400 \$');
      expect(_plain(usd(8.4)), '8,4 \$');
      expect(_plain(usd(-12)), '− 12 \$');
    });

    test('conversion en francs congolais', () {
      expect(_plain(cdf(30, 2850)), '85 500 FC');
    });

    test('affichage : francs par défaut, dollars au choix', () {
      addTearDown(() => DisplayCurrency.dollars = false);
      DisplayCurrency.rate = 2850;
      expect(_plain(money(30)), '85 500 FC');
      expect(_plain(money(-1)), '− 2 850 FC');
      DisplayCurrency.dollars = true;
      expect(_plain(money(30)), '30 \$');
    });

    test('lecture d’un montant saisi', () {
      expect(parseAmount('8,40'), 8.4);
      expect(parseAmount('8.40'), 8.4);
      expect(parseAmount(' 1 200 '), 1200);
      expect(parseAmount('abc'), isNull);
    });

    test('clé de mois', () {
      expect(monthKey(DateTime(2026, 3, 9)), '2026-03');
    });
  });

  group('périodes', () {
    final now = DateTime(2026, 12, 9, 15, 30); // un mercredi

    test('jour', () {
      final p = Period.of(PeriodKind.day, now: now);
      expect(p.start, DateTime(2026, 12, 9));
      expect(p.end, DateTime(2026, 12, 10));
    });

    test('semaine du lundi au dimanche', () {
      final p = Period.of(PeriodKind.week, now: now);
      expect(p.start, DateTime(2026, 12, 7));
      expect(p.end, DateTime(2026, 12, 14));
    });

    test('mois, y compris en décembre', () {
      final p = Period.of(PeriodKind.month, now: now);
      expect(p.start, DateTime(2026, 12, 1));
      expect(p.end, DateTime(2027, 1, 1));
    });

    test('dates choisies, dernier jour inclus', () {
      final p = Period.custom(DateTime(2026, 12, 1), DateTime(2026, 12, 15));
      expect(p.end, DateTime(2026, 12, 16));
      expect(p.kind, PeriodKind.custom);
    });

    test('égalité, utile aux fournisseurs de données', () {
      expect(Period.of(PeriodKind.month, now: now), Period.of(PeriodKind.month, now: now));
    });
  });
}
