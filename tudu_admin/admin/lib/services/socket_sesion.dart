import 'package:socket_io_client/socket_io_client.dart' as io;

import 'auth_store.dart';

/// Handshake de Socket.io firmado con el token VIGENTE en cada conexión.
///
/// Antes el token se copiaba una sola vez al crear el socket. El de acceso
/// dura 30 minutos: las llamadas REST lo renovaban solas, pero toda
/// reconexión del socket (servidor reiniciado, red que va y vuelve, app que
/// vuelve del fondo) usaba el vencido y el servidor la rechazaba con
/// `unauthorized`. Ahí se perdía todo lo «en vivo» hasta reiniciar la app.
/// Con una función, socket_io_client la llama en cada intento.
void Function(void Function(Map) enviar) firmaSocket(
        [Map<String, dynamic> extra = const {}]) =>
    (enviar) => enviar({...extra, 'token': AuthStore.token});

/// Si el servidor rechaza el handshake por token vencido, lo renueva una vez
/// y vuelve a conectar (un rechazo del middleware no reintenta solo).
void renovarSiVence(io.Socket socket) {
  var renovando = false;
  socket.onConnectError((e) async {
    if (renovando || !'$e'.contains('unauthorized')) return;
    renovando = true;
    final renovado = await AuthStore.refresh();
    renovando = false;
    if (renovado) socket.connect();
  });
}
