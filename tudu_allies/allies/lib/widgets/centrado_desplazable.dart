import 'package:flutter/material.dart';

/// Columna centrada en pantalla que, si no cabe (teléfono pequeño, letra
/// grande o teclado abierto), se desplaza en vez de mostrar la franja de
/// desbordamiento. Cuando sí cabe se ve igual que un `Column` centrado.
///
/// Los hijos no pueden usar `Expanded`/`Spacer`: el alto no está acotado.
class CentradoDesplazable extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final CrossAxisAlignment crossAxisAlignment;

  const CentradoDesplazable({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
    this.crossAxisAlignment = CrossAxisAlignment.center,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, caja) => SingleChildScrollView(
        padding: padding,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (caja.maxHeight - padding.vertical).clamp(0, double.infinity),
            minWidth: (caja.maxWidth - padding.horizontal).clamp(0, double.infinity),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: crossAxisAlignment,
            children: children,
          ),
        ),
      ),
    );
  }
}
