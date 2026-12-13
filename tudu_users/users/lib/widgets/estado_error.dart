import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../providers/theme_provider.dart';

/// No se pudo cargar algo: ícono, el motivo real y un botón para reintentar.
/// Para no confundir un fallo con "no tienes nada".
class EstadoError extends StatelessWidget {
  final String mensaje;
  final VoidCallback onReintentar;
  const EstadoError({super.key, required this.mensaje, required this.onReintentar});

  @override
  Widget build(BuildContext context) {
    final tema = Provider.of<ThemeProvider>(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.cloud_off_rounded, size: 64, color: tema.secondaryTextColor),
          const SizedBox(height: 16),
          Text(mensaje,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, color: tema.textColor, height: 1.4)),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: onReintentar,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(context.tr('retry')),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF78BF32),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
            ),
          ),
        ]),
      ),
    );
  }
}
