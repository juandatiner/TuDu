import 'dart:io';

import 'package:flutter/services.dart';

/// En los tests Flutter dibuja con una fuente donde cada letra es un cuadrado
/// de 1em: los textos salen mucho más anchos que en el teléfono y aparecen
/// desbordes que no existen. Para medir de verdad se carga una fuente real
/// (Roboto, la de Android; en iPhone SF mide casi igual) con el nombre de la fuente por
/// defecto, más TitanOne y los íconos de Material.
Future<void> cargarFuentesReales() async {
  Future<void> cargar(String familia, List<String> rutas) async {
    final loader = FontLoader(familia);
    var alguna = false;
    for (final r in rutas) {
      final f = File(r);
      if (f.existsSync()) {
        final bytes = f.readAsBytesSync();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
        alguna = true;
      }
    }
    if (alguna) await loader.load();
  }

  // Roboto y los íconos vienen con el SDK de Flutter (FLUTTER_ROOT lo define
  // `flutter test`). Arial queda de respaldo si no están.
  final sdk = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  await cargar('Roboto', [
    for (final p in ['Regular', 'Medium', 'Bold']) '$sdk/Roboto-$p.ttf',
    '/System/Library/Fonts/Supplemental/Arial.ttf',
  ]);
  await cargar('TitanOne', ['assets/fonts/TitanOne-Regular.ttf']);
  await cargar('MaterialIcons', ['$sdk/MaterialIcons-Regular.otf']);
}
