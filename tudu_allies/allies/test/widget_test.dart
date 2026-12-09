import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:allies/l10n/app_localizations.dart';

/// Claves de traducción que usa el código: `context.tr('x')`,
/// `loc.translate('x')`, `loc.t('x')`. Una clave que falta se ve cruda en
/// pantalla (`otp_resent` en vez de "Código reenviado").
Set<String> clavesUsadasEnLib() {
  final patron = RegExp(r"""\.(?:tr|translate|t)\(\s*'([a-z0-9_]+)'\s*\)""");
  final claves = <String>{};
  for (final f in Directory('lib').listSync(recursive: true)) {
    if (f is File && f.path.endsWith('.dart')) {
      for (final linea in f.readAsLinesSync()) {
        if (linea.trimLeft().startsWith('//')) continue; // ejemplos en comentarios
        for (final m in patron.allMatches(linea)) {
          claves.add(m.group(1)!);
        }
      }
    }
  }
  return claves;
}

void main() {
  final valores = AppLocalizations.valoresParaTests;

  test('español e inglés tienen exactamente las mismas claves', () {
    final es = valores['es']!.keys.toSet();
    final en = valores['en']!.keys.toSet();
    expect(es.difference(en), isEmpty, reason: 'Faltan en inglés');
    expect(en.difference(es), isEmpty, reason: 'Faltan en español');
  });

  test('toda clave usada en el código existe en los dos idiomas', () {
    final usadas = clavesUsadasEnLib();
    expect(usadas, isNotEmpty);
    for (final idioma in ['es', 'en']) {
      final faltan = usadas.difference(valores[idioma]!.keys.toSet());
      expect(faltan, isEmpty, reason: 'Faltan en "$idioma"');
    }
  });

  test('ninguna traducción está vacía', () {
    for (final idioma in valores.keys) {
      final vacias = valores[idioma]!.entries
          .where((e) => e.value.trim().isEmpty)
          .map((e) => e.key);
      expect(vacias, isEmpty, reason: 'Vacías en "$idioma"');
    }
  });
}
