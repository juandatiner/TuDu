import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/api.dart';
import '../widgets/estilo_tudu.dart';

/// Calificaciones que los clientes le dejaron al aliado (GET /ally-summary).
/// El autor sale como "Ana G.", nunca con su correo.
class RatingsScreen extends StatefulWidget {
  const RatingsScreen({super.key});

  @override
  State<RatingsScreen> createState() => _RatingsScreenState();
}

class _RatingsScreenState extends State<RatingsScreen> {
  Map<String, dynamic>? _d;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Api.get('/ally-summary');
      if (mounted) setState(() => _d = Map<String, dynamic>.from(r));
    } catch (_) {
      if (mounted) setState(() => _d = {});
    }
  }

  Widget _estrellas(num n, {double tam = 16}) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 1; i <= 5; i++)
          Icon(i <= n.round() ? Icons.star_rounded : Icons.star_outline_rounded, size: tam, color: Colors.amber),
      ]);

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final resenas = List<Map<String, dynamic>>.from(d?['reviews'] ?? []);
    return Scaffold(
      backgroundColor: TuDu.fondo,
      appBar: barraTuDu(context, context.tr('my_ratings')),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                TarjetaTuDu(
                  padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                  child: Column(children: [
                    Text(d['rating'] == null ? '—' : '${d['rating']}',
                        style: const TextStyle(fontSize: 44, fontWeight: FontWeight.bold, color: TuDu.texto)),
                    const SizedBox(height: 6),
                    _estrellas((d['rating'] ?? 0) as num, tam: 26),
                    const SizedBox(height: 8),
                    Text(
                      d['rating'] == null
                          ? context.tr('no_reviews')
                          : '${d['reviews_count']} ${context.tr('reviews_word')}',
                      style: const TextStyle(fontSize: 14, color: TuDu.textoSecundario),
                    ),
                  ]),
                ),
                const SizedBox(height: 12),
                if (resenas.isEmpty)
                  EstadoVacio(
                    icono: Icons.star_outline_rounded,
                    titulo: context.tr('no_reviews_title'),
                    cuerpo: context.tr('no_reviews_body'),
                  )
                else ...[
                  TituloSeccion(context.tr('what_clients_say'), emoji: '💬'),
                  for (final r in resenas)
                    TarjetaTuDu(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: TuDu.verde.withValues(alpha: 0.15),
                            child: Text('${r['author'] ?? '?'}'.characters.first,
                                style: const TextStyle(color: TuDu.verde, fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text('${r['author'] ?? ''}',
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: TuDu.texto)),
                          ),
                          _estrellas((r['stars'] ?? 0) as num, tam: 15),
                        ]),
                        if ('${r['comment'] ?? ''}'.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text('${r['comment']}',
                              style: const TextStyle(fontSize: 14, color: TuDu.textoSecundario, height: 1.4)),
                        ],
                      ]),
                    ),
                ],
              ]),
            ),
    );
  }
}
