import 'package:flutter/material.dart';

import '../config.dart';
import '../services/api.dart';

/// Dinero de los servicios: disputas por resolver y lo que tudu le debe a
/// cada aliado. Mientras no haya split automático en MercadoPago, el admin
/// transfiere el neto al aliado y aquí lo marca pagado.
class MoneyScreen extends StatefulWidget {
  const MoneyScreen({super.key});

  @override
  State<MoneyScreen> createState() => _MoneyScreenState();
}

class _MoneyScreenState extends State<MoneyScreen> {
  List<Map<String, dynamic>> _disputas = [];
  List<Map<String, dynamic>> _pagos = [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Future.wait([Api.get('/api/admin/disputes'), Api.get('/api/admin/payouts')]);
      if (!mounted) return;
      setState(() {
        _disputas = List<Map<String, dynamic>>.from(r[0]['disputes'] ?? []);
        _pagos = List<Map<String, dynamic>>.from(r[1]['payouts'] ?? []);
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargando = false);
      _aviso('$e');
    }
  }

  void _aviso(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  String _pesos(num v) => '\$ ${v.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.')}';

  Future<void> _resolver(Map<String, dynamic> d, String decision) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(decision == 'release' ? '¿Pagarle al aliado?' : '¿Devolverle al cliente?'),
        content: Text(decision == 'release'
            ? 'El servicio queda FINALIZADO y se registra el pago al aliado.'
            : 'Se reembolsa el total al cliente en MercadoPago y el servicio queda CANCELADO.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Volver')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmar')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Api.put('/api/admin/disputes/${d['id']}', {'decision': decision});
      _cargar();
    } catch (e) {
      _aviso('$e');
    }
  }

  Future<void> _marcarPagado(Map<String, dynamic> p) async {
    try {
      await Api.put('/api/admin/payouts/${p['id']}/paid');
      _cargar();
    } catch (e) {
      _aviso('$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) return const Center(child: CircularProgressIndicator());
    final pendientes = _pagos.where((p) => p['status'] == 'pending').toList();
    final totalPendiente = pendientes.fold<num>(0, (a, p) => a + (p['amount'] as num));
    return DefaultTabController(
      length: 2,
      child: Column(children: [
        TabBar(
          labelColor: Config.primaryColor,
          indicatorColor: Config.primaryColor,
          tabs: [
            Tab(text: 'Disputas (${_disputas.length})'),
            Tab(text: 'Pagos a aliados (${pendientes.length})'),
          ],
        ),
        Expanded(
          child: TabBarView(children: [
            RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                if (_disputas.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Sin disputas abiertas'))),
                for (final d in _disputas)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${d['title']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        Text('Cliente: ${d['user_email']}\nAliado: ${d['ally_email']}\n'
                            'Pagó: ${_pesos(d['paid_total'] ?? 0)} · Neto aliado: ${_pesos(d['price_net'] ?? 0)}'),
                        const SizedBox(height: 8),
                        Text('Motivo: ${d['dispute_reason'] ?? '-'}', style: const TextStyle(fontStyle: FontStyle.italic)),
                        const SizedBox(height: 10),
                        Row(children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => _resolver(d, 'refund'),
                              child: const Text('Reembolsar cliente', style: TextStyle(color: Colors.red)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () => _resolver(d, 'release'),
                              style: ElevatedButton.styleFrom(backgroundColor: Config.primaryColor, foregroundColor: Colors.white),
                              child: const Text('Pagar al aliado'),
                            ),
                          ),
                        ]),
                      ]),
                    ),
                  ),
              ]),
            ),
            RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Text('Pendiente por transferir: ${_pesos(totalPendiente)}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                for (final p in _pagos)
                  Card(
                    child: ListTile(
                      title: Text('${p['ally_email']} · ${_pesos(p['amount'])}'),
                      subtitle: Text('Servicio #${p['service_request_id']}'
                          '${p['paid_at'] != null ? ' · pagado ${p['paid_at'].toString().substring(0, 10)}' : ''}'),
                      trailing: p['status'] == 'paid'
                          ? const Icon(Icons.check_circle, color: Config.primaryColor)
                          : TextButton(onPressed: () => _marcarPagado(p), child: const Text('Marcar pagado')),
                    ),
                  ),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}
