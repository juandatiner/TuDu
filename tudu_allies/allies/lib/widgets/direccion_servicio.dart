import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import '../services/api.dart';
import 'avisos.dart';
import 'estilo_tudu.dart';

/// Estados en los que el aliado asignado puede ver dónde es el trabajo. El
/// servidor aplica la misma regla; esto solo decide si se muestra el botón.
const estadosConDireccion = {'EN PROCESO', 'TERMINADO', 'EN DISPUTA'};

/// Botón "Ver dirección" de un trabajo pagado. Abre una hoja con la dirección
/// que eligió el cliente al pagar y la opción de abrirla en el mapa.
class BotonDireccion extends StatelessWidget {
  final int servicioId;
  const BotonDireccion({super.key, required this.servicioId});

  Future<void> _abrir(BuildContext context) async {
    Map<String, dynamic> d;
    try {
      d = Map<String, dynamic>.from(await Api.get('/services-in-search/$servicioId/address'));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e is ApiException ? e.message : context.tr('connection_error')),
        backgroundColor: AvisoColor.error,
      ));
      return;
    }
    if (!context.mounted) return;
    final virtual = d['virtual'] == true;
    final direccion = (d['address'] ?? '').toString();
    final nota = (d['note'] ?? '').toString();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 18),
            Row(children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: TuDu.verde.withValues(alpha: 0.12), shape: BoxShape.circle),
                child: Icon(virtual ? Icons.videocam_outlined : Icons.location_on_outlined, color: TuDu.verde),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(ctx.tr(virtual ? 'job_virtual' : 'job_address'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: TuDu.texto)),
              ),
            ]),
            const SizedBox(height: 16),
            if (virtual)
              Text(ctx.tr('job_virtual_body'), style: const TextStyle(fontSize: 15, color: TuDu.textoSecundario, height: 1.4))
            else ...[
              SelectableText(direccion, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: TuDu.texto)),
              if (nota.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(nota, style: const TextStyle(fontSize: 14, color: TuDu.textoSecundario)),
              ],
              const SizedBox(height: 10),
              Text(ctx.tr('job_address_private'), style: const TextStyle(fontSize: 12, color: TuDu.textoSecundario)),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: TuDu.verde,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                  ),
                  onPressed: () => launchUrl(
                    Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': direccion}),
                    mode: LaunchMode.externalApplication,
                  ),
                  icon: const Icon(Icons.map_outlined),
                  label: Text(ctx.tr('open_in_maps'), style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: TuDu.verde,
            side: const BorderSide(color: TuDu.verde),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          ),
          onPressed: () => _abrir(context),
          icon: const Icon(Icons.location_on_outlined),
          label: Text(context.tr('see_address'), style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      );
}
