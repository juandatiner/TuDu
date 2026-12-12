import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/session_service.dart';

import '../l10n/app_localizations.dart';
import '../models/service_in_search.dart';
import '../screens/checkout_screen.dart';
import '../screens/receipt_screen.dart';
import '../services/api.dart';
import '../services/payments_api.dart';
import 'avisos.dart';
import 'entrega_servicio.dart';
import 'pantalla_resultado.dart';
import 'resenas.dart';
import '../screens/chat_screen.dart';
import '../screens/support_screen.dart';

/// Botones del detalle de un servicio según su estado (mockup "Detalles del
/// servicio" En Proceso / Terminado / Retrasado):
/// - PENDIENTE DE PAGO: Pagar · Cancelar
/// - EN PROCESO: Cancelar (con reembolso dentro de la ventana)
/// - RETRASADO: Cancelar con reembolso total
/// - TERMINADO: Liberar pago · No estoy conforme (disputa)
/// Lo que ya existe del detalle (estilo, secciones) no se toca.
class AccionesServicio extends StatelessWidget {
  final ServiceInSearch servicio;
  final VoidCallback alCambiar;

  const AccionesServicio({super.key, required this.servicio, required this.alCambiar});

  static const _verde = Color(0xFF78BF32);

  @override
  Widget build(BuildContext context) {
    final estado = servicio.effectiveStatus;
    final botones = <Widget>[];

    if (estado == 'PENDIENTE DE PAGO') {
      botones.add(_boton(context, context.tr('pay_service'), _verde, () => _pagar(context)));
      botones.add(_texto(context, context.tr('cancel_service'), () => _cancelar(context)));
    } else if (estado == 'EN PROCESO' || estado == 'RETRASADO') {
      if (estado == 'RETRASADO') {
        botones.add(_aviso(context, context.tr('service_delayed_help')));
      }
      botones.add(_boton(context, context.tr('contact_ally'), _verde, () => _abrirChat(context)));
      botones.add(_boton(context, context.tr('cancel_service'), Colors.red, () => _cancelar(context)));
      if (estado == 'RETRASADO') botones.add(_texto(context, context.tr('contact_support'), () => _soporte(context)));
    } else if (estado == 'TERMINADO') {
      botones.add(_boton(context, context.tr('review_results'), _verde, () => _revisar(context)));
      botones.add(_texto(context, context.tr('contact_ally'), () => _abrirChat(context)));
    } else if (estado == 'FINALIZADO') {
      botones.add(_boton(context, context.tr('rate_ally'), _verde, () async {
        if (await calificarAliado(context, servicio.id) && context.mounted) {
          _mostrar(context, context.tr('rate_thanks'), AvisoColor.exito);
        }
      }));
    } else if (estado == 'EN DISPUTA') {
      botones.add(_aviso(context, context.tr('dispute_in_review')));
    }
    if (const ['TERMINADO', 'FINALIZADO', 'EN DISPUTA'].contains(estado)) {
      botones.insert(0, EntregaServicio(servicioId: servicio.id));
    }
    if (servicio.paidAt != null) {
      botones.add(_texto(context, context.tr('receipt_view'), () {
        Navigator.push(context, MaterialPageRoute(builder: (_) => ReceiptScreen(servicioId: servicio.id)));
      }));
    }
    if (botones.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Column(children: botones),
    );
  }

  Widget _boton(BuildContext context, String texto, Color color, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: onTap,
            style: ElevatedButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
              elevation: 3,
            ),
            child: Text(texto, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ),
      );

  Widget _texto(BuildContext context, String texto, VoidCallback onTap) =>
      TextButton(onPressed: onTap, child: Text(texto, style: const TextStyle(color: Colors.grey)));

  Widget _aviso(BuildContext context, String texto) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(texto, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: Colors.grey)),
      );

  void _mostrar(BuildContext context, String msg, Color color) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: color));

  Future<void> _pagar(BuildContext context) async {
    final pagado = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CheckoutScreen(servicioId: servicio.id, titulo: servicio.title)),
    );
    if (pagado == true) alCambiar();
  }

  Future<String?> _pedirMotivo(BuildContext context, String titulo, String cuerpo, String confirmar) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(cuerpo),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            maxLines: 3,
            decoration: InputDecoration(hintText: ctx.tr('write_reason'), border: const OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('back'))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: Text(confirmar, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Future<void> _cancelar(BuildContext context) async {
    final pagado = servicio.paidAt != null;
    final motivo = await _pedirMotivo(
      context,
      context.tr('cancel_confirm_title'),
      context.tr(pagado ? 'cancel_refund_body' : 'cancel_unpaid_body'),
      context.tr('cancel_service'),
    );
    if (motivo == null || !context.mounted) return;
    try {
      final r = await PagosApi.cancelar(servicio.id, motivo);
      if (!context.mounted) return;
      final devuelto = (r['refund'] as num?)?.toInt() ?? 0;
      alCambiar();
      // Mockup "¡Tu servicio ha sido cancelado con éxito!".
      final ir = await PantallaResultado.mostrar<String>(
        context,
        PantallaResultado(
          icono: Icons.heart_broken_outlined,
          color: _verde,
          titulo: context.tr('cancelled_title'),
          texto: devuelto > 0 ? context.tr('cancelled_with_refund') : context.tr('cancelled_ok'),
          nota: context.tr('see_you_soon'),
          botones: [
            (context.tr('explore_services'), 'explorar', true),
            (context.tr('service_details'), 'detalle', false),
          ],
        ),
      );
      if (ir == 'explorar' && context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } on ApiException catch (e) {
      if (!context.mounted) return;
      if (e.code == 'REFUND_WINDOW_CLOSED') {
        _mostrar(context, e.message, AvisoColor.alerta);
        await _disputa(context);
      } else {
        _mostrar(context, e.message, AvisoColor.error);
      }
    }
  }

  /// Mockup "¿Estás satisfecho con los resultados?".
  Future<void> _revisar(BuildContext context) async {
    final r = await PantallaResultado.mostrar<String>(
      context,
      PantallaResultado(
        icono: Icons.fact_check_outlined,
        color: _verde,
        titulo: context.tr('satisfied_title'),
        texto: context.tr('satisfied_body'),
        nota: context.tr('release_auto_notice'),
        botones: [
          (context.tr('satisfied_yes'), 'liberar', true),
          (context.tr('satisfied_no_contact'), 'chat', false),
          (context.tr('open_dispute'), 'disputa', false),
          (context.tr('contact_support'), 'soporte', false),
        ],
      ),
    );
    if (!context.mounted) return;
    switch (r) {
      case 'liberar':
        await _liberar(context);
      case 'chat':
        await _abrirChat(context);
      case 'disputa':
        await _disputa(context);
      case 'soporte':
        _soporte(context);
    }
  }

  Future<void> _liberar(BuildContext context) async {
    try {
      await PagosApi.liberar(servicio.id);
      if (!context.mounted) return;
      alCambiar();
      // Mockup "¡Pago liberado con éxito!" → calificar.
      final calificar = await PantallaResultado.mostrar<bool>(
        context,
        PantallaResultado(
          icono: Icons.celebration_outlined,
          color: _verde,
          titulo: context.tr('released_title'),
          texto: context.tr('released_body'),
          botones: [(context.tr('rate_ally'), true, true)],
        ),
      );
      if (calificar == true && context.mounted && await calificarAliado(context, servicio.id) && context.mounted) {
        _mostrar(context, context.tr('rate_thanks'), AvisoColor.exito);
      }
    } on ApiException catch (e) {
      if (context.mounted) _mostrar(context, e.message, AvisoColor.error);
    }
  }

  Future<void> _abrirChat(BuildContext context) async {
    try {
      final c = await Api.get('/services-in-search/${servicio.id}/chat');
      if (!context.mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            chatId: (c['id'] as num).toInt(),
            nombre: '${c['name']}',
            userEmail: Provider.of<SessionService>(context, listen: false).userEmail ?? '',
            avatarUrl: c['avatar_url'] as String?,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (context.mounted) _mostrar(context, e.message, AvisoColor.alerta);
    }
  }

  void _soporte(BuildContext context) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => const SupportChatScreen()));

  Future<void> _disputa(BuildContext context) async {
    final motivo = await _pedirMotivo(
      context,
      context.tr('open_dispute'),
      context.tr('dispute_body'),
      context.tr('send'),
    );
    if (motivo == null || !context.mounted) return;
    try {
      await PagosApi.disputar(servicio.id, motivo);
      if (!context.mounted) return;
      _mostrar(context, context.tr('dispute_sent'), AvisoColor.info);
      alCambiar();
    } on ApiException catch (e) {
      if (context.mounted) _mostrar(context, e.message, AvisoColor.error);
    }
  }
}
