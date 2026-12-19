import 'package:intl/intl.dart';

enum PeriodKind { day, week, month, year, custom }

/// Période de filtre du tableau de bord : début inclus, fin exclue.
class Period {
  const Period(this.kind, this.start, this.end);

  final PeriodKind kind;
  final DateTime start;
  final DateTime end;

  factory Period.of(PeriodKind kind, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    switch (kind) {
      case PeriodKind.day:
        return Period(kind, today, today.add(const Duration(days: 1)));
      case PeriodKind.week:
        final monday = today.subtract(Duration(days: today.weekday - DateTime.monday));
        return Period(kind, monday, monday.add(const Duration(days: 7)));
      case PeriodKind.year:
        return Period(kind, DateTime(n.year), DateTime(n.year + 1));
      case PeriodKind.month:
      case PeriodKind.custom:
        return Period(PeriodKind.month, DateTime(n.year, n.month), DateTime(n.year, n.month + 1));
    }
  }

  /// Période personnalisée : du jour `from` au jour `to`, inclus.
  factory Period.custom(DateTime from, DateTime to) {
    final s = DateTime(from.year, from.month, from.day);
    final e = DateTime(to.year, to.month, to.day).add(const Duration(days: 1));
    return Period(PeriodKind.custom, s, e);
  }

  String get label {
    switch (kind) {
      case PeriodKind.day:
        return DateFormat('EEEE d MMMM', 'fr_FR').format(start);
      case PeriodKind.week:
        final last = end.subtract(const Duration(days: 1));
        return 'Semaine du ${DateFormat('d MMM', 'fr_FR').format(start)} au ${DateFormat('d MMM', 'fr_FR').format(last)}';
      case PeriodKind.month:
        return DateFormat('MMMM yyyy', 'fr_FR').format(start);
      case PeriodKind.year:
        return 'Année ${start.year}';
      case PeriodKind.custom:
        final last = end.subtract(const Duration(days: 1));
        return 'Du ${DateFormat('d MMM', 'fr_FR').format(start)} au ${DateFormat('d MMM yyyy', 'fr_FR').format(last)}';
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Period && other.kind == kind && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(kind, start, end);
}

/// Début de la journée en cours (ouverture de caisse).
DateTime startOfToday() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}
