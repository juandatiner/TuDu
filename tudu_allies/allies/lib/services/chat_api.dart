import 'package:intl/intl.dart';

import 'api.dart';

/// Chat con aliados (users backend, `chat.js`).
///
/// El servidor ya filtra todo: el aliado ve solo lo que recibiría (sin
/// comisión) y nunca el correo del cliente. Rutas en el users backend (3000).
class ChatApi {
  /// Abre (o reabre) el chat con quien publicó una solicitud del tablón.
  static Future<int> abrirDesdeSolicitud(int solicitudId) async {
    final r = await Api.post('/chats', {'service_request_id': solicitudId});
    return (r['id'] as num).toInt();
  }

  /// Chat ligado a un trabajo propio (donde se aceptó la propuesta).
  static Future<({int id, String nombre, String? avatar})> delServicio(int servicioId) async {
    final r = await Api.get('/services-in-search/$servicioId/chat');
    return (id: (r['id'] as num).toInt(), nombre: '${r['name'] ?? ''}', avatar: r['avatar_url'] as String?);
  }

  static Future<List<Map<String, dynamic>>> lista() async {
    final r = await Api.get('/chats');
    return List<Map<String, dynamic>>.from(r['chats'] ?? []);
  }

  /// `paused` = hay una propuesta sin responder: el chat no acepta texto.
  static Future<({List<Map<String, dynamic>> mensajes, bool pausado})> mensajes(int chatId) async {
    final r = await Api.get('/chats/$chatId/messages');
    return (
      mensajes: List<Map<String, dynamic>>.from(r['messages'] ?? []),
      pausado: r['paused'] == true,
    );
  }

  /// La foto se revisa en el servidor (texto y QR) antes de enviarse.
  static Future<void> enviarFoto(int chatId, String base64) =>
      Api.post('/chats/$chatId/images', {'image': base64});

  static Future<void> enviar(int chatId, String texto) =>
      Api.post('/chats/$chatId/messages', {'body': texto});

  /// Propuesta del aliado: `precio` es lo que quiere recibir.
  static Future<void> proponer(int chatId, {required int precio, required int dias, required String alcance}) =>
      Api.post('/chats/$chatId/proposals', {'price': precio, 'days': dias, 'scope': alcance});

  static Future<Map<String, dynamic>> responder(int chatId, int propuestaId, {required bool aceptar}) async {
    final r = await Api.post('/chats/$chatId/proposals/$propuestaId/respond',
        {'action': aceptar ? 'accept' : 'reject'});
    return Map<String, dynamic>.from(r);
  }
}

/// "$ 2.800.000": separador de miles colombiano, sin decimales.
String formatoPesos(num valor) =>
    '\$ ${NumberFormat.decimalPattern('es_CO').format(valor.round())}';
