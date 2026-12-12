import 'dart:async';
import 'package:flutter/material.dart';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../config.dart';
import '../l10n/app_localizations.dart';
import '../providers/theme_provider.dart';
import '../services/api.dart';
import '../services/chat_api.dart';
import '../services/session_service.dart';
import '../services/socket_sesion.dart';
import '../widgets/avisos.dart';

/// Conversación con un aliado (mockup "Chat Usuario - Aliado").
///
/// Los precios no se escriben en el chat: el servidor bloquea números largos.
/// Van por propuesta, que se pinta como tarjeta con Negociar / Detalles /
/// Aceptar. Mientras hay una propuesta abierta el chat queda en pausa.
class ChatScreen extends StatefulWidget {
  final int chatId;
  final String nombre;
  final String? avatarUrl;
  final String userEmail;

  const ChatScreen({
    super.key,
    required this.chatId,
    required this.nombre,
    required this.userEmail,
    this.avatarUrl,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _texto = TextEditingController();
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _mensajes = [];
  bool _pausado = false;
  bool _cargando = true;
  bool _enviando = false;
  io.Socket? _socket;

  @override
  void initState() {
    super.initState();
    _verPresencia();
    _presencia = Timer.periodic(const Duration(seconds: 30), (_) => _verPresencia());
    _cargar();
    _conectar();
  }

  @override
  void dispose() {
    _presencia?.cancel();
    _socket?.dispose();
    _texto.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _conectar() {
    final sesion = Provider.of<SessionService>(context, listen: false);
    final s = io.io(
      Config.baseUrl.replaceAll('http://', 'ws://').replaceAll('https://', 'wss://'),
      {
        'transports': ['websocket'],
        'autoConnect': true,
        'forceNew': true,
        'auth': firmaSocket({
          'email': widget.userEmail,
          'device_id': sesion.deviceId,
          'device': sesion.deviceInfo ?? '{}',
        }),
      },
    );
    renovarSiVence(s);
    s.on('chatMessage', (data) {
      if (data is Map && data['conversation_id'] == widget.chatId) _cargar();
    });
    _socket = s;
  }

  bool _enLinea = false;
  Timer? _presencia;

  Future<void> _verPresencia() async {
    try {
      final r = await Api.get('/chats/${widget.chatId}/presence');
      if (mounted) setState(() => _enLinea = r['online'] == true);
    } catch (_) {}
  }

  Future<void> _cargar() async {
    try {
      final r = await ChatApi.mensajes(widget.chatId);
      if (!mounted) return;
      setState(() {
        _mensajes = r.mensajes;
        _pausado = r.pausado;
        _cargando = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargando = false);
      _aviso('$e', AvisoColor.error);
    }
  }

  void _aviso(String msg, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: color),
    );
  }

  Future<void> _enviar() async {
    final t = _texto.text.trim();
    if (t.isEmpty || _enviando) return;
    setState(() => _enviando = true);
    try {
      await ChatApi.enviar(widget.chatId, t);
      _texto.clear();
      await _cargar();
    } on ApiException catch (e) {
      // CONTACT_BLOCKED: el texto se queda para que la persona lo corrija.
      _aviso(e.message, e.code == 'CONTACT_BLOCKED' ? AvisoColor.alerta : AvisoColor.error);
    } catch (e) {
      _aviso('$e', AvisoColor.error);
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  Future<void> _foto() async {
    final origen = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_camera),
            title: Text(ctx.tr('chat_photo_camera')),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: Text(ctx.tr('chat_photo_gallery')),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (origen == null) return;
    final archivo = await ImagePicker().pickImage(source: origen, maxWidth: 1600, imageQuality: 75);
    if (archivo == null) return;
    setState(() => _enviando = true);
    try {
      await ChatApi.enviarFoto(widget.chatId, base64Encode(await archivo.readAsBytes()));
      await _cargar();
    } on ApiException catch (e) {
      _aviso(e.message, e.code == 'CONTACT_BLOCKED' ? AvisoColor.alerta : AvisoColor.error);
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  Future<void> _responder(Map<String, dynamic> p, bool aceptar) async {
    try {
      await ChatApi.responder(widget.chatId, p['id'], aceptar: aceptar);
      if (!mounted) return;
      _aviso(context.tr(aceptar ? 'chat_proposal_accepted' : 'chat_proposal_rejected'),
          aceptar ? AvisoColor.exito : AvisoColor.info);
      await _cargar();
    } on ApiException catch (e) {
      _aviso(e.message, AvisoColor.error);
      await _cargar();
    }
  }

  Future<void> _negociar(Map<String, dynamic>? sobre) async {
    final enviado = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _HojaPropuesta(chatId: widget.chatId, base: sobre),
    );
    if (enviado == true) await _cargar();
  }

  void _detalles(Map<String, dynamic> p) {
    final tema = Provider.of<ThemeProvider>(context, listen: false);
    showModalBottomSheet(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(formatoPesos(p['price']),
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: tema.textColor)),
            const SizedBox(height: 6),
            Text('${context.tr('chat_delivery_in')} ${p['days']} ${context.tr('chat_days')}',
                style: TextStyle(color: tema.secondaryTextColor)),
            const SizedBox(height: 16),
            Text(p['scope'] ?? '', style: TextStyle(fontSize: 15, color: tema.textColor)),
            if (p['status'] == 'pending' && p['from'] == 'them') ...[
              const SizedBox(height: 20),
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  _responder(p, false);
                },
                child: Text(context.tr('chat_reject'), style: const TextStyle(color: AvisoColor.error)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tema = Provider.of<ThemeProvider>(context);
    return Scaffold(
      backgroundColor: tema.scaffoldBgColor,
      appBar: AppBar(
        backgroundColor: tema.cardBgColor,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: ThemeProvider.primaryColor),
          onPressed: () => Navigator.pop(context),
        ),
        titleSpacing: 0,
        title: Row(children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: ThemeProvider.primaryColor,
            backgroundImage: widget.avatarUrl != null && widget.avatarUrl!.startsWith('http')
                ? NetworkImage(widget.avatarUrl!)
                : null,
            child: widget.avatarUrl == null ? const Icon(Icons.storefront, color: Colors.white, size: 18) : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(widget.nombre,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: tema.textColor)),
              Text(context.tr(_enLinea ? 'chat_online' : 'chat_offline'),
                  style: TextStyle(fontSize: 12, color: _enLinea ? Colors.green : Colors.grey)),
            ]),
          ),
        ]),
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: _cargando
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    itemCount: _mensajes.length,
                    itemBuilder: (_, i) => _mensaje(_mensajes[i], tema),
                  ),
          ),
          _barra(tema),
        ]),
      ),
    );
  }

  Widget _mensaje(Map<String, dynamic> m, ThemeProvider tema) {
    if (m['kind'] == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text(m['body'] ?? '',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: tema.secondaryTextColor)),
        ),
      );
    }
    if (m['kind'] == 'proposal' && m['proposal'] != null) {
      return _tarjetaPropuesta(Map<String, dynamic>.from(m['proposal']), tema);
    }
    final mio = m['from'] == 'me';
    final hora = DateFormat.Hm().format(DateTime.parse(m['created_at']).toLocal());
    if (m['kind'] == 'image' && m['image_url'] != null) {
      return Align(
        alignment: mio ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.65, maxHeight: 280),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: GestureDetector(
              onTap: () => showDialog(
                context: context,
                builder: (_) => Dialog(child: InteractiveViewer(child: Image.network(m['image_url']))),
              ),
              child: Image.network(m['image_url'], fit: BoxFit.cover),
            ),
          ),
        ),
      );
    }
    return Align(
      alignment: mio ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
        decoration: BoxDecoration(
          color: mio ? ThemeProvider.primaryColor.withValues(alpha: 0.18) : tema.cardBgColor,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(m['body'] ?? '', style: TextStyle(fontSize: 15, color: tema.textColor)),
          const SizedBox(height: 2),
          Text(hora, style: TextStyle(fontSize: 11, color: tema.secondaryTextColor)),
        ]),
      ),
    );
  }

  Widget _tarjetaPropuesta(Map<String, dynamic> p, ThemeProvider tema) {
    final abierta = p['status'] == 'pending';
    final deElla = p['from'] == 'them';
    final estado = {
      'accepted': context.tr('chat_status_accepted'),
      'rejected': context.tr('chat_status_rejected'),
      'countered': context.tr('chat_status_countered'),
    }[p['status']];
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tema.cardBgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeProvider.primaryColor.withValues(alpha: abierta ? 0.8 : 0.25)),
      ),
      child: Column(children: [
        Text(context.tr(deElla ? 'chat_their_proposal' : 'chat_your_proposal'),
            style: TextStyle(fontSize: 13, color: tema.secondaryTextColor)),
        const SizedBox(height: 4),
        Text(formatoPesos(p['price']),
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
              color: tema.textColor,
              decoration: p['status'] == 'countered' || p['status'] == 'rejected' ? TextDecoration.lineThrough : null,
            )),
        Text('${p['days']} ${context.tr('chat_days')}', style: TextStyle(color: tema.secondaryTextColor)),
        const SizedBox(height: 10),
        if (estado != null)
          Text(estado, style: const TextStyle(fontWeight: FontWeight.w600, color: ThemeProvider.primaryColor))
        else
          Row(children: [
            if (deElla) ...[
              Expanded(child: _boton(context.tr('chat_negotiate'), Colors.amber.shade700, () => _negociar(p))),
              const SizedBox(width: 6),
            ],
            Expanded(child: _boton(context.tr('chat_details'), Colors.orange.shade400, () => _detalles(p))),
            if (deElla) ...[
              const SizedBox(width: 6),
              Expanded(child: _boton(context.tr('chat_accept'), ThemeProvider.primaryColor, () => _responder(p, true))),
            ],
          ]),
        if (abierta && !deElla)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(context.tr('chat_waiting_answer'),
                style: TextStyle(fontSize: 12, color: tema.secondaryTextColor)),
          ),
      ]),
    );
  }

  Widget _boton(String texto, Color color, VoidCallback onTap) => ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        ),
        child: FittedBox(child: Text(texto, style: const TextStyle(fontWeight: FontWeight.bold))),
      );

  Widget _barra(ThemeProvider tema) {
    if (_pausado) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        color: tema.cardBgColor,
        child: Text(context.tr('chat_paused'),
            textAlign: TextAlign.center, style: TextStyle(color: tema.secondaryTextColor)),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      color: tema.cardBgColor,
      child: Row(children: [
        IconButton(
          tooltip: context.tr('chat_new_proposal'),
          onPressed: () => _negociar(null),
          icon: Icon(Icons.request_quote_outlined, color: ThemeProvider.primaryColor),
        ),
        IconButton(
          tooltip: context.tr('chat_photo'),
          onPressed: _enviando ? null : _foto,
          icon: Icon(Icons.photo_camera_outlined, color: ThemeProvider.primaryColor),
        ),
        Expanded(
          child: TextField(
            controller: _texto,
            minLines: 1,
            maxLines: 4,
            maxLength: 1000,
            textCapitalization: TextCapitalization.sentences,
            style: TextStyle(color: tema.textColor),
            decoration: InputDecoration(
              counterText: '',
              hintText: context.tr('chat_write_message'),
              hintStyle: TextStyle(color: tema.secondaryTextColor),
              filled: true,
              fillColor: tema.scaffoldBgColor,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
            ),
          ),
        ),
        const SizedBox(width: 6),
        IconButton(
          onPressed: _enviando ? null : _enviar,
          icon: const Icon(Icons.send, color: ThemeProvider.primaryColor),
        ),
      ]),
    );
  }
}

/// Contraoferta del cliente: lo que está dispuesto a pagar, plazo y alcance.
class _HojaPropuesta extends StatefulWidget {
  final int chatId;
  final Map<String, dynamic>? base;
  const _HojaPropuesta({required this.chatId, this.base});

  @override
  State<_HojaPropuesta> createState() => _HojaPropuestaState();
}

class _HojaPropuestaState extends State<_HojaPropuesta> {
  late final _precio = TextEditingController(text: widget.base?['price']?.toString() ?? '');
  late final _dias = TextEditingController(text: widget.base?['days']?.toString() ?? '');
  late final _alcance = TextEditingController(text: widget.base?['scope'] ?? '');
  bool _enviando = false;

  Future<void> _enviar() async {
    final precio = int.tryParse(_precio.text.replaceAll(RegExp(r'\D'), ''));
    final dias = int.tryParse(_dias.text);
    if (precio == null || dias == null || _alcance.text.trim().length < 10) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(context.tr('chat_proposal_incomplete')),
        backgroundColor: AvisoColor.alerta,
      ));
      return;
    }
    setState(() => _enviando = true);
    try {
      await ChatApi.proponer(widget.chatId, precio: precio, dias: dias, alcance: _alcance.text.trim());
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message), backgroundColor: AvisoColor.error));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Provider.of<ThemeProvider>(context);
    InputDecoration deco(String k) => InputDecoration(
          labelText: context.tr(k),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 24, 24, MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(context.tr('chat_counteroffer'),
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: tema.textColor)),
        const SizedBox(height: 16),
        TextField(
          controller: _precio,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: deco('chat_how_much_pay'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _dias,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: deco('chat_days_label'),
        ),
        const SizedBox(height: 12),
        TextField(controller: _alcance, maxLines: 3, maxLength: 2000, decoration: deco('chat_scope_label')),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _enviando ? null : _enviar,
            style: ElevatedButton.styleFrom(
              backgroundColor: ThemeProvider.primaryColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
            ),
            child: Text(context.tr('chat_send_proposal'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ),
      ]),
    );
  }
}
