import 'package:flutter/material.dart';

import '../config.dart';
import '../services/api.dart';

/// Hilos de soporte de clientes y aliados; el admin responde aquí.
class SupportAdminScreen extends StatefulWidget {
  const SupportAdminScreen({super.key});

  @override
  State<SupportAdminScreen> createState() => _SupportAdminScreenState();
}

class _SupportAdminScreenState extends State<SupportAdminScreen> {
  List<Map<String, dynamic>> _hilos = [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Api.get('/api/admin/support');
      if (mounted) setState(() => _hilos = List<Map<String, dynamic>>.from(r['threads'] ?? []));
    } catch (_) {}
    if (mounted) setState(() => _cargando = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(children: [
        if (_hilos.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Sin mensajes de soporte'))),
        for (final h in _hilos)
          ListTile(
            leading: Icon(h['role'] == 'ally' ? Icons.handyman : Icons.person, color: Config.primaryColor),
            title: Text('${h['email']}'),
            subtitle: Text('${h['last_message']}', maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: (h['unread'] ?? 0) > 0
                ? CircleAvatar(radius: 12, backgroundColor: Colors.red, child: Text('${h['unread']}', style: const TextStyle(color: Colors.white, fontSize: 12)))
                : null,
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => _HiloSoporte(email: h['email'])));
              _cargar();
            },
          ),
      ]),
    );
  }
}

class _HiloSoporte extends StatefulWidget {
  final String email;
  const _HiloSoporte({required this.email});

  @override
  State<_HiloSoporte> createState() => _HiloSoporteState();
}

class _HiloSoporteState extends State<_HiloSoporte> {
  List<Map<String, dynamic>> _mensajes = [];
  final _texto = TextEditingController();

  String get _ruta => '/api/admin/support/${Uri.encodeComponent(widget.email)}';

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final r = await Api.get(_ruta);
    if (mounted) setState(() => _mensajes = List<Map<String, dynamic>>.from(r['messages'] ?? []));
  }

  Future<void> _enviar() async {
    final t = _texto.text.trim();
    if (t.isEmpty) return;
    await Api.post(_ruta, {'body': t});
    _texto.clear();
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.email)),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.all(12), children: [
              for (final m in _mensajes)
                Align(
                  alignment: m['from_admin'] == true ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.all(12),
                    constraints: const BoxConstraints(maxWidth: 420),
                    decoration: BoxDecoration(
                      color: m['from_admin'] == true ? Config.primaryColor.withValues(alpha: 0.2) : Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text('${m['body']}'),
                  ),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Expanded(child: TextField(controller: _texto, decoration: const InputDecoration(hintText: 'Responder...'))),
              IconButton(onPressed: _enviar, icon: const Icon(Icons.send, color: Config.primaryColor)),
            ]),
          ),
        ]),
      ),
    );
  }
}
