import 'package:flutter/material.dart';

import '../config.dart';
import '../services/api.dart';

/// Mensajes del chat bloqueados por intentar compartir teléfono, correo,
/// redes o dirección. No llegaron a la otra persona; quedan aquí para ver
/// quién insiste en sacar el trato de tudu. Agrupados por cuenta, con el
/// total de intentos, para que los reincidentes salten a la vista.
class ContactViolationsScreen extends StatefulWidget {
  const ContactViolationsScreen({super.key});

  @override
  State<ContactViolationsScreen> createState() => _ContactViolationsScreenState();
}

class _ContactViolationsScreenState extends State<ContactViolationsScreen> {
  List<Map<String, dynamic>> _filas = [];
  bool _cargando = true;
  bool _soloPendientes = true;

  static const _motivos = {
    'numeros': 'Números',
    'correo': 'Correo',
    'link': 'Enlace',
    'usuario_red': 'Usuario de red',
    'red_social': 'Red social / contacto',
    'direccion': 'Dirección',
  };

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Api.get('/api/admin/contact-violations');
      if (!mounted) return;
      setState(() {
        _filas = List<Map<String, dynamic>>.from(r['violations'] ?? []);
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _revisado(Map<String, dynamic> f) async {
    await Api.put('/api/admin/contact-violations/${f['id']}/reviewed');
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) return const Center(child: CircularProgressIndicator());
    final visibles = _filas.where((f) => !_soloPendientes || f['reviewed'] != true).toList();
    final porCuenta = <String, int>{};
    for (final f in _filas) {
      porCuenta[f['sender_email']] = (porCuenta[f['sender_email']] ?? 0) + 1;
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            value: _soloPendientes,
            onChanged: (v) => setState(() => _soloPendientes = v),
            title: const Text('Solo sin revisar'),
            activeThumbColor: Config.primaryColor,
          ),
          if (visibles.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('No hay intentos bloqueados')),
            ),
          for (final f in visibles)
            Card(
              child: ListTile(
                title: Text('${f['sender_email']} · ${f['sender_role'] == 'ally' ? 'Aliado' : 'Cliente'}'),
                subtitle: Text('${_motivos[f['reason']] ?? f['reason']}\n"${f['body']}"\n'
                    '${porCuenta[f['sender_email']]} intento(s) en total · '
                    '${DateTime.parse(f['created_at']).toLocal().toString().substring(0, 16)}'),
                isThreeLine: true,
                trailing: f['reviewed'] == true
                    ? const Icon(Icons.check, color: Config.primaryColor)
                    : IconButton(
                        tooltip: 'Marcar revisado',
                        icon: const Icon(Icons.done_all),
                        onPressed: () => _revisado(f),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}
