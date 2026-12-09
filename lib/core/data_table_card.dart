import 'package:flutter/material.dart';

import '../app/theme.dart';
import 'responsive.dart';
import 'widgets.dart';

/// Colonne d'un [DataTableCard].
class TableCol<T> {
  const TableCol(this.label, this.cell, {this.sortKey, this.numeric = false});

  final String label;
  final Widget Function(T row) cell;

  /// Valeur de tri ; colonne non triable si null.
  final Comparable<Object?>? Function(T row)? sortKey;
  final bool numeric;
}

/// Tableau de données pour grand écran : recherche, tri par colonne, filtres,
/// compteur. Sur téléphone, les lignes deviennent des cartes ([mobileTile]).
class DataTableCard<T> extends StatefulWidget {
  const DataTableCard({
    super.key,
    required this.rows,
    required this.columns,
    required this.mobileTile,
    this.searchText,
    this.searchHint = 'Rechercher',
    this.filters = const [],
    this.onTap,
    this.emptyText = 'Aucun élément.',
    this.countLabel,
    this.initialSort,
  });

  final List<T> rows;
  final List<TableCol<T>> columns;
  final Widget Function(T row) mobileTile;

  /// Texte sur lequel porte la recherche ; pas de champ de recherche si null.
  final String Function(T row)? searchText;
  final String searchHint;

  /// Filtres affichés à côté de la recherche (listes déroulantes, puces…).
  final List<Widget> filters;
  final ValueChanged<T>? onTap;
  final String emptyText;

  /// Libellé du compteur, ex. (n) => '$n utilisateurs'.
  final String Function(int count)? countLabel;
  final int? initialSort;

  @override
  State<DataTableCard<T>> createState() => _DataTableCardState<T>();
}

class _DataTableCardState<T> extends State<DataTableCard<T>> {
  String query = '';
  int? sortColumn;
  bool ascending = true;

  @override
  void initState() {
    super.initState();
    sortColumn = widget.initialSort;
  }

  List<T> get _visible {
    final q = query.trim().toLowerCase();
    final list = [
      for (final r in widget.rows)
        if (q.isEmpty || widget.searchText == null || widget.searchText!(r).toLowerCase().contains(q)) r,
    ];
    final key = sortColumn == null ? null : widget.columns[sortColumn!].sortKey;
    if (key != null) {
      list.sort((a, b) {
        final ka = key(a), kb = key(b);
        final c = ka == null ? (kb == null ? 0 : -1) : (kb == null ? 1 : ka.compareTo(kb));
        return ascending ? c : -c;
      });
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _visible;
    final phone = context.isPhone;

    final search = widget.searchText == null
        ? null
        : SizedBox(
            width: phone ? double.infinity : 280,
            child: TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search, size: 20),
                hintText: widget.searchHint,
                isDense: true,
              ),
              onChanged: (v) => setState(() => query = v),
            ),
          );
    final count = Text(widget.countLabel?.call(rows.length) ?? '${rows.length} lignes',
        style: const TextStyle(color: AppColors.muted, fontSize: 13, fontWeight: FontWeight.w500));

    if (phone) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (search != null) ...[search, const SizedBox(height: 8)],
        for (final f in widget.filters) Padding(padding: const EdgeInsets.only(bottom: 8), child: f),
        count,
        const SizedBox(height: 8),
        if (rows.isEmpty) EmptyState(widget.emptyText),
        for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 8), child: widget.mobileTile(r)),
      ]);
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(children: [
            Expanded(
              child: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (search != null) search,
                ...widget.filters,
              ]),
            ),
            const SizedBox(width: 12),
            count,
          ]),
        ),
        const Divider(),
        if (rows.isEmpty)
          EmptyState(widget.emptyText)
        else
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: DataTable(
                  showCheckboxColumn: false,
                  sortColumnIndex: sortColumn,
                  sortAscending: ascending,
                  headingRowHeight: 44,
                  dataRowMinHeight: 52,
                  dataRowMaxHeight: 60,
                  headingRowColor: const WidgetStatePropertyAll(AppColors.background),
                  headingTextStyle:
                      const TextStyle(fontWeight: FontWeight.w600, color: AppColors.muted, fontSize: 12, letterSpacing: 0.3),
                  columns: [
                    for (var i = 0; i < widget.columns.length; i++)
                      DataColumn(
                        label: Text(widget.columns[i].label.toUpperCase()),
                        numeric: widget.columns[i].numeric,
                        onSort: widget.columns[i].sortKey == null
                            ? null
                            : (col, asc) => setState(() {
                                  sortColumn = col;
                                  ascending = asc;
                                }),
                      ),
                  ],
                  rows: [
                    for (final r in rows)
                      DataRow(
                        onSelectChanged: widget.onTap == null ? null : (_) => widget.onTap!(r),
                        cells: [for (final c in widget.columns) DataCell(c.cell(r))],
                      ),
                  ],
                ),
              ),
            ),
          ),
      ]),
    );
  }
}
