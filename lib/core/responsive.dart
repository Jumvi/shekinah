import 'package:flutter/material.dart';

/// Les trois largeurs de référence de l'application.
enum ScreenSize { phone, tablet, desktop }

const phoneMaxWidth = 600.0;
const tabletMaxWidth = 1024.0;

ScreenSize screenSizeOf(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  if (w < phoneMaxWidth) return ScreenSize.phone;
  if (w < tabletMaxWidth) return ScreenSize.tablet;
  return ScreenSize.desktop;
}

extension ResponsiveContext on BuildContext {
  ScreenSize get screenSize => screenSizeOf(this);
  bool get isPhone => screenSize == ScreenSize.phone;
  bool get isDesktop => screenSize == ScreenSize.desktop;
}

/// Contenu centré à largeur limitée : jamais un champ de 1 500 px de large.
class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, required this.child, this.maxWidth = 1200, this.padding});

  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final pad = padding ?? EdgeInsets.all(context.isPhone ? 16 : 24);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(padding: pad, child: child),
      ),
    );
  }
}

/// Page défilante standard : colonne centrée, espacée, à largeur limitée.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.maxWidth = 1200, this.bottomPadding = 32});

  final List<Widget> children;
  final double maxWidth;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: MaxWidth(
        maxWidth: maxWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Grille qui place 1, 2 ou 4 éléments par ligne selon la largeur disponible.
class AdaptiveGrid extends StatelessWidget {
  const AdaptiveGrid({super.key, required this.children, this.minItemWidth = 160, this.maxColumns = 4, this.spacing = 12});

  final List<Widget> children;
  final double minItemWidth;
  final int maxColumns;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      var columns = (constraints.maxWidth / (minItemWidth + spacing)).floor().clamp(1, maxColumns);
      if (columns == 3 && children.length == 4) columns = 2; // 2 × 2 plutôt que 3 + 1
      final itemWidth = (constraints.maxWidth - spacing * (columns - 1)) / columns;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [for (final c in children) SizedBox(width: itemWidth, child: c)],
      );
    });
  }
}

/// Liste et détail côte à côte sur grand écran ; liste seule sur téléphone.
class ListDetailLayout extends StatelessWidget {
  const ListDetailLayout({super.key, required this.list, this.detail, this.listWidth = 420});

  final Widget list;
  final Widget? detail;
  final double listWidth;

  @override
  Widget build(BuildContext context) {
    if (context.isPhone || detail == null) return list;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: listWidth, child: list),
        const VerticalDivider(width: 1),
        Expanded(child: detail!),
      ],
    );
  }
}
