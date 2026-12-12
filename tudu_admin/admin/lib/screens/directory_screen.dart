import 'package:flutter/material.dart';

import '../config.dart';
import '../services/api.dart';

/// Directorio: usuarios o aliados con búsqueda; al tocar uno se ve su
/// resumen (servicios por estado, calificación, intentos de contacto y,
/// en aliados, pagos pendientes y hechos).
class DirectoryScreen extends StatefulWidget {
  final bool aliados;
  const DirectoryScreen({super.key, required this.aliados});

  @override
  State<DirectoryScreen> createState() => _DirectoryScreenState();
}

class _DirectoryScreenState extends State<DirectoryScreen> {
  List<Map<String, dynamic>> _cuentas = [];
  bool _cargando = true;
  final _buscar = TextEditingController();

  String get _tipo => widget.aliados ? 'allies' : 'users';

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final r = await Api.get('/api/admin/directory', query: {'type': _tipo, 'q': _buscar.text.trim()});
      if (mounted) setState(() => _cuentas = List<Map<String, dynamic>>.from(r['accounts'] ?? []));
    } catch (_) {}
    if (mounted) setState(() => _cargando = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Config.backgroundColor,
      appBar: AppBar(title: Text(widget.aliados ? 'Aliados' : 'Usuarios')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _buscar,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _cargar(),
            decoration: InputDecoration(
              hintText: 'Buscar por nombre o correo',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: _cargando
              ? const Center(child: CircularProgressIndicator())
              : ListView(children: [
                  if (_cuentas.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Sin resultados'))),
                  for (final c in _cuentas)
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: Config.primaryColor,
                        backgroundImage: (c['avatar_image'] as String?)?.startsWith('http') == true ? NetworkImage(c['avatar_image']) : null,
                        child: (c['avatar_image'] as String?)?.startsWith('http') == true ? null : const Icon(Icons.person, color: Colors.white),
                      ),
                      title: Text('${c['nombre'] ?? ''} ${c['apellido'] ?? ''}'.trim().isEmpty ? '${c['email']}' : '${c['nombre']} ${c['apellido']}'),
                      subtitle: Text('${c['email']}${widget.aliados ? ' · KYC ${c['kyc_status'] ?? 'pending'}' : ''}'),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _Detalle(cuenta: c, tipo: _tipo))),
                    ),
                ]),
        ),
      ]),
    );
  }
}

class _Detalle extends StatelessWidget {
  final Map<String, dynamic> cuenta;
  final String tipo;
  const _Detalle({required this.cuenta, required this.tipo});

  String _pesos(num v) => '\$ ${v.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.')}';

  @override
  Widget build(BuildContext context) {
    final aliado = tipo == 'allies';
    return Scaffold(
      backgroundColor: Config.backgroundColor,
      appBar: AppBar(title: Text('${cuenta['email']}')),
      body: FutureBuilder<dynamic>(
        future: Api.get('/api/admin/directory/${Uri.encodeComponent(cuenta['email'])}', query: {'type': tipo}),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final d = Map<String, dynamic>.from(snap.data);
          final porEstado = Map<String, dynamic>.from(d['by_status'] ?? {});
          return ListView(padding: const EdgeInsets.all(16), children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              Chip(label: Text('★ ${d['rating'] ?? '-'} (${d['reviews_count']})')),
              Chip(
                label: Text('Contacto bloqueado: ${d['contact_attempts']}'),
                backgroundColor: (d['contact_attempts'] ?? 0) > 0 ? Colors.red.shade50 : null,
              ),
              if (aliado) Chip(label: Text('Por pagar ${_pesos(d['payouts_pending'] ?? 0)}')),
              if (aliado) Chip(label: Text('Pagado ${_pesos(d['payouts_paid'] ?? 0)}')),
              for (final e in porEstado.entries) Chip(label: Text('${e.key}: ${e.value}')),
            ]),
            const SizedBox(height: 16),
            const Text('Servicios', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            for (final s in List<Map<String, dynamic>>.from(d['services'] ?? []))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${s['title']}'),
                subtitle: Text('#${s['id']} · ${s['status']}'),
                trailing: Text(s[aliado ? 'price_net' : 'price_gross'] == null ? '' : _pesos(s[aliado ? 'price_net' : 'price_gross'])),
              ),
          ]);
        },
      ),
    );
  }
}
