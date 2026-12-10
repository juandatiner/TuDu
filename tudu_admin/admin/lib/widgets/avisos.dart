import 'package:flutter/material.dart';

/// Colores y estilo de los avisos (SnackBar) de la app.
///
/// Tonos de la marca un poco más oscuros que los puros (`Colors.red`,
/// `Colors.green`): el texto blanco se lee bien y no chocan con el verde
/// tudu del resto de la interfaz.
class AvisoColor {
  static const Color exito = Color(0xFF78BF32); // verde tudu, el de los botones
  static const Color error = Color(0xFFD9443F); // rojo suave
  static const Color alerta = Color(0xFFB86E12); // naranja tostado
  static const Color info = Color(0xFF3A3A3C); // gris oscuro neutro
}

/// Tema común de los avisos: flotantes, letra de 14 y esquinas como las
/// tarjetas. Lo usa el `ThemeData` de la app; cada aviso solo elige color.
const SnackBarThemeData temaAvisos = SnackBarThemeData(
  backgroundColor: AvisoColor.error,
  contentTextStyle: TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: Colors.white,
    height: 1.3,
  ),
  behavior: SnackBarBehavior.floating,
  elevation: 2,
  insetPadding: EdgeInsets.fromLTRB(16, 0, 16, 16),
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(14)),
  ),
);
