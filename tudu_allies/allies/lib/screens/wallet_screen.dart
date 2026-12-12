import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/api.dart';
import 'home_screen.dart' show kAzulAliado;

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

  Widget _cifra(String t, num v, Color c) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: c.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t, style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 6),
            Text(_pesos(v), style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: c)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('wallet'))),
      body: d == null
          ? const Center(child: CircularProgressIndicator(color: kAzulAliado))
          : RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Row(children: [
                  _cifra(context.tr('wallet_pending'), (d['earnings']?['pending'] ?? 0) as num, Colors.orange),
                  const SizedBox(width: 12),
                  _cifra(context.tr('wallet_paid'), (d['earnings']?['paid'] ?? 0) as num, kAzulAliado),
                ]),
                const SizedBox(height: 8),
                Text(context.tr('wallet_note'), style: const TextStyle(fontSize: 12, color: Colors.black45)),
                const SizedBox(height: 20),
                Row(children: [
                  const Icon(Icons.star_rounded, color: Colors.amber, size: 28),
                  const SizedBox(width: 6),
                  Text(d['rating'] == null ? context.tr('no_reviews') : '${d['rating']}',
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  const SizedBox(width: 6),
                  if (d['rating'] != null) Text('(${d['reviews_count']})', style: const TextStyle(color: Colors.black54)),
                ]),
                for (final r in List<Map<String, dynamic>>.from(d['reviews'] ?? []))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Row(children: [
                      Text('${r['author']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(width: 6),
                      for (var i = 0; i < (r['stars'] as num); i++) const Icon(Icons.star_rounded, size: 14, color: Colors.amber),
                    ]),
                    subtitle: (r['comment'] ?? '').toString().isEmpty ? null : Text('${r['comment']}'),
                  ),
                if ((d['payouts'] as List?)?.isNotEmpty == true) ...[
                  const SizedBox(height: 16),
                  Text(context.tr('wallet_history'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  for (final p in List<Map<String, dynamic>>.from(d['payouts']))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(p['status'] == 'paid' ? Icons.check_circle : Icons.schedule,
                          color: p['status'] == 'paid' ? kAzulAliado : Colors.orange),
                      title: Text(_pesos(p['amount'] as num)),
                      subtitle: Text('#${p['service_request_id']}'),
                    ),
                ],
              ]),
            ),
    );
  }
}
