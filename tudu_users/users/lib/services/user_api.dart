import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'payments_api.dart';

/// Perfil del usuario: datos personales, avatar y solicitudes de foto.
class PerfilService {
  /// [lite] omite `avatar_image`, que puede pesar varios megas en base64.
  /// Usarlo siempre que no se vaya a mostrar la foto.
  static Future<Map<String, dynamic>> obtener(String email, {bool lite = false}) async {
    final data = await Api.get('/users/profile/$email', query: lite ? {'lite': 'true'} : null);
    return Map<String, dynamic>.from(data as Map);
  }

  static Future<void> actualizarDatos(Map<String, dynamic> datos) =>
      Api.put('/users/profile/data', datos);

  /// `avatar_image: null` vuelve al avatar de color + icono.
  static Future<void> actualizarAvatar(Map<String, dynamic> datos) =>
      Api.put('/users/profile/avatar', datos);

  static Future<void> eliminarCuenta(String email) => Api.delete('/users/$email');
}

/// Solicitudes de cambio de foto, que revisa un administrador.
class SolicitudFotoService {
  static Future<void> crear(String email, String imagenBase64) =>
      Api.post('/api/user/photo-change-request', {
        'user_email': email,
        'new_avatar_image': imagenBase64,
      });

  static Future<Map<String, dynamic>?> pendiente(String email) async {
    final data = await Api.get('/api/user/photo-change-request/pending',
        query: {'user_email': email});
    final fila = (data is Map) ? data['data'] : null;
    return fila == null ? null : Map<String, dynamic>.from(fila as Map);
  }

  static Future<Map<String, dynamic>?> sinNotificar(String email) async {
    final data = await Api.get('/api/user/photo-change-request/unnotified',
        query: {'user_email': email});
    final fila = (data is Map) ? data['data'] : null;
    return fila == null ? null : Map<String, dynamic>.from(fila as Map);
  }

  static Future<void> marcarNotificada(int id) =>
      Api.put('/api/user/photo-change-request/mark-notified/$id');
}

/// Tarjetas de pago. El backend las guarda enmascaradas.
/// Tarjetas del usuario. Viven tokenizadas en MercadoPago (ver PagosApi);
/// aquí solo se adaptan al formato que ya usa la pantalla de tarjetas. La
/// predeterminada se recuerda en el celular: MercadoPago no tiene ese dato.
class TarjetaService {
  static const _clavePredeterminada = 'tarjeta_predeterminada';

  static Future<List<Map<String, dynamic>>> listar(String email) async {
    final tarjetas = await PagosApi.tarjetas();
    final prefs = await SharedPreferences.getInstance();
    final pred = prefs.getString(_clavePredeterminada);
    return [
      for (final (i, t) in tarjetas.indexed)
        {
          'id': t['id'],
          'card_number': '**** **** **** ${t['last_four']}',
          'card_holder': t['issuer'] ?? '',
          'expiry_date': t['expiration'],
          'card_type': t['brand'] == 'master' || t['brand'] == 'debmaster' ? 'mastercard' : (t['brand'] ?? 'visa'),
          'card_mode': t['type'] == 'debit_card' ? 'debit' : 'credit',
          'document_type': 'C.C',
          'document_number': '',
          'is_default': pred == null ? i == 0 : pred == t['id'],
          'created_at': '',
          'brand': t['brand'],
          'type': t['type'],
        },
    ];
  }

  static Future<void> eliminar(String id) => PagosApi.borrarTarjeta(id);

  static Future<void> marcarPredeterminada(String id) async =>
      (await SharedPreferences.getInstance()).setString(_clavePredeterminada, id);
}

class DireccionService {
  static Future<List<Map<String, dynamic>>> listar(String email) async {
    final data = await Api.get('/user-addresses', query: {'user_email': email});
    final filas = (data is Map) ? data['addresses'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }

  static Future<void> crear(Map<String, dynamic> direccion) =>
      Api.post('/user-addresses', direccion);

  static Future<void> actualizar(int id, Map<String, dynamic> direccion) =>
      Api.put('/user-addresses/$id', direccion);

  static Future<void> eliminar(int id) => Api.delete('/user-addresses/$id');

  static Future<List<Map<String, dynamic>>> departamentos() async {
    final data = await Api.get('/departments');
    final filas = (data is Map) ? data['departments'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }

  static Future<List<Map<String, dynamic>>> ciudades(int departmentId) async {
    final data = await Api.get('/cities', query: {'department_id': departmentId});
    final filas = (data is Map) ? data['cities'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }

  static Future<List<Map<String, dynamic>>> paises() async {
    final data = await Api.get('/countries');
    return List<Map<String, dynamic>>.from(data ?? []);
  }
}

/// Catálogo de servicios, publicación y seguimiento.
class ServicioService {
  static Future<List<Map<String, dynamic>>> catalogo() async {
    final data = await Api.get('/services');
    final filas = (data is Map) ? data['services'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }

  static Future<void> publicar(Map<String, dynamic> servicio) =>
      Api.post('/publish-service', servicio);

  static Future<List<Map<String, dynamic>>> misServicios(String email) async {
    final data = await Api.get('/services-in-search', query: {'user_email': email});
    final filas = (data is Map) ? data['services_in_search'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }

  static Future<void> eliminar(int id, String email) =>
      Api.delete('/services-in-search/$id', query: {'user_email': email});

  /// Los estados van en MAYÚSCULAS: 'EN ESPERA', 'EN PROCESO'.
  static Future<void> cambiarEstado(int id, String estado) =>
      Api.put('/services-in-search/$id/status', {'status': estado});

  static Future<List<Map<String, dynamic>>> buscar(String consulta) async {
    final data = await Api.get('/search-services', query: {'query': consulta});
    final filas = (data is Map) ? data['services'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }
}

/// Categorías — solo las que tienen al menos un servicio aprobado (una
/// categoría vacía no tiene nada que un usuario pueda contratar).
class CategoriaService {
  static Future<List<Map<String, dynamic>>> listar() async {
    final data = await Api.get('/categories');
    final filas = (data is Map) ? data['categories'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }

  /// Ofertas de aliados dentro de una categoría: un item por (aliado, servicio).
  /// Ofertas de aliados aprobados de una categoría o de un solo servicio.
  static Future<List<Map<String, dynamic>>> ofertas(
      {int? categoryId, int? serviceId, int? cityId}) async {
    final data = await Api.get('/category-offers', query: {
      if (cityId != null) 'city_id': '$cityId',
      if (categoryId != null) 'category_id': '$categoryId',
      if (serviceId != null) 'service_id': '$serviceId',
    });
    final filas = (data is Map) ? data['offers'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }
}

/// Historial de búsquedas (las últimas 10).
class HistorialService {
  /// El backend expone la columna `query` bajo el nombre `search_query`.
  static Future<List<Map<String, dynamic>>> listar(String email) async {
    final data = await Api.get('/search-history', query: {'user_email': email});
    final filas = (data is Map) ? data['search_history'] : data;
    return List<Map<String, dynamic>>.from(filas ?? []);
  }

  static Future<void> guardar(String email, String consulta) =>
      Api.post('/search-history', {'user_email': email, 'search_query': consulta});

  static Future<void> eliminar(int id) => Api.delete('/search-history/$id');
}


/// Verificación de identidad del cliente: cédula por las dos caras y selfie.
///
/// Mismo trámite que el del aliado y contra el mismo bucket privado. Las
/// imágenes viajan en base64 y el backend las sube a Storage: en la fila queda
/// la ruta, nunca la foto.
class KycUsuarioApi {
  static Future<void> enviar({
    required String email,
    required String cedulaFrente,
    required String cedulaReverso,
    required String selfie,
  }) =>
      Api.post('/user-kyc', {
        'email': email,
        'cedula_frente': cedulaFrente,
        'cedula_reverso': cedulaReverso,
        'selfie': selfie,
      });

  /// Estado actual: pending | submitted | approved | rejected, con el motivo
  /// escrito por el admin cuando fue rechazada.
  static Future<Map<String, dynamic>> estado(String email) async {
    final data = await Api.get('/user-kyc/status', query: {'email': email});
    final fila = (data is Map) ? data['data'] : null;
    return fila == null ? <String, dynamic>{} : Map<String, dynamic>.from(fila);
  }
}
