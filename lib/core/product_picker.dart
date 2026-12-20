import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/providers.dart';
import '../models/models.dart';
import 'format.dart';
import 'widgets.dart';

/// Recherche d'un produit du catalogue (nom, référence, marque, catégorie).
Future<Product?> pickProduct(BuildContext context) =>
    showDialog<Product>(context: context, builder: (_) => const _ProductPickerDialog());

class _ProductPickerDialog extends ConsumerStatefulWidget {
  const _ProductPickerDialog();

  @override
  ConsumerState<_ProductPickerDialog> createState() => _ProductPickerDialogState();
}

class _ProductPickerDialogState extends ConsumerState<_ProductPickerDialog> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Choisir un produit', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            TextField(
              autofocus: true,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Nom, référence, marque…'),
              onChanged: (v) => setState(() => query = v.toLowerCase()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: AsyncView(
                value: products,
                builder: (list) {
                  final filtered = list
                      .where((p) => query.isEmpty ||
                          '${p.name} ${p.reference} ${p.brand} ${p.category} ${p.engine}'.toLowerCase().contains(query))
                      .toList();
                  if (filtered.isEmpty) return const EmptyState('Aucun produit trouvé.');
                  return ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Divider(),
                    itemBuilder: (_, i) {
                      final p = filtered[i];
                      return ListTile(
                        title: Text(p.name),
                        subtitle: Text(p.subtitle),
                        trailing: Text(money(p.price)),
                        onTap: () => Navigator.of(context).pop(p),
                      );
                    },
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
