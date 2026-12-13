import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../screens/home_screen.dart' show kAzulAliado;

/// Logo de TuDu Aliados: "Tu / Du" en azul con el sello ALIADOS debajo.
/// Así la app del aliado nunca se confunde con la del cliente (verde).
class MarcaAliados extends StatelessWidget {
  final double tamano;
  final Color color;

  const MarcaAliados({super.key, this.tamano = 90, this.color = kAzulAliado});

  @override
  Widget build(BuildContext context) {
    TextStyle estilo() => TextStyle(
          fontFamily: 'TitanOne',
          fontSize: tamano,
          color: color,
          height: 0.8,
        );
    final sobreAzul = color != kAzulAliado;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text('Tu', style: estilo(), textAlign: TextAlign.center),
      SizedBox(height: tamano * 0.11),
      Text('Du', style: estilo(), textAlign: TextAlign.center),
      SizedBox(height: tamano * 0.2),
      Container(
        padding: EdgeInsets.symmetric(horizontal: tamano * 0.22, vertical: tamano * 0.06),
        decoration: BoxDecoration(
          color: sobreAzul ? Colors.white : kAzulAliado,
          borderRadius: BorderRadius.circular(40),
        ),
        child: Text(
          context.tr('allies').toUpperCase(),
          style: TextStyle(
            fontFamily: 'TitanOne',
            fontSize: tamano * 0.22,
            letterSpacing: 2,
            color: sobreAzul ? kAzulAliado : Colors.white,
          ),
        ),
      ),
    ]);
  }
}
