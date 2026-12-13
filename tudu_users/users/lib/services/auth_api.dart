import 'package:google_sign_in/google_sign_in.dart';

import 'api.dart';
import 'auth_store.dart';

/// Flujo de acceso: envío y verificación del código, y alta del usuario.
class AuthApi {
  /// Pide el código por correo. Devuelve true si el backend lo simuló
  /// (`DEV_MODE`): en ese caso no llega ningún correo y vale el código maestro,
  /// así que la pantalla siguiente lo rellena sola.
  static Future<bool> enviarCodigo(String email) async {
    final data = await Api.post('/send-otp', {'email': email});
    return data is Map && data['dev_mode'] == true;
  }

  /// Verifica el código y guarda la sesión (token de acceso + refresco).
  static Future<void> verificarCodigo({
    required String email,
    required String codigo,
    String? deviceId,
  }) async {
    final data = await Api.post('/verify-otp', {
      'email': email,
      'otp': codigo,
      'device_id': deviceId,
    });

    if (data is Map<String, dynamic>) {
      await AuthStore.saveSession(data);
    }
  }

  /// IDs de OAuth de Google (Google Cloud Console), por --dart-define. Sin
  /// ellos el botón de Google avisa que no está disponible.
  static const _googleIos = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');
  static const _googleWeb = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
  static bool get googleDisponible => _googleWeb.isNotEmpty;
  static bool _googleListo = false;

  /// Login con Google: id_token al backend, que lo valida con Supabase Auth.
  /// Devuelve el correo de la cuenta, o null si el usuario canceló.
  /// Entra con Google. Devuelve el correo y si ya tenía cuenta TuDu con él
  /// (en ese caso Google queda vinculado a esa cuenta y no se piden datos).
  static Future<({String email, bool yaTeniaCuenta})?> entrarConGoogle({String? deviceId}) async {
    final g = GoogleSignIn.instance;
    if (!_googleListo) {
      await g.initialize(clientId: _googleIos.isEmpty ? null : _googleIos, serverClientId: _googleWeb);
      _googleListo = true;
    }
    final GoogleSignInAccount cuenta;
    try {
      cuenta = await g.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
    final idToken = cuenta.authentication.idToken;
    if (idToken == null) throw ApiException(401, 'Google no devolvió la identidad');
    final data = await Api.post('/auth/social', {'provider': 'google', 'id_token': idToken, 'device_id': deviceId});
    if (data is! Map<String, dynamic>) return null;
    await AuthStore.saveSession(data);
    final email = data['email'] as String?;
    if (email == null) return null;
    return (email: email, yaTeniaCuenta: data['user_exists'] == true);
  }

  /// True si el correo ya tiene cuenta creada.
  static Future<bool> existeUsuario(String email) async {
    final data = await Api.post('/check-user', {'email': email});
    return (data is Map) && data['exists'] == true;
  }

  static Future<void> registrarUsuario({
    required String email,
    required String nombre,
    required String apellido,
    required String fechaNacimiento,
  }) =>
      Api.post('/register-user', {
        'email': email,
        'nombre': nombre,
        'apellido': apellido,
        'fecha_nacimiento': fechaNacimiento,
      });
}
