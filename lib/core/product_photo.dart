import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../app/theme.dart';
import '../data/providers.dart';
import 'config.dart';

/// Photo choisie dans la galerie et réduite, ou null si elle est refusée ou annulée.
Future<XFile?> pickProductPhoto(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final picked =
      await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, maxHeight: 800, imageQuality: 75);
  if (picked == null) return null;
  if (await picked.length() <= maxPhotoBytes) return picked;
  messenger.showSnackBar(const SnackBar(
      content: Text('Photo trop lourde. Choisissez-en une autre.'), backgroundColor: AppColors.danger));
  return null;
}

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
