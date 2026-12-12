import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/api.dart';
import 'avisos.dart';

const _verde = Color(0xFF78BF32);

/// Mockup "Calificación de aliado": estrellas, tres preguntas rápidas y un
/// comentario opcional. Devuelve true si se guardó.
Future<bool> calificarAliado(BuildContext context, int servicioId) async {
  var estrellas = 0;
  final respuestas = <String, bool?>{'on_time': null, 'professional': null, 'met_expectations': null};
  final comentario = TextEditingController();
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => Padding(
        padding: EdgeInsets.fromLTRB(24, 24, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(ctx.tr('rate_ally_title'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  iconSize: 40,
                  onPressed: () => set(() => estrellas = i),
                  icon: Icon(i <= estrellas ? Icons.star_rounded : Icons.star_outline_rounded, color: Colors.amber),
                ),
            ]),
            for (final k in respuestas.keys)
              Row(children: [
                Expanded(child: Text(ctx.tr('rate_$k'))),
                ChoiceChip(
                  label: Text(ctx.tr('yes')),
                  selected: respuestas[k] == true,
                  selectedColor: _verde.withValues(alpha: 0.25),
                  onSelected: (_) => set(() => respuestas[k] = true),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: Text(ctx.tr('no')),
                  selected: respuestas[k] == false,
                  onSelected: (_) => set(() => respuestas[k] = false),
                ),
              ]),
            const SizedBox(height: 12),
            TextField(
              controller: comentario,
              maxLines: 3,
              maxLength: 1000,
              decoration: InputDecoration(
                hintText: ctx.tr('rate_comment_hint'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: estrellas == 0
                    ? null
                    : () async {
                        try {
                          await Api.post('/services-in-search/$servicioId/review', {
                            'stars': estrellas,
                            ...respuestas,
                            'comment': comentario.text.trim(),
                          });
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } on ApiException catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(content: Text(e.message), backgroundColor: AvisoColor.alerta));
                          }
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: _verde,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                child: Text(ctx.tr('send'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ]),
        ),
      ),
    ),
  );
  return ok == true;
}

/// Mockup "Reseñas del aliado": promedio, cantidad y lista ordenable.
class ResenasAliado extends StatefulWidget {
  final int allyId;
  const ResenasAliado({super.key, required this.allyId});

  @override
  State<ResenasAliado> createState() => _ResenasAliadoState();
}

class _ResenasAliadoState extends State<ResenasAliado> {
  Map<String, dynamic>? _datos;
  String _orden = 'recent';

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Api.get('/allies/${widget.allyId}/reviews?order=$_orden');
      if (mounted) setState(() => _datos = Map<String, dynamic>.from(r));
    } catch (_) {
      if (mounted) setState(() => _datos = {'count': 0, 'reviews': []});
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _datos;
    if (d == null) return const SizedBox.shrink();
    final lista = List<Map<String, dynamic>>.from(d['reviews'] ?? []);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.star_rounded, color: Colors.amber),
        const SizedBox(width: 4),
        Text(d['average'] == null ? context.tr('no_reviews') : '${d['average']} · ${d['count']} ${context.tr('reviews')}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const Spacer(),
        if (lista.isNotEmpty)
          DropdownButton<String>(
            value: _orden,
            underline: const SizedBox.shrink(),
            items: [
              DropdownMenuItem(value: 'recent', child: Text(context.tr('reviews_recent'))),
              DropdownMenuItem(value: 'best', child: Text(context.tr('reviews_best'))),
              DropdownMenuItem(value: 'worst', child: Text(context.tr('reviews_worst'))),
            ],
            onChanged: (v) {
              setState(() => _orden = v ?? 'recent');
              _cargar();
            },
          ),
      ]),
      for (final r in lista.take(10))
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('${r['author']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 8),
              for (var i = 0; i < (r['stars'] as num); i++) const Icon(Icons.star_rounded, size: 14, color: Colors.amber),
            ]),
            if ((r['comment'] ?? '').toString().isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 2), child: Text('${r['comment']}')),
          ]),
        ),
    ]);
  }
}
