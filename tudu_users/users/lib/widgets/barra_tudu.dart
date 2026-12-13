import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/theme_provider.dart';

/// Barra superior de la app: fondo de tarjeta, flecha verde y título en
/// negrita centrado. La misma de Mis tarjetas, Mis datos, Direcciones...
AppBar barraTuDu(BuildContext context, String titulo, {List<Widget>? acciones}) {
  final tema = Provider.of<ThemeProvider>(context);
  return AppBar(
    backgroundColor: tema.cardBgColor,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    centerTitle: true,
    leading: Navigator.of(context).canPop()
        ? IconButton(
            icon: const Icon(Icons.arrow_back, color: Color(0xFF78BF32)),
            onPressed: () => Navigator.pop(context),
          )
        : null,
    title: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(titulo,
          style: TextStyle(color: tema.textColor, fontSize: 24, fontWeight: FontWeight.bold)),
    ),
    actions: acciones,
  );
}
