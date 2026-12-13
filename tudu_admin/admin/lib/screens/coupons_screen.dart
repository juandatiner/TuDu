import 'package:flutter/material.dart';

import '../config.dart';
import '../services/api.dart';

/// Cupones de descuento. El descuento lo pone tudu (sale de la comisión, nunca
/// del neto del aliado) y cada cliente puede usar un cupón una sola vez.
class CouponsScreen extends StatefulWidget {
  const CouponsScreen({super.key});

  @override
  State<CouponsScreen> createState() => _CouponsScreenState();
}

class _CouponsScreenState extends State<CouponsScreen> {
  List<Map<String, dynamic>> _cupones = [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Api.get('/api/admin/coupons');
      if (!mounted) return;
      setState(() {
        _cupones = List<Map<String, dynamic>>.from(r as List);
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

  String _resumen(Map<String, dynamic> c) {
    final partes = <String>[
      c['kind'] == 'percent' ? '${c['value']}%' : _pesos(c['value']),
      if (c['max_discount'] != null) 'máx. ${_pesos(c['max_discount'])}',
      if ((c['min_amount'] ?? 0) > 0) 'desde ${_pesos(c['min_amount'])}',
      if (c['first_service_only'] == true) 'primer servicio',
      'usos ${c['uses']}${c['max_uses'] != null ? '/${c['max_uses']}' : ''}',
      if (c['expires_at'] != null) 'vence ${DateTime.parse(c['expires_at']).toLocal().toString().substring(0, 10)}',
    ];
    return partes.join(' · ');
  }

  Future<void> _activar(Map<String, dynamic> c, bool activo) async {
    try {
      await Api.put('/api/admin/coupons/${c['id']}', {'active': activo});
      _cargar();
    } catch (e) {
      _aviso('$e');
    }
  }

  Future<void> _nuevo() async {
    final creado = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _NuevoCupon(),
    );
    if (creado == true) _cargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Config.backgroundColor,
      appBar: AppBar(title: const Text('Cupones')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _nuevo,
        icon: const Icon(Icons.add),
        label: const Text('Nuevo cupón'),
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _cupones.isEmpty
              ? const Center(child: Text('Aún no hay cupones'))
              : RefreshIndicator(
                  onRefresh: _cargar,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                    itemCount: _cupones.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final c = _cupones[i];
                      return Card(
                        child: SwitchListTile(
                          title: Text(c['code'], style: const TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1)),
                          subtitle: Text(_resumen(c)),
                          value: c['active'] == true,
                          onChanged: (v) => _activar(c, v),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

class _NuevoCupon extends StatefulWidget {
  const _NuevoCupon();

  @override
  State<_NuevoCupon> createState() => _NuevoCuponState();
}

class _NuevoCuponState extends State<_NuevoCupon> {
  final _codigo = TextEditingController();
  final _valor = TextEditingController();
  final _tope = TextEditingController();
  final _minimo = TextEditingController();
  final _usos = TextEditingController();
  String _tipo = 'percent';
  bool _primerServicio = false;
  DateTime? _vence;
  bool _guardando = false;

  @override
  void dispose() {
    for (final c in [_codigo, _valor, _tope, _minimo, _usos]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    setState(() => _guardando = true);
    try {
      await Api.post('/api/admin/coupons', {
        'code': _codigo.text.trim().toUpperCase(),
        'kind': _tipo,
        'value': int.tryParse(_valor.text.trim()),
        'max_discount': int.tryParse(_tope.text.trim()),
        'min_amount': int.tryParse(_minimo.text.trim()),
        'max_uses': int.tryParse(_usos.text.trim()),
        'first_service_only': _primerServicio,
        if (_vence != null) 'expires_at': DateTime(_vence!.year, _vence!.month, _vence!.day, 23, 59, 59).toUtc().toIso8601String(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  InputDecoration _deco(String t, {String? ayuda}) =>
      InputDecoration(labelText: t, helperText: ayuda, border: const OutlineInputBorder());

  @override
  Widget build(BuildContext context) {
    final numero = TextInputType.number;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          const Text('Nuevo cupón', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          TextField(controller: _codigo, textCapitalization: TextCapitalization.characters, decoration: _deco('Código', ayuda: 'Ej: BIENVENIDO10')),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'percent', label: Text('Porcentaje')),
              ButtonSegment(value: 'fixed', label: Text('Valor fijo')),
            ],
            selected: {_tipo},
            onSelectionChanged: (s) => setState(() => _tipo = s.first),
          ),
          const SizedBox(height: 12),
          TextField(controller: _valor, keyboardType: numero, decoration: _deco(_tipo == 'percent' ? 'Porcentaje (1-100)' : 'Valor en pesos')),
          const SizedBox(height: 12),
          if (_tipo == 'percent') ...[
            TextField(controller: _tope, keyboardType: numero, decoration: _deco('Descuento máximo en pesos (opcional)')),
            const SizedBox(height: 12),
          ],
          TextField(controller: _minimo, keyboardType: numero, decoration: _deco('Valor mínimo del servicio (opcional)')),
          const SizedBox(height: 12),
          TextField(controller: _usos, keyboardType: numero, decoration: _deco('Usos totales (opcional)')),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Solo primer servicio'),
            value: _primerServicio,
            onChanged: (v) => setState(() => _primerServicio = v),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_vence == null ? 'Sin fecha de vencimiento' : 'Vence el ${_vence.toString().substring(0, 10)}'),
            trailing: const Icon(Icons.event),
            onTap: () async {
              final d = await showDatePicker(
                context: context,
                firstDate: DateTime.now(),
                lastDate: DateTime.now().add(const Duration(days: 730)),
              );
              if (d != null) setState(() => _vence = d);
            },
          ),
          const Text(
            'El descuento nunca supera la comisión de tudu: el aliado siempre recibe su pago completo. Cada cliente lo usa una vez.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _guardando ? null : _guardar,
            child: _guardando ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Crear cupón'),
          ),
        ]),
      ),
    );
  }
}
