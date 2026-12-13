import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api.dart';

/// Pagos con MercadoPago.
///
/// Los datos de la tarjeta (número, CVV, vencimiento) van de este celular a
/// MercadoPago directo, con la public key; nuestro backend solo recibe el
/// token de un solo uso. Así tudu nunca toca el número de una tarjeta.
class PagosApi {
  static const _mp = 'https://api.mercadopago.com';
  static String? _publicKey;

  static Future<String> _clavePublica() async {
    if (_publicKey != null) return _publicKey!;
    final r = await Api.get('/payments/config');
    return _publicKey = r['public_key'] as String;
  }

  /// Crea el token en MercadoPago. Para una tarjeta nueva van todos los
  /// datos; para una guardada, `cardId` + CVV.
  static Future<String> _token(Map<String, dynamic> cuerpo) async {
    final pk = await _clavePublica();
    final r = await http
        .post(Uri.parse('$_mp/v1/card_tokens?public_key=$pk'),
            headers: const {'Content-Type': 'application/json'}, body: jsonEncode(cuerpo))
        .timeout(const Duration(seconds: 20));
    final datos = jsonDecode(r.body);
    if (r.statusCode >= 300 || datos['id'] == null) {
      throw ApiException(r.statusCode, 'Revisa los datos de la tarjeta', code: 'CARD_TOKEN_FAILED');
    }
    return datos['id'] as String;
  }

  /// Guarda una tarjeta nueva (tokenizada) en la cuenta MercadoPago del usuario.
  static Future<Map<String, dynamic>> guardarTarjeta({
    required String numero,
    required String vencimiento, // MM/AA
    required String cvv,
    required String titular,
    required String tipoDocumento, // CC, CE, NIT, PAS
    required String documento,
  }) async {
    final partes = vencimiento.split('/');
    final token = await _token({
      'card_number': numero.replaceAll(RegExp(r'\D'), ''),
      'expiration_month': int.parse(partes[0]),
      'expiration_year': 2000 + int.parse(partes[1]),
      'security_code': cvv,
      'cardholder': {
        'name': titular,
        'identification': {'type': tipoDocumento, 'number': documento},
      },
    });
    final r = await Api.post('/payments/cards', {'token': token});
    return Map<String, dynamic>.from(r['card']);
  }

  static Future<List<Map<String, dynamic>>> tarjetas() async {
    final r = await Api.get('/payments/cards');
    return List<Map<String, dynamic>>.from(r['cards'] ?? []);
  }

  static Future<void> borrarTarjeta(String id) => Api.delete('/payments/cards/$id');

  /// Lo que se le muestra al cliente antes de pagar.
  static Future<Map<String, dynamic>> resumen(int servicioId) async =>
      Map<String, dynamic>.from(await Api.get('/services-in-search/$servicioId/checkout'));

  /// Paga con una tarjeta guardada. `status`: approved | pending | rejected.
  static Future<Map<String, dynamic>> pagar({
    required int servicioId,
    required Map<String, dynamic> tarjeta,
    required String cvv,
    int cuotas = 1,
    String? cupon,
  }) async {
    final token = await _token({'card_id': tarjeta['id'], 'security_code': cvv});
    final r = await Api.post('/services-in-search/$servicioId/pay', {
      'token': token,
      'payment_method_id': tarjeta['brand'],
      'payment_type': tarjeta['type'],
      'installments': cuotas,
      if (cupon != null) 'coupon_code': cupon,
    });
    return Map<String, dynamic>.from(r);
  }

  /// Valida un cupón para este servicio: { code, discount }.
  /// Dónde se hace el servicio: una dirección guardada del cliente o virtual.
  /// Se fija antes de pagar; después ya no se puede cambiar.
  static Future<void> fijarDireccion(int servicioId, {int? direccionId, bool virtual = false}) =>
      Api.put('/services-in-search/$servicioId/address',
          virtual ? {'virtual': true} : {'address_id': direccionId});

  static Future<Map<String, dynamic>> probarCupon(int servicioId, String codigo) async =>
      Map<String, dynamic>.from(await Api.get('/services-in-search/$servicioId/coupon', query: {'code': codigo}));

  static Future<List<Map<String, dynamic>>> bancosPse() async {
    final r = await Api.get('/payments/pse-banks');
    return List<Map<String, dynamic>>.from(r['banks'] ?? []);
  }

  /// PSE o Efecty. Devuelve `redirect_url` (banco) o `ticket_url` +
  /// `reference` (efectivo). El pago se confirma después, por webhook.
  static Future<Map<String, dynamic>> pagarSinTarjeta({
    required int servicioId,
    required String metodo, // pse | efecty
    required String tipoDocumento,
    required String documento,
    String? bancoId,
    String tipoPersona = 'individual',
    String? cupon,
  }) async =>
      Map<String, dynamic>.from(await Api.post('/services-in-search/$servicioId/pay-offline', {
        'method': metodo,
        'id_type': tipoDocumento,
        'id_number': documento,
        if (bancoId != null) 'bank_id': bancoId,
        'entity_type': tipoPersona,
        if (cupon != null) 'coupon_code': cupon,
      }));

  static Future<Map<String, dynamic>> cancelar(int servicioId, String motivo) async =>
      Map<String, dynamic>.from(await Api.post('/services-in-search/$servicioId/cancel', {'reason': motivo}));

  static Future<void> liberar(int servicioId) => Api.post('/services-in-search/$servicioId/release');

  static Future<void> disputar(int servicioId, String motivo) =>
      Api.post('/services-in-search/$servicioId/dispute', {'reason': motivo});
}
