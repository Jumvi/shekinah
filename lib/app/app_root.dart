import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/demo_repository.dart';
import '../data/providers.dart';

/// Choisit entre les vraies données et le mode test.
///
/// Changer de mode recrée tout l'état (session, panier, filtres, écrans ouverts) : un panier
/// rempli en mode test ne peut pas devenir une vraie vente.
class AppRoot extends StatefulWidget {
  const AppRoot({super.key, required this.child, this.startInDemo = false});

  final Widget child;
  final bool startInDemo;

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  late bool _demo = widget.startInDemo;

  void _setDemo(bool on) => setState(() => _demo = on);

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      key: ValueKey(_demo),
      overrides: [
        setDemoModeProvider.overrideWithValue(_setDemo),
        if (_demo) ...[
          isDemoProvider.overrideWithValue(true),
          repositoryProvider.overrideWith((ref) {
            final repository = DemoRepository();
            ref.onDispose(repository.dispose);
            return repository;
          }),
          punchDeviceProvider.overrideWith((ref) => demoPunchDevice()),
          // L'appareil sert de tablette à la boutique regardée.
          thisTabletProvider.overrideWith((ref) async =>
              (tabletId: 'demo', secret: 'demo', shopId: ref.watch(meProvider).shopId ?? 'kolwezi-centre')),
          currentProfileProvider.overrideWith((ref) => ref.watch(repositoryProvider).profile(demoUserId)),
          // La vraie session, s'il y en a une, reste ouverte.
          signOutProvider.overrideWithValue(() async => _setDemo(false)),
        ],
      ],
      child: widget.child,
    );
  }
}
