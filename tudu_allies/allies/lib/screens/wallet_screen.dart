import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../widgets/estilo_tudu.dart';
import '../services/api.dart';

/// Billetera del aliado: lo que tudu le debe y lo ya pagado (netos), y su
/// calificación con las reseñas de clientes. Poco texto, cifras grandes.
class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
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

  String _pesos(num v) => '\$ ${v.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.')}';

  Widget _cifra(String t, num v, Color c, IconData icono) => Expanded(
        child: TarjetaTuDu(
          margin: EdgeInsets.zero,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: c.withValues(alpha: 0.12), shape: BoxShape.circle),
              child: Icon(icono, color: c, size: 22),
            ),
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(_pesos(v), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: TuDu.texto)),
            ),
            const SizedBox(height: 2),
            Text(t, style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final pagos = List<Map<String, dynamic>>.from(d?['payouts'] ?? []);
    return Scaffold(
      backgroundColor: TuDu.fondo,
      appBar: barraTuDu(context, context.tr('wallet')),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _cifra(context.tr('wallet_pending'), (d['earnings']?['pending'] ?? 0) as num,
                        const Color(0xFFB45309), Icons.lock_clock_outlined),
                    const SizedBox(width: 12),
                    _cifra(context.tr('wallet_paid'), (d['earnings']?['paid'] ?? 0) as num, TuDu.verde,
                        Icons.account_balance_wallet_outlined),
                  ]),
                ),
                const SizedBox(height: 12),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.shield_outlined, size: 16, color: TuDu.textoSecundario),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(context.tr('wallet_note'),
                        style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario, height: 1.4)),
                  ),
                ]),
                const SizedBox(height: 24),
                TituloSeccion(context.tr('wallet_history'), emoji: '🧾'),
                if (pagos.isEmpty)
                  EstadoVacio(
                    icono: Icons.receipt_long_outlined,
                    titulo: context.tr('wallet_empty_title'),
                    cuerpo: context.tr('wallet_empty_body'),
                  )
                else
                  for (final p in pagos)
                    TarjetaTuDu(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      child: Row(children: [
                        Icon(p['status'] == 'paid' ? Icons.check_circle_rounded : Icons.schedule_rounded,
                            color: p['status'] == 'paid' ? TuDu.verde : const Color(0xFFB45309)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(_pesos(p['amount'] as num),
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: TuDu.texto)),
                            Text('${context.tr('service')} #${p['service_request_id']}',
                                style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario)),
                          ]),
                        ),
                        ChipEstado(
                          texto: context.tr(p['status'] == 'paid' ? 'wallet_paid_chip' : 'wallet_pending_chip'),
                          color: p['status'] == 'paid' ? const Color(0xFF15803D) : const Color(0xFFB45309),
                        ),
                      ]),
                    ),
              ]),
            ),
    );
  }
}
