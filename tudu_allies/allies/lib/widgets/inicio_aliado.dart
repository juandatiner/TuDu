import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/chat_api.dart' show formatoPesos;
import 'estilo_tudu.dart';

/// Piezas del Inicio de TuDu Aliados. Mismo lenguaje visual que la app de
/// usuarios (tarjetas blancas, verde TuDu, títulos en negrita), pensado para
/// lo que un aliado necesita cada día: cuánto gana, qué le falta para recibir
/// más trabajo, qué tiene que entregar y qué solicitudes hay cerca.

/// "hace 5 min", "hace 3 h", "hace 2 días".
String haceCuanto(BuildContext context, String? iso) {
  final f = DateTime.tryParse(iso ?? '');
  if (f == null) return '';
  final d = DateTime.now().difference(f.toLocal());
  if (d.inMinutes < 1) return context.tr('ago_now');
  if (d.inMinutes < 60) return context.tr('ago_min').replaceAll('{n}', '${d.inMinutes}');
  if (d.inHours < 24) return context.tr('ago_hours').replaceAll('{n}', '${d.inHours}');
  return context.tr('ago_days').replaceAll('{n}', '${d.inDays}');
}

/// "1 hora", "3 horas", "1 mes": la unidad viene en plural desde la app.
String tiempoEstimado(dynamic cantidad, dynamic unidad) {
  final u = '${unidad ?? ''}'.trim();
  if ('$cantidad' != '1') return '$cantidad $u';
  const singular = {
    'horas': 'hora', 'días': 'día', 'dias': 'día', 'semanas': 'semana',
    'meses': 'mes', 'años': 'año', 'hours': 'hour', 'days': 'day',
    'weeks': 'week', 'months': 'month', 'years': 'year',
  };
  return '1 ${singular[u.toLowerCase()] ?? u}';
}

/// Publicada hace menos de un día.
bool esNueva(String? iso) {
  final f = DateTime.tryParse(iso ?? '');
  return f != null && DateTime.now().difference(f.toLocal()).inHours < 24;
}

/// Monto del presupuesto como número ("1,200,000" -> 1200000).
num montoDe(dynamic v) => num.tryParse('$v'.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

// ─────────────────────────────────────────────────────────────────────────────
// Ganancias
// ─────────────────────────────────────────────────────────────────────────────

/// Tarjeta verde de ganancias: lo generado este mes en grande y, debajo, lo
/// que está por recibir, lo que viene en camino (trabajos pagados aún sin
/// cerrar) y la calificación.
class TarjetaGanancias extends StatelessWidget {
  final num mes;
  final num porRecibir;
  final num enCamino;
  final double? calificacion;
  final int resenas;
  final VoidCallback onTap;

  const TarjetaGanancias({
    super.key,
    required this.mes,
    required this.porRecibir,
    required this.enCamino,
    required this.calificacion,
    required this.resenas,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    Widget dato(String valor, String etiqueta) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(valor,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
            ),
            const SizedBox(height: 2),
            Text(etiqueta, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.85))),
          ]),
        );

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF86CC40), Color(0xFF5E9E22)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(color: TuDu.verde.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 6)),
          ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(context.tr('earnings_this_month'),
                style: TextStyle(fontSize: 14, color: Colors.white.withValues(alpha: 0.9))),
            const Spacer(),
            Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: 0.9)),
          ]),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(formatoPesos(mes),
                style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Colors.white, height: 1.1)),
          ),
          const SizedBox(height: 16),
          Container(height: 1, color: Colors.white.withValues(alpha: 0.25)),
          const SizedBox(height: 14),
          Row(children: [
            dato(formatoPesos(porRecibir), context.tr('to_receive')),
            dato(formatoPesos(enCamino), context.tr('on_the_way')),
            dato(
              calificacion == null ? '—' : '★ ${calificacion!.toStringAsFixed(1)}',
              resenas == 0
                  ? context.tr('no_ratings_yet')
                  : context.tr('n_reviews').replaceAll('{n}', '$resenas'),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Perfil completo
// ─────────────────────────────────────────────────────────────────────────────

class PasoPerfil {
  final String titulo;
  final IconData icono;
  final bool hecho;
  final VoidCallback? onTap;
  const PasoPerfil({required this.titulo, required this.icono, required this.hecho, this.onTap});
}

/// "Tu perfil está al 60%": barra de progreso y los pasos que faltan. Un
/// perfil completo aparece mejor ante los clientes. Se oculta al llegar al 100%.
class TarjetaPerfilCompleto extends StatelessWidget {
  final List<PasoPerfil> pasos;
  const TarjetaPerfilCompleto({super.key, required this.pasos});

  @override
  Widget build(BuildContext context) {
    final hechos = pasos.where((p) => p.hecho).length;
    if (hechos == pasos.length) return const SizedBox.shrink();
    final pct = (hechos * 100 / pasos.length).round();

    return TarjetaTuDu(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(context.tr('profile_progress').replaceAll('{n}', '$pct'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: TuDu.texto)),
          ),
          Text('$hechos/${pasos.length}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: TuDu.verde)),
        ]),
        const SizedBox(height: 4),
        Text(context.tr('profile_progress_hint'),
            style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario, height: 1.35)),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: LinearProgressIndicator(
            value: hechos / pasos.length,
            minHeight: 8,
            backgroundColor: TuDu.verde.withValues(alpha: 0.15),
            color: TuDu.verde,
          ),
        ),
        const SizedBox(height: 8),
        for (final p in pasos.where((p) => !p.hecho))
          InkWell(
            onTap: p.onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(color: TuDu.verde.withValues(alpha: 0.12), shape: BoxShape.circle),
                  child: Icon(p.icono, size: 18, color: TuDu.verde),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(p.titulo,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: TuDu.texto)),
                ),
                if (p.onTap != null) const Icon(Icons.chevron_right_rounded, color: TuDu.textoSecundario),
              ]),
            ),
          ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Filtros del tablón
// ─────────────────────────────────────────────────────────────────────────────

enum FiltroSolicitudes { todas, miCiudad, nuevas }

enum OrdenSolicitudes { recientes, presupuesto }

class FiltrosTablon extends StatelessWidget {
  final FiltroSolicitudes filtro;
  final OrdenSolicitudes orden;
  final ValueChanged<FiltroSolicitudes> onFiltro;
  final ValueChanged<OrdenSolicitudes> onOrden;

  const FiltrosTablon({
    super.key,
    required this.filtro,
    required this.orden,
    required this.onFiltro,
    required this.onOrden,
  });

  @override
  Widget build(BuildContext context) {
    Widget chip(String texto, bool sel, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: GestureDetector(
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: sel ? TuDu.verde : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: sel ? TuDu.verde : Colors.grey.withValues(alpha: 0.3)),
              ),
              child: Text(texto,
                  style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: sel ? Colors.white : TuDu.texto)),
            ),
          ),
        );

    return SizedBox(
      height: 38,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        chip(context.tr('filter_all'), filtro == FiltroSolicitudes.todas, () => onFiltro(FiltroSolicitudes.todas)),
        chip(context.tr('filter_my_city'), filtro == FiltroSolicitudes.miCiudad,
            () => onFiltro(FiltroSolicitudes.miCiudad)),
        chip(context.tr('filter_new'), filtro == FiltroSolicitudes.nuevas, () => onFiltro(FiltroSolicitudes.nuevas)),
        Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 8), color: Colors.black12),
        const SizedBox(width: 8),
        chip(
          orden == OrdenSolicitudes.presupuesto ? context.tr('sort_budget') : context.tr('sort_recent'),
          false,
          () => onOrden(orden == OrdenSolicitudes.presupuesto ? OrdenSolicitudes.recientes : OrdenSolicitudes.presupuesto),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Chips pequeños de las tarjetas
// ─────────────────────────────────────────────────────────────────────────────

class ChipInfo extends StatelessWidget {
  final IconData icono;
  final String texto;
  final Color color;
  const ChipInfo({super.key, required this.icono, required this.texto, this.color = TuDu.textoSecundario});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icono, size: 14, color: color),
          const SizedBox(width: 4),
          Text(texto, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
        ]),
      );
}

/// Plazo de un trabajo pagado: "Entrega en 3 días", "Entrega hoy" o
/// "Vencido hace 2 días" (en rojo). Null si no hay fecha.
(String, Color)? plazoEntrega(BuildContext context, Map<String, dynamic> t) {
  if (t['status'] != 'EN PROCESO') return null;
  final f = DateTime.tryParse('${t['due_at'] ?? ''}');
  if (f == null) return null;
  final hoy = DateTime.now();
  final dias = DateTime(f.toLocal().year, f.toLocal().month, f.toLocal().day)
      .difference(DateTime(hoy.year, hoy.month, hoy.day))
      .inDays;
  if (dias < 0) return (context.tr('due_overdue').replaceAll('{n}', '${-dias}'), const Color(0xFFB91C1C));
  if (dias == 0) return (context.tr('due_today'), const Color(0xFFB45309));
  if (dias == 1) return (context.tr('due_tomorrow'), const Color(0xFFB45309));
  return (context.tr('due_in_days').replaceAll('{n}', '$dias'), TuDu.verde);
}

// ─────────────────────────────────────────────────────────────────────────────
// Detalle de una solicitud
// ─────────────────────────────────────────────────────────────────────────────

/// Hoja con la solicitud completa: el aliado lee todo antes de proponer.
Future<void> mostrarDetalleSolicitud(
  BuildContext context, {
  required Map<String, dynamic> s,
  required bool puedeProponer,
  required VoidCallback onProponer,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.92,
      minChildSize: 0.4,
      builder: (ctx, scroll) => SafeArea(
        child: Column(children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
          ),
          Expanded(
            child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(24, 18, 24, 16), children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (esNueva(s['created_at']))
                  ChipInfo(icono: Icons.fiber_new_rounded, texto: ctx.tr('badge_new'), color: TuDu.verde),
                if ((s['city_name'] ?? '').toString().isNotEmpty)
                  ChipInfo(icono: Icons.place_outlined, texto: s['city_name']),
                ChipInfo(icono: Icons.access_time_rounded, texto: haceCuanto(ctx, s['created_at'])),
              ]),
              const SizedBox(height: 14),
              Text('${s['title'] ?? ''}',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: TuDu.texto)),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: TuDu.verde.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(ctx.tr('you_would_receive'),
                          style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario)),
                      const SizedBox(height: 2),
                      Text(formatoPesos(montoDe(s['budget'])),
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: TuDu.verde)),
                    ]),
                  ),
                  if (s['time_quantity'] != null)
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(ctx.tr('estimated_time'), style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario)),
                      const SizedBox(height: 2),
                      Text(tiempoEstimado(s['time_quantity'], s['time_unit']),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: TuDu.texto)),
                    ]),
                ]),
              ),
              const SizedBox(height: 20),
              Text(ctx.tr('what_client_needs'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: TuDu.texto)),
              const SizedBox(height: 8),
              Text('${s['description'] ?? ''}',
                  style: const TextStyle(fontSize: 15, color: TuDu.texto, height: 1.5)),
              if ((s['worker_info'] ?? '').toString().trim().isNotEmpty) ...[
                const SizedBox(height: 20),
                Text(ctx.tr('what_client_expects'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: TuDu.texto)),
                const SizedBox(height: 8),
                Text('${s['worker_info']}', style: const TextStyle(fontSize: 15, color: TuDu.texto, height: 1.5)),
              ],
              const SizedBox(height: 20),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.shield_outlined, size: 18, color: TuDu.textoSecundario),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(ctx.tr('request_safety_note'),
                      style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario, height: 1.4)),
                ),
              ]),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: puedeProponer
                    ? () {
                        Navigator.pop(ctx);
                        onProponer();
                      }
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: TuDu.verde,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.grey.shade300,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                child: Text(puedeProponer ? ctx.tr('chat_new_proposal') : ctx.tr('account_in_review'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ),
        ]),
      ),
    ),
  );
}
