import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/api.dart';

/// Mockup "Resultados del servicio": nota y fotos que dejó el aliado al
/// entregar. Se muestra desde TERMINADO para revisar antes de liberar el pago.
class EntregaServicio extends StatelessWidget {
  final int servicioId;
  const EntregaServicio({super.key, required this.servicioId});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<dynamic>(
      future: Api.get('/deliveries/$servicioId'),
      builder: (context, snap) {
        final d = snap.data;
        if (d == null) return const SizedBox.shrink();
        final fotos = List<String>.from(d['images'] ?? []);
        final nota = (d['note'] ?? '').toString();
        if (fotos.isEmpty && nota.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('delivery_results'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            if (nota.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(nota)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final url in fotos)
                GestureDetector(
                  onTap: () => showDialog(
                    context: context,
                    builder: (_) => Dialog(child: InteractiveViewer(child: Image.network(url))),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(url, width: 96, height: 96, fit: BoxFit.cover),
                  ),
                ),
            ]),
          ]),
        );
      },
    );
  }
}
