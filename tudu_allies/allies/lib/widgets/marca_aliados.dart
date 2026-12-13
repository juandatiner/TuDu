import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../screens/home_screen.dart' show kVerdeTudu, kAzulAliado;

/// Logo de TuDu Aliados: "Tu / Du" en verde con el sello azul ALIADOS debajo.
/// El verde es la marca; el azul solo marca que es la app de aliados.
class MarcaAliados extends StatelessWidget {
  final double tamano;
  final Color color;

  const MarcaAliados({super.key, this.tamano = 90, this.color = kVerdeTudu});

  @override
  Widget build(BuildContext context) {
    TextStyle estilo() => TextStyle(
          fontFamily: 'TitanOne',
          fontSize: tamano,
          color: color,
          height: 0.8,
        );
    final sobreColor = color != kVerdeTudu;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text('Tu', style: estilo(), textAlign: TextAlign.center),
      SizedBox(height: tamano * 0.11),
      Text('Du', style: estilo(), textAlign: TextAlign.center),
      SizedBox(height: tamano * 0.2),
      Container(
        padding: EdgeInsets.symmetric(horizontal: tamano * 0.22, vertical: tamano * 0.06),
        decoration: BoxDecoration(
          color: sobreColor ? Colors.white : kAzulAliado,
          borderRadius: BorderRadius.circular(40),
        ),
        child: Text(
          context.tr('allies').toUpperCase(),
          style: TextStyle(
            fontFamily: 'TitanOne',
            fontSize: tamano * 0.22,
            letterSpacing: 2,
            color: sobreColor ? kAzulAliado : Colors.white,
          ),
        ),
      ),
    ]);
  }
}
