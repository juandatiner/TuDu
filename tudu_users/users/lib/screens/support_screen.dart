import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../services/api.dart';
import '../widgets/barra_tudu.dart';

/// Soporte: preguntas frecuentes y chat directo con el equipo de tudu.
class SupportScreen extends StatelessWidget {
  const SupportScreen({super.key});

  static const _color = Color(0xFF78BF32);
  static const _preguntas = ['faq_payment', 'faq_refund', 'faq_delay', 'faq_dispute', 'faq_contact', 'faq_fee'];

  /// Mockup "Soporte": categorías con sus casos frecuentes, preguntas
  /// generales y el chat con un asesor al final.
  static const _categorias = {
    'payments': (Icons.payments_outlined, 4),
    'in_progress': (Icons.engineering_outlined, 3),
    'finished': (Icons.task_alt, 3),
    'delayed': (Icons.schedule, 2),
    'photo': (Icons.account_circle_outlined, 2),
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: barraTuDu(context, context.tr('support')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(context.tr('sup_pick_category'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        for (final e in _categorias.entries)
          Card(
            elevation: 0,
            child: ListTile(
              leading: Icon(e.value.$1, color: _color),
              title: Text(context.tr('sup_${e.key}')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => _CategoriaSoporte(clave: e.key, casos: e.value.$2)),
              ),
            ),
          ),
        const SizedBox(height: 20),
        Text(context.tr('faq_title'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        for (final k in _preguntas)
          Card(
            elevation: 0,
            child: ExpansionTile(
              title: Text(context.tr('${k}_q'), style: const TextStyle(fontWeight: FontWeight.w600)),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [Text(context.tr('${k}_a'))],
            ),
          ),
        const SizedBox(height: 20),
        const _IrAlChat(),
      ]),
    );
  }
}

class _IrAlChat extends StatelessWidget {
  const _IrAlChat();

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Text(context.tr('sup_not_solved'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      const SizedBox(height: 4),
      Text(context.tr('sup_agents_ready'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey)),
      const SizedBox(height: 12),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SupportChatScreen())),
          icon: const Icon(Icons.support_agent),
          label: Text(context.tr('support_chat')),
          style: ElevatedButton.styleFrom(
            backgroundColor: SupportScreen._color,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          ),
        ),
      ),
    ]);
  }
}

/// Mockup "Pagos" (y demás categorías): casos con su solución y el chat.
class _CategoriaSoporte extends StatelessWidget {
  final String clave;
  final int casos;
  const _CategoriaSoporte({required this.clave, required this.casos});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: barraTuDu(context, context.tr('sup_$clave')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        for (var i = 1; i <= casos; i++)
          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('sup_${clave}_${i}_q'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Text(context.tr('sup_${clave}_${i}_a'), style: const TextStyle(height: 1.4)),
              ]),
            ),
          ),
        const SizedBox(height: 20),
        const _IrAlChat(),
      ]),
    );
  }
}

class SupportChatScreen extends StatefulWidget {
  const SupportChatScreen({super.key});

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  List<Map<String, dynamic>> _mensajes = [];
  final _texto = TextEditingController();
  bool _enviando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Api.get('/support/messages');
      if (mounted) setState(() => _mensajes = List<Map<String, dynamic>>.from(r['messages'] ?? []));
    } catch (_) {}
  }

  Future<void> _enviar() async {
    final t = _texto.text.trim();
    if (t.isEmpty) return;
    setState(() => _enviando = true);
    try {
      await Api.post('/support/messages', {'body': t});
      _texto.clear();
      await _cargar();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('support_chat')),
        actions: [IconButton(onPressed: _cargar, icon: const Icon(Icons.refresh))],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: _mensajes.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(context.tr('support_chat_empty'), textAlign: TextAlign.center),
                    ),
                  )
                : ListView(padding: const EdgeInsets.all(12), children: [
                    for (final m in _mensajes)
                      Align(
                        alignment: m['from_admin'] == true ? Alignment.centerLeft : Alignment.centerRight,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.all(12),
                          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                          decoration: BoxDecoration(
                            color: m['from_admin'] == true ? Colors.grey.shade200 : SupportScreen._color.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            if (m['from_admin'] == true)
                              const Text('tudu', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                            Text('${m['body']}', style: const TextStyle(color: Colors.black87)),
                            Text(DateFormat('d MMM HH:mm').format(DateTime.parse(m['created_at']).toLocal()),
                                style: const TextStyle(fontSize: 10, color: Colors.black45)),
                          ]),
                        ),
                      ),
                  ]),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _texto,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText: context.tr('chat_write_message'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                ),
              ),
              IconButton(
                onPressed: _enviando ? null : _enviar,
                icon: const Icon(Icons.send, color: SupportScreen._color),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
