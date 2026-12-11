import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/providers.dart';
import 'config.dart';

/// Photo d'un produit, rangée dans Firestore ou accessible par une adresse web.
class ProductPhoto extends ConsumerWidget {
  const ProductPhoto(this.url, {super.key});

  final String url;

  static const _missing = Icon(Icons.image_not_supported_outlined);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!url.startsWith(firestorePhotoPrefix)) {
      return Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _missing);
    }
    return ref.watch(productPhotoProvider(url.substring(firestorePhotoPrefix.length))).when(
          data: (bytes) => bytes == null
              ? _missing
              : Image.memory(bytes, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _missing),
          error: (_, __) => _missing,
          loading: () => const SizedBox.shrink(),
        );
  }
}
