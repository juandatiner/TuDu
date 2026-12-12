import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/api.dart';
import 'home_screen.dart' show kAzulAliado;

/// Zona de trabajo: departamento, ciudad y barrio. Los clientes de esa
/// ciudad te encuentran; el barrio solo se muestra (nunca la dirección).
class WorkZoneScreen extends StatefulWidget {
  const WorkZoneScreen({super.key});

  @override
  State<WorkZoneScreen> createState() => _WorkZoneScreenState();
}

class _WorkZoneScreenState extends State<WorkZoneScreen> {
  List<Map<String, dynamic>> _deptos = [];
  List<Map<String, dynamic>> _ciudades = [];
  int? _depto;
  int? _ciudad;
  final _barrio = TextEditingController();
  bool _cargando = true;
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Future.wait([Api.get('/departments'), Api.get('/ally-location')]);
      _deptos = List<Map<String, dynamic>>.from(r[0]['departments'] ?? []);
      final actual = Map<String, dynamic>.from(r[1] ?? {});
      _depto = (actual['department_id'] as num?)?.toInt();
      _ciudad = (actual['city_id'] as num?)?.toInt();
      _barrio.text = actual['neighborhood'] ?? '';
      if (_depto != null) await _cargarCiudades(_depto!);
    } catch (_) {}
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _cargarCiudades(int depto) async {
    final r = await Api.get('/cities', query: {'department_id': '$depto'});
    if (mounted) setState(() => _ciudades = List<Map<String, dynamic>>.from(r['cities'] ?? []));
  }

  Future<void> _guardar() async {
    if (_ciudad == null) return;
    setState(() => _guardando = true);
    try {
      await Api.put('/ally-location', {'city_id': _ciudad, 'neighborhood': _barrio.text.trim()});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('zone_saved')), backgroundColor: kAzulAliado));
      Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  InputDecoration _deco(String t) => InputDecoration(
        labelText: t,
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('work_zone'))),
      body: _cargando
          ? const Center(child: CircularProgressIndicator(color: kAzulAliado))
          : ListView(padding: const EdgeInsets.all(20), children: [
              Text(context.tr('work_zone_help'), style: const TextStyle(color: Colors.black54)),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                initialValue: _depto,
                isExpanded: true,
                decoration: _deco(context.tr('department')),
                items: [for (final d in _deptos) DropdownMenuItem(value: (d['id'] as num).toInt(), child: Text('${d['name']}'))],
                onChanged: (v) {
                  setState(() {
                    _depto = v;
                    _ciudad = null;
                    _ciudades = [];
                  });
                  if (v != null) _cargarCiudades(v);
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                key: ValueKey(_depto),
                initialValue: _ciudades.any((c) => c['id'] == _ciudad) ? _ciudad : null,
                isExpanded: true,
                decoration: _deco(context.tr('city')),
                items: [for (final c in _ciudades) DropdownMenuItem(value: (c['id'] as num).toInt(), child: Text('${c['name']}'))],
                onChanged: (v) => setState(() => _ciudad = v),
              ),
              const SizedBox(height: 12),
              TextField(controller: _barrio, maxLength: 60, decoration: _deco(context.tr('neighborhood_optional'))),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _ciudad == null || _guardando ? null : _guardar,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kAzulAliado,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                  ),
                  child: Text(context.tr('save')),
                ),
              ),
            ]),
    );
  }
}
