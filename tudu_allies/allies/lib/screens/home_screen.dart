
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/material.dart';
import 'package:allies/widgets/avisos.dart';

import '../l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import '../services/socket_sesion.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../services/session_service.dart';
import '../services/ally_api.dart';
import '../services/chat_api.dart';
import 'chat_screen.dart';
import 'support_screen.dart';
import '../widgets/estilo_tudu.dart';
import '../widgets/eliminar_cuenta.dart';
import '../widgets/direccion_servicio.dart';
import '../widgets/inicio_aliado.dart';
import 'wallet_screen.dart';
import 'ratings_screen.dart';
import 'work_zone_screen.dart';
import '../services/ally_routing.dart';
import '../services/api.dart';
import '../config.dart';
import 'login_screen.dart';
import 'ally_business_profile_screen.dart';
import 'ally_personal_data_screen.dart';
import 'service_fix_screen.dart';
import 'service_setup_screen.dart';

class AllyHomeScreen extends StatefulWidget {
  final String allyEmail;

  /// Estado de KYC del aliado ('approved' salvo que venga de un onboarding
  /// recién terminado o de un refresco con KYC aún pendiente). Mientras no
  /// sea 'approved' puede navegar y ver todo, pero no tomar solicitudes ni
  /// aparecer visible para los usuarios (eso ya lo filtra el backend).
  final String kycStatus;

  const AllyHomeScreen({
    super.key,
    required this.allyEmail,
    this.kycStatus = 'approved',
  });

  @override
  State<AllyHomeScreen> createState() => _AllyHomeScreenState();
}

/// Azul del velo de fondo del aliado. El verde es la marca compartida con la
/// app de usuarios; este tono distingue de un vistazo en cuál de las dos estás.
/// Identidad TuDu: verde en todo, también en aliados.
const Color kVerdeTudu = Color(0xFF78BF32);

/// Azul de aliados: SOLO la barra inferior y la palabra "Aliados".
const Color kAzulAliado = Color(0xFF2C7BE5);

class _AllyHomeScreenState extends State<AllyHomeScreen> {
  static const Color _bgColor = Color(0xFFF4F2F2);

  int _selectedIndex = 0;
  late io.Socket _socket;

  /// Socket contra el backend de USERS (3000). Las solicitudes de cambio de
  /// foto viven allí, y también el evento que avisa cuando el admin decide.
  io.Socket? _socketFotos;

  /// Foto aprobada que llega por socket. La pestaña de perfil la escucha para
  /// pintarla sin que el aliado tenga que recargar.
  final ValueNotifier<String?> _avatarEnVivo = ValueNotifier<String?>(null);

  /// Sube cada vez que el tablón de solicitudes cambia en el servidor (una
  /// publicada, borrada o tomada por otro aliado): la pestaña Inicio recarga.
  final ValueNotifier<int> _cambiosTablon = ValueNotifier<int>(0);

  /// Sube con cada aviso del chat (mensaje, propuesta, chat nuevo): la lista
  /// y el chat abierto recargan por la API.
  final ValueNotifier<int> _cambiosChat = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _connectSocket();
    _conectarSocketFotos();
  }

  void _connectSocket() {
    final sessionService = Provider.of<SessionService>(context, listen: false);

    _socket = io.io(
      Config.baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          // `token` es obligatorio: el backend hace `io.use(authenticateSocket)`
          // y rechaza el handshake sin él. Antes solo se mandaba el correo, así
          // que la conexión venía fallando en silencio con `unauthorized`.
          .setAuthFn(firmaSocket({
            'device': sessionService.deviceInfo ?? '{}',
            'device_id': sessionService.deviceId,
          }))
          // Conexión nueva siempre: socket_io_client reutiliza la de la misma
          // URL, y tras cerrar sesión y entrar con otra cuenta seguía
          // autenticada con el token de la anterior.
          .enableForceNew()
          .enableAutoConnect()
          .build(),
    );

    _socket.onConnect((_) {
      debugPrint('Conectado al servidor de sockets como Aliado');
    });

    _socket.onConnectError((e) {
      debugPrint('Socket de aliados rechazado: $e');
    });
    renovarSiVence(_socket);

    // El admin aprobó o rechazó la cédula: el backend avisa por socket. Antes
    // nadie escuchaba este evento y el aliado seguía viendo «Estamos
    // verificando tu cuenta» hasta cerrar y abrir la app. Se recalcula el
    // destino: un rechazo lleva a corregir documentos con el motivo, una
    // aprobación deja el Home sin el aviso.
    _socket.on('kycUpdated', (_) => _alCambiarKyc());
    _socket.on('serviceRequestsChanged', (_) => _cambiosTablon.value++);

    _socket.onDisconnect((_) {
      debugPrint('Desconectado del servidor de sockets');
    });
  }

  /// Escucha la decisión del admin sobre la foto de perfil.
  ///
  /// El evento lo emite el backend de users a todos los conectados, así que hay
  /// que filtrar: solo interesa el de este aliado (`owner_role: 'ally'` y su
  /// propio correo).
  Future<void> _alCambiarKyc() async {
    final destino = await AllyRouting.resolveDestination(widget.allyEmail);
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => destino),
      (_) => false,
    );
  }

  void _conectarSocketFotos() {
    final sessionService = Provider.of<SessionService>(context, listen: false);

    _socketFotos = io.io(
      Config.usersBaseUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuthFn(firmaSocket({
            'device': sessionService.deviceInfo ?? '{}',
            'device_id': sessionService.deviceId,
          }))
          .enableForceNew()
          .enableAutoConnect()
          .build(),
    );

    _socketFotos!.onConnectError((e) {
      debugPrint('Socket de fotos rechazado: $e');
    });
    renovarSiVence(_socketFotos!);

    // Las solicitudes se publican en el backend de users: el aviso llega por
    // esta conexión.
    _socketFotos!.on('serviceRequestsChanged', (_) => _cambiosTablon.value++);
    _socketFotos!.on('chatMessage', (_) => _cambiosChat.value++);
    _socketFotos!.on('chatsChanged', (_) => _cambiosChat.value++);
    // El cliente pagó, liberó o canceló: se recargan los trabajos y se avisa.
    _socketFotos!.on('serviceUpdated', (data) {
      _cambiosTablon.value++;
      if (!mounted || data is! Map) return;
      final clave = switch (data['status']) {
        'EN PROCESO' => 'notif_paid',
        'FINALIZADO' => 'notif_released',
        'CANCELADO' => 'notif_cancelled',
        'EN DISPUTA' => 'notif_dispute',
        _ => null,
      };
      if (clave != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr(clave)), backgroundColor: kVerdeTudu, behavior: SnackBarBehavior.floating),
        );
      }
    });

    _socketFotos!.on('photoRequestUpdated', (data) {
      if (data is! Map) return;
      if (data['owner_role'] != 'ally') return;
      if ('${data['user_email']}'.toLowerCase() !=
          widget.allyEmail.toLowerCase()) {
        return;
      }

      if (data['status'] == 'approved') {
        // El backend manda `new_avatar_image` a propósito en este evento; sin
        // ese campo habría que volver a pedir el perfil entero.
        _avatarEnVivo.value = data['new_avatar_image'] as String?;
      } else {
        // Rechazada: no hay foto nueva, pero el aviso de "en revisión" tiene
        // que desaparecer igual. La cadena vacía significa "ya se decidió".
        _avatarEnVivo.value = '';
      }
    });
  }

  @override
  void dispose() {
    _socket.dispose();
    _socketFotos?.dispose();
    _avatarEnVivo.dispose();
    _cambiosTablon.dispose();
    _cambiosChat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgColor,
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          SafeArea(
            bottom: false,
            child: _InicioTab(
                allyEmail: widget.allyEmail,
                kycStatus: widget.kycStatus,
                cambios: _cambiosTablon,
                cambiosChat: _cambiosChat),
          ),
          // Mensajes y Mis servicios llevan su barra superior, como en la app
          // de usuarios.
          _MensajesTab(cambios: _cambiosChat, irAInicio: () => setState(() => _selectedIndex = 0)),
          _MisServiciosTab(allyEmail: widget.allyEmail, cambiosChat: _cambiosChat),
          // Sin SafeArea acá: el degradado tiene que llegar hasta el borde de
          // arriba, y el propio tab lo aplica por dentro sobre su contenido.
          _PerfilTab(
            allyEmail: widget.allyEmail,
            kycStatus: widget.kycStatus,
            avatarEnVivo: _avatarEnVivo,
          ),
        ],
      ),
      bottomNavigationBar: _buildBottomNavBar(),
    );
  }

  /// Misma barra que la app de usuarios: `BottomNavigationBar` estándar de
  /// Material, no una fila propia. La versión anterior era un `Row` a mano que
  /// se veía distinta (otro espaciado, otro color activo) y había que mantener
  /// aparte.
  Widget _buildBottomNavBar() {
    // `removeBottom` saca el hueco reservado para el indicador de inicio, que
    // dejaba una franja vacía grande bajo los íconos. Mismo tratamiento que en
    // la app de usuarios.
    return MediaQuery(
      // Franja mínima abajo: sin nada, las etiquetas se cortaban contra el
      // borde; con la del sistema completa quedaba un hueco enorme.
      data: MediaQuery.of(context).copyWith(
        padding: MediaQuery.of(context).padding.copyWith(bottom: 6),
      ),
      child: BottomNavigationBar(
        items: [
          BottomNavigationBarItem(icon: const Icon(Icons.home), label: context.tr('home')),
          BottomNavigationBarItem(icon: const Icon(Icons.message), label: context.tr('messages')),
          BottomNavigationBarItem(icon: const Icon(Icons.work), label: context.tr('my_services')),
          BottomNavigationBarItem(icon: const Icon(Icons.person), label: context.tr('profile')),
        ],
        currentIndex: _selectedIndex,
        // Azul: el único acento propio de la app de aliados.
        selectedItemColor: kAzulAliado,
        unselectedItemColor: Colors.grey,
        onTap: (i) => setState(() => _selectedIndex = i),
        type: BottomNavigationBarType.fixed,
        backgroundColor: Colors.white,
        elevation: 10,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tab: Inicio
// ─────────────────────────────────────────────────────────────────────────────
class _InicioTab extends StatefulWidget {
  final String allyEmail;
  final String kycStatus;
  final ValueListenable<int> cambios;
  final ValueListenable<int> cambiosChat;

  const _InicioTab(
      {required this.allyEmail,
      required this.kycStatus,
      required this.cambios,
      required this.cambiosChat});

  @override
  State<_InicioTab> createState() => _InicioTabState();
}

class _InicioTabState extends State<_InicioTab> {
  static const Color _brandColor = Color(0xFF78BF32);

  List<Map<String, dynamic>> _solicitudes = [];
  List<Map<String, dynamic>> _trabajos = [];
  bool _cargando = true;
  // Ganancias y reputación (GET /ally-summary, backend de users).
  num _gananciasMes = 0;
  num _porRecibir = 0;
  double? _calificacion;
  int _resenas = 0;

  // Datos para "tu perfil está al X%".
  Map<String, dynamic> _ally = const {};
  int _serviciosAprobados = 0;
  bool _perfilCargado = false;

  FiltroSolicitudes _filtro = FiltroSolicitudes.todas;
  OrdenSolicitudes _orden = OrdenSolicitudes.recientes;

  int? _aceptando;
  int? _terminando;

  /// Neto de los trabajos pagados que aún no se cierran: dinero que viene.
  num get _enCamino => _trabajos
      .where((t) => const ['EN PROCESO', 'TERMINADO', 'EN DISPUTA'].contains(t['status']))
      .fold<num>(0, (a, t) => a + montoDe(t['price_net'] ?? t['budget']));

  List<Map<String, dynamic>> get _solicitudesVisibles {
    var l = _solicitudes.where((s) => switch (_filtro) {
          FiltroSolicitudes.todas => true,
          FiltroSolicitudes.miCiudad => s['in_my_city'] == true,
          FiltroSolicitudes.nuevas => esNueva(s['created_at']),
        }).toList();
    if (_orden == OrdenSolicitudes.presupuesto) {
      l.sort((a, b) => montoDe(b['budget']).compareTo(montoDe(a['budget'])));
    }
    return l;
  }

  /// Trabajos que el aliado tomó y siguen abiertos.
  List<Map<String, dynamic>> get _enCurso =>
      _trabajos
          .where((t) => const ['PENDIENTE DE PAGO', 'EN PROCESO', 'EN DISPUTA'].contains(t['status']))
          .toList();

  /// Sin zona de trabajo el aliado no aparece en las búsquedas por ciudad.
  bool _sinZona = false;

  Future<void> _verGanancias() async {
    try {
      final r = await Api.get('/ally-summary');
      if (!mounted || r is! Map) return;
      final e = r['earnings'] is Map ? r['earnings'] as Map : const {};
      setState(() {
        _gananciasMes = (e['month'] ?? 0) as num;
        _porRecibir = (e['pending'] ?? 0) as num;
        _calificacion = (r['rating'] as num?)?.toDouble();
        _resenas = ((r['reviews_count'] ?? 0) as num).toInt();
      });
    } catch (_) {}
  }

  Future<void> _verPerfil() async {
    try {
      final res = await Future.wait([
        AliadoApi.estado(widget.allyEmail),
        ServicioApi.misPerfiles(widget.allyEmail),
      ]);
      if (!mounted) return;
      final estado = res[0] as Map<String, dynamic>;
      final perfiles = res[1] as List<Map<String, dynamic>>;
      setState(() {
        _ally = estado['ally'] is Map ? Map<String, dynamic>.from(estado['ally']) : const {};
        _serviciosAprobados = perfiles.where((p) => (p['service'] as Map?)?['review_status'] == 'approved').length;
        _perfilCargado = true;
      });
    } catch (_) {}
  }

  List<PasoPerfil> get _pasosPerfil => [
        PasoPerfil(
          titulo: context.tr('step_identity'),
          icono: Icons.verified_user_outlined,
          hecho: _aprobado,
        ),
        PasoPerfil(
          titulo: context.tr('step_photo'),
          icono: Icons.photo_camera_outlined,
          hecho: (_ally['avatar_image'] ?? '').toString().isNotEmpty,
          onTap: () => _ir(AllyPersonalDataScreen(email: widget.allyEmail)),
        ),
        PasoPerfil(
          titulo: context.tr('step_business'),
          icono: Icons.storefront_outlined,
          hecho: (_ally['nombre_comercial'] ?? '').toString().isNotEmpty &&
              (_ally['frase_presentacion'] ?? '').toString().isNotEmpty,
          onTap: () => _ir(AllyBusinessProfileScreen(email: widget.allyEmail)),
        ),
        PasoPerfil(
          titulo: context.tr('step_zone'),
          icono: Icons.place_outlined,
          hecho: !_sinZona,
          onTap: () => _ir(const WorkZoneScreen()),
        ),
        PasoPerfil(
          titulo: context.tr('step_service_ok'),
          icono: Icons.handyman_outlined,
          hecho: _serviciosAprobados > 0,
          onTap: () => _ir(ServiceSetupScreen(email: widget.allyEmail, esOpcional: true)),
        ),
      ];

  Future<void> _ir(Widget pantalla) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => pantalla));
    if (!mounted) return;
    _verPerfil();
    _verZona();
  }

  Future<void> _verZona() async {
    try {
      final z = await Api.get('/ally-location');
      if (mounted) setState(() => _sinZona = z is Map && z['city_id'] == null);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _cargar();
    _verZona();
    _verGanancias();
    _verPerfil();
    widget.cambios.addListener(_recargarEnSilencio);
  }

  @override
  void dispose() {
    widget.cambios.removeListener(_recargarEnSilencio);
    super.dispose();
  }

  /// Recarga sin el indicador de carga: que la lista no parpadee cuando llega
  /// un aviso mientras el aliado la está mirando.
  Future<void> _recargarEnSilencio() => _cargar(silencioso: true);

  Future<void> _cargar({bool silencioso = false}) async {
    if (!silencioso) setState(() => _cargando = true);
    try {
      final resultados = await Future.wait([
        ServicioApi.disponibles(),
        ServicioApi.misServicios(widget.allyEmail),
      ]);
      if (!mounted) return;
      setState(() {
        _solicitudes = resultados[0];
        _trabajos = resultados[1];
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargando = false);
    }
  }

  bool get _aprobado => widget.kycStatus == 'approved';

  /// Ya no se "toma" la solicitud de una: se abre el chat con el cliente y
  /// ahí va la propuesta. Queda asignada cuando el cliente la acepta.
  Future<void> _proponer(Map<String, dynamic> solicitud) async {
    setState(() => _aceptando = solicitud['id']);
    try {
      final id = await ChatApi.abrirDesdeSolicitud((solicitud['id'] as num).toInt());
      if (!mounted) return;
      setState(() => _aceptando = null);
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            chatId: id,
            nombre: '${solicitud['title'] ?? ''}',
            cambios: widget.cambiosChat,
          ),
        ),
      );
      _cargar(silencioso: true);
    } catch (e) {
      if (!mounted) return;
      final mensaje = e is ApiException ? e.message : 'No se pudo abrir el chat';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(mensaje), backgroundColor: AvisoColor.error),
      );
      setState(() => _aceptando = null);
      _cargar(silencioso: true);
    }
  }

  /// Entrega: nota corta y fotos del resultado (mockup "Resultados del
  /// servicio"). El cliente las ve antes de liberar el pago.
  Future<void> _terminar(Map<String, dynamic> trabajo) async {
    final nota = TextEditingController();
    final fotos = <String>[];
    final confirmado = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ctx.tr('confirm_done_title'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            TextField(
              controller: nota,
              maxLines: 2,
              decoration: InputDecoration(
                hintText: ctx.tr('delivery_note_hint'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var i = 0; i < fotos.length; i++)
                Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(base64Decode(fotos[i]), width: 70, height: 70, fit: BoxFit.cover),
                  ),
                  Positioned(
                    right: 0,
                    child: GestureDetector(
                      onTap: () => set(() => fotos.removeAt(i)),
                      child: const CircleAvatar(radius: 10, backgroundColor: Colors.black54, child: Icon(Icons.close, size: 14, color: Colors.white)),
                    ),
                  ),
                ]),
              if (fotos.length < 6)
                InkWell(
                  onTap: () async {
                    final elegidas = await ImagePicker().pickMultiImage(maxWidth: 1600, imageQuality: 75, limit: 6 - fotos.length);
                    for (final f in elegidas.take(6 - fotos.length)) {
                      fotos.add(base64Encode(await f.readAsBytes()));
                    }
                    set(() {});
                  },
                  child: Container(
                    width: 70,
                    height: 70,
                    decoration: BoxDecoration(border: Border.all(color: _brandColor), borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.add_a_photo_outlined, color: _brandColor),
                  ),
                ),
            ]),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _brandColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                child: Text(ctx.tr('deliver_job')),
              ),
            ),
          ]),
        ),
      ),
    );
    if (confirmado != true || !mounted) return;

    setState(() => _terminando = trabajo['id']);
    try {
      await ServicioApi.entregar(trabajo['id'], nota.text.trim(), fotos);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('job_done')), backgroundColor: AvisoColor.exito),
      );
      await _cargar(silencioso: true);
    } catch (e) {
      if (!mounted) return;
      final mensaje = e is ApiException ? e.message : context.tr('connection_error');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(mensaje), backgroundColor: AvisoColor.error),
      );
    } finally {
      if (mounted) setState(() => _terminando = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([_cargar(), _verGanancias(), _verPerfil(), _verZona()]);
      },
      child: SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Marca arriba: TuDu en verde con el sello azul ALIADOS, para que
          // quede claro en qué app se está.
          Row(children: [
            const Text('TuDu',
                style: TextStyle(fontFamily: 'TitanOne', fontSize: 30, color: TuDu.verde, height: 1)),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(color: kAzulAliado, borderRadius: BorderRadius.circular(20)),
              child: Text(context.tr('allies').toUpperCase(),
                  style: const TextStyle(
                      fontFamily: 'TitanOne', fontSize: 12, color: Colors.white, letterSpacing: 1.5)),
            ),
          ]),
          const SizedBox(height: 18),
          Text(_saludo(context),
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: TuDu.texto)),
          const SizedBox(height: 4),
          Text(context.tr('home_subtitle'),
              style: const TextStyle(fontSize: 15, color: TuDu.textoSecundario)),
          const SizedBox(height: 20),

          TarjetaGanancias(
            mes: _gananciasMes,
            porRecibir: _porRecibir,
            enCamino: _enCamino,
            calificacion: _calificacion,
            resenas: _resenas,
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const WalletScreen()));
              _verGanancias();
            },
          ),
          const SizedBox(height: 20),

          if (!_aprobado) ...[
            _AvisoRevision(),
            const SizedBox(height: 16),
          ],

          if (_perfilCargado) TarjetaPerfilCompleto(pasos: _pasosPerfil),

          // Trabajos tomados y abiertos, con su plazo de entrega.
          if (_enCurso.isNotEmpty) ...[
            const SizedBox(height: 8),
            TituloSeccion(context.tr('my_jobs'), emoji: '🛠️'),
            // Solo se entrega lo pagado: mientras el cliente paga o soporte
            // revisa una disputa, el botón queda bloqueado con el motivo.
            ..._enCurso.map((t) => _SolicitudCard(
                  solicitud: t,
                  esTrabajo: true,
                  cargando: _terminando == t['id'],
                  bloqueado: t['status'] != 'EN PROCESO',
                  textoBoton: context.tr(switch (t['status']) {
                    'PENDIENTE DE PAGO' => 'waiting_payment',
                    'EN DISPUTA' => 'job_in_dispute',
                    _ => 'mark_done',
                  }),
                  onAceptar: () => _terminar(t),
                )),
          ],

          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TituloSeccion(context.tr('available_requests'), emoji: '📋')),
            if (_solicitudes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('${_solicitudesVisibles.length}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: TuDu.verde)),
              ),
          ]),
          if (_solicitudes.isNotEmpty) ...[
            FiltrosTablon(
              filtro: _filtro,
              orden: _orden,
              onFiltro: (f) => setState(() => _filtro = f),
              onOrden: (o) => setState(() => _orden = o),
            ),
            const SizedBox(height: 14),
          ],
          if (_cargando)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: CircularProgressIndicator(color: _brandColor),
              ),
            )
          else if (_solicitudesVisibles.isEmpty)
            TarjetaTuDu(
              child: EstadoVacio(
                icono: Icons.assignment_outlined,
                titulo: context.tr(_solicitudes.isEmpty ? 'no_requests_title' : 'no_requests_filter_title'),
                cuerpo: context.tr(_solicitudes.isEmpty ? 'no_requests' : 'no_requests_filter'),
              ),
            )
          else
            ..._solicitudesVisibles.map((s) => _SolicitudCard(
                  solicitud: s,
                  cargando: _aceptando == s['id'],
                  bloqueado: !_aprobado,
                  onAceptar: () => _proponer(s),
                  onVer: () => mostrarDetalleSolicitud(context,
                      s: s, puedeProponer: _aprobado, onProponer: () => _proponer(s)),
                  textoBoton: context.tr('chat_new_proposal'),
                )),
        ],
      ),
      ),
      ),
    );
  }

  /// "¡Buenos días, Juan!" según la hora, con el nombre del aliado si ya cargó.
  String _saludo(BuildContext context) {
    final h = DateTime.now().hour;
    final base = context.tr(h < 12 ? 'good_morning' : (h < 19 ? 'good_afternoon' : 'good_evening'));
    final nombre = (_ally['nombre'] ?? '').toString().trim().split(' ').first;
    return nombre.isEmpty ? '$base 👋' : '$base, $nombre 👋';
  }
}

/// Único aviso de revisión de cuenta en toda la app.
///
/// Antes se repetía en el Home y en el Perfil, y el aliado leía lo mismo dos
/// veces. Se queda en el Home, que es donde importa: es la pantalla donde ve
/// las solicitudes que todavía no puede tomar.
class _AvisoRevision extends StatelessWidget {
  static const Color _naranja = Color(0xFFF5A623);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF9F0),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _naranja.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: _naranja.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.verified_user_outlined,
                color: _naranja, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('review_banner_title'),
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                      height: 1.3),
                ),
                const SizedBox(height: 6),
                Text(
                  context.tr('review_banner_body'),
                  style: TextStyle(
                      fontSize: 13,
                      color: Colors.black.withValues(alpha: 0.6),
                      height: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SolicitudCard extends StatelessWidget {
  final Map<String, dynamic> solicitud;
  final bool cargando;
  final bool bloqueado;
  final VoidCallback onAceptar;

  /// Texto del botón cuando la tarjeta es un trabajo propio, no una solicitud
  /// por aceptar.
  final String? textoBoton;

  /// Trabajo propio (pagado o por pagar) en vez de solicitud del tablón.
  final bool esTrabajo;

  /// Abre el detalle completo de la solicitud.
  final VoidCallback? onVer;

  const _SolicitudCard({
    required this.solicitud,
    required this.cargando,
    this.bloqueado = false,
    required this.onAceptar,
    this.textoBoton,
    this.esTrabajo = false,
    this.onVer,
  });

  /// Estado del trabajo propio, con los colores sobrios del chip de usuarios.
  (String, Color, IconData)? _estado(BuildContext context) {
    if (!esTrabajo || solicitud['status'] == null) return null;
    return switch (solicitud['status']) {
      'PENDIENTE DE PAGO' => (context.tr('status_waiting_payment'), const Color(0xFF2563EB), Icons.payments_outlined),
      'EN PROCESO' => (context.tr('status_in_progress'), const Color(0xFFB45309), Icons.autorenew_rounded),
      'EN DISPUTA' => (context.tr('status_dispute'), const Color(0xFF7C3AED), Icons.gavel_rounded),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final estado = _estado(context);
    final plazo = esTrabajo ? plazoEntrega(context, solicitud) : null;
    final ciudad = (solicitud['city_name'] ?? '').toString();
    return GestureDetector(
      onTap: onVer,
      child: TarjetaTuDu(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Contexto rápido: dónde, hace cuánto, si es nueva o el plazo.
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (!esTrabajo && esNueva(solicitud['created_at']))
                ChipInfo(icono: Icons.fiber_new_rounded, texto: context.tr('badge_new'), color: TuDu.verde),
              if (ciudad.isNotEmpty)
                ChipInfo(
                  icono: Icons.place_outlined,
                  texto: ciudad,
                  color: solicitud['in_my_city'] == true ? TuDu.verde : TuDu.textoSecundario,
                ),
              if (!esTrabajo && (solicitud['created_at'] ?? '').toString().isNotEmpty)
                ChipInfo(icono: Icons.access_time_rounded, texto: haceCuanto(context, solicitud['created_at'])),
              if (plazo != null) ChipInfo(icono: Icons.event_outlined, texto: plazo.$1, color: plazo.$2),
              if (estado != null) ChipEstado(texto: estado.$1, color: estado.$2, icono: estado.$3),
            ]),
            const SizedBox(height: 10),
            Text(solicitud['title'] ?? '',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: TuDu.texto)),
            if ((solicitud['description'] as String?)?.isNotEmpty == true) ...[
              const SizedBox(height: 6),
              Text(solicitud['description'],
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: TuDu.textoSecundario, height: 1.4)),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                if (solicitud['budget'] != null) ...[
                  const Icon(Icons.payments_outlined, size: 18, color: TuDu.verde),
                  const SizedBox(width: 6),
                  Text(formatoPesos(montoDe(solicitud['budget'])),
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: TuDu.verde)),
                  const SizedBox(width: 16),
                ],
                if (solicitud['time_quantity'] != null) ...[
                  const Icon(Icons.schedule_rounded, size: 17, color: TuDu.textoSecundario),
                  const SizedBox(width: 4),
                  Text(tiempoEstimado(solicitud['time_quantity'], solicitud['time_unit']),
                      style: const TextStyle(fontSize: 14, color: TuDu.textoSecundario)),
                ],
                const Spacer(),
                if (onVer != null)
                  Text(context.tr('see_detail'),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: TuDu.verde)),
              ],
            ),
            if (esTrabajo && estadosConDireccion.contains(solicitud['status']) && solicitud['id'] != null) ...[
              const SizedBox(height: 14),
              BotonDireccion(servicioId: (solicitud['id'] as num).toInt()),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: (cargando || bloqueado) ? null : onAceptar,
                style: ElevatedButton.styleFrom(
                  backgroundColor: TuDu.verde,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.grey.shade300,
                  disabledForegroundColor: Colors.black45,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                  elevation: bloqueado ? 0 : 3,
                ),
                child: cargando
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(textoBoton ?? (bloqueado ? context.tr('account_in_review') : context.tr('chat_new_proposal')),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tab: Mensajes
// ─────────────────────────────────────────────────────────────────────────────
class _MensajesTab extends StatefulWidget {
  final ValueListenable<int> cambios;
  final VoidCallback irAInicio;
  const _MensajesTab({required this.cambios, required this.irAInicio});

  @override
  State<_MensajesTab> createState() => _MensajesTabState();
}

/// Igual a Mensajes de la app de usuarios: barra con título centrado, lista
/// con último mensaje, hora y punto de no leído, y estado vacío con botón.
class _MensajesTabState extends State<_MensajesTab> {
  List<Map<String, dynamic>> _chats = [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
    widget.cambios.addListener(_cargar);
  }

  @override
  void dispose() {
    widget.cambios.removeListener(_cargar);
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final chats = await ChatApi.lista();
      if (mounted) setState(() { _chats = chats; _cargando = false; });
    } catch (e) {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _abrir(Map<String, dynamic> c) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          chatId: (c['id'] as num).toInt(),
          nombre: '${c['name'] ?? ''}',
          avatarUrl: c['avatar_image'] as String?,
          cambios: widget.cambios,
        ),
      ),
    );
    _cargar();
  }

  String _hora(dynamic valor) {
    final fecha = DateTime.tryParse('${valor ?? ''}')?.toLocal();
    if (fecha == null) return '';
    final hoy = DateTime.now();
    final esHoy = fecha.year == hoy.year && fecha.month == hoy.month && fecha.day == hoy.day;
    return esHoy
        ? '${fecha.hour.toString().padLeft(2, '0')}:${fecha.minute.toString().padLeft(2, '0')}'
        : '${fecha.day}/${fecha.month}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TuDu.fondo,
      appBar: barraTuDu(context, context.tr('messages'), atras: false),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _chats.isEmpty
              ? EstadoVacio(
                  icono: Icons.chat_bubble_outline,
                  titulo: context.tr('no_conversations_title'),
                  cuerpo: context.tr('no_messages'),
                  textoBoton: context.tr('see_requests'),
                  iconoBoton: Icons.assignment_outlined,
                  onBoton: widget.irAInicio,
                )
              : RefreshIndicator(
                  onRefresh: _cargar,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _chats.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, indent: 80),
                    itemBuilder: (_, i) {
                      final c = _chats[i];
                      final noLeido = c['unread'] == true;
                      final avatar = '${c['avatar_image'] ?? ''}';
                      return ListTile(
                        key: ValueKey(c['id']),
                        onTap: () => _abrir(c),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        leading: CircleAvatar(
                          radius: 26,
                          backgroundColor: TuDu.verde,
                          backgroundImage: avatar.startsWith('http') ? NetworkImage(avatar) : null,
                          child: avatar.startsWith('http') ? null : const Icon(Icons.person, color: Colors.white),
                        ),
                        title: Text('${c['name'] ?? ''}',
                            style: TextStyle(
                                fontWeight: noLeido ? FontWeight.bold : FontWeight.w600, color: TuDu.texto)),
                        subtitle: Text('${c['last_message'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: TuDu.textoSecundario)),
                        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Text(_hora(c['last_message_at']),
                              style: const TextStyle(fontSize: 12, color: TuDu.textoSecundario)),
                          if (noLeido)
                            Container(
                              margin: const EdgeInsets.only(top: 6),
                              width: 10,
                              height: 10,
                              decoration: const BoxDecoration(color: TuDu.verde, shape: BoxShape.circle),
                            ),
                        ]),
                      );
                    },
                  ),
                ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tab: Mis Servicios
// ─────────────────────────────────────────────────────────────────────────────
class _MisServiciosTab extends StatefulWidget {
  final String allyEmail;
  final ValueListenable<int> cambiosChat;

  const _MisServiciosTab({required this.allyEmail, required this.cambiosChat});

  @override
  State<_MisServiciosTab> createState() => _MisServiciosTabState();
}

class _MisServiciosTabState extends State<_MisServiciosTab> {

  List<Map<String, dynamic>> _perfiles = [];
  List<Map<String, dynamic>> _trabajos = [];
  bool _cargando = true;

  /// 0 = Trabajos, 1 = Lo que ofrezco.
  int _seccion = 0;

  /// Dentro de Trabajos: activos o historial.
  bool _verHistorial = false;

  static const _activos = ['PENDIENTE DE PAGO', 'EN PROCESO', 'TERMINADO', 'EN DISPUTA'];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final res = await Future.wait([
        ServicioApi.misPerfiles(widget.allyEmail),
        ServicioApi.misServicios(widget.allyEmail),
      ]);
      if (!mounted) return;
      setState(() {
        _perfiles = res[0];
        _trabajos = res[1];
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargando = false);
    }
  }

  /// Corregir un servicio rechazado. Al volver se recarga: el estado pasó de
  /// `rejected` a `pending` y la tarjeta tiene que reflejarlo.
  Future<void> _corregir(Map<String, dynamic> servicio) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ServiceFixScreen(servicio: servicio, email: widget.allyEmail),
      ),
    );
    if (mounted) _cargar();
  }

  Future<void> _agregar() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ServiceSetupScreen(email: widget.allyEmail, esOpcional: true),
      ),
    );
    _cargar();
  }

  Future<void> _abrirChat(Map<String, dynamic> t) async {
    try {
      final c = await ChatApi.delServicio((t['id'] as num).toInt());
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            chatId: c.id,
            nombre: c.nombre.isEmpty ? '${t['title'] ?? ''}' : c.nombre,
            avatarUrl: c.avatar,
            cambios: widget.cambiosChat,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e is ApiException ? e.message : context.tr('connection_error')),
        backgroundColor: AvisoColor.error,
      ));
    }
  }

  Widget _selector() {
    Widget opcion(int i, String texto) => Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _seccion = i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: _seccion == i ? TuDu.verde : Colors.transparent,
                borderRadius: BorderRadius.circular(24),
              ),
              alignment: Alignment.center,
              child: Text(texto,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: _seccion == i ? Colors.white : TuDu.textoSecundario)),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: TuDu.sombraTarjeta,
      ),
      child: Row(children: [
        opcion(0, context.tr('tab_jobs')),
        opcion(1, context.tr('tab_offer')),
      ]),
    );
  }

  List<Widget> _listaTrabajos() {
    final activos = _trabajos.where((t) => _activos.contains(t['status'])).toList();
    final historial = _trabajos.where((t) => !_activos.contains(t['status'])).toList();
    final lista = _verHistorial ? historial : activos;
    // Lo cobrado (finalizado) suma al total del historial.
    final cobrado = historial
        .where((t) => t['status'] == 'FINALIZADO')
        .fold<num>(0, (a, t) => a + montoDe(t['price_net'] ?? t['budget']));

    Widget chip(String texto, bool sel, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            label: Text(texto),
            selected: sel,
            onSelected: (_) => onTap(),
            selectedColor: TuDu.verde,
            backgroundColor: Colors.white,
            showCheckmark: false,
            labelStyle: TextStyle(fontWeight: FontWeight.w600, color: sel ? Colors.white : TuDu.texto),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: sel ? TuDu.verde : Colors.grey.withValues(alpha: 0.3)),
            ),
          ),
        );

    return [
      Row(children: [
        chip('${context.tr('jobs_active')} (${activos.length})', !_verHistorial, () => setState(() => _verHistorial = false)),
        chip('${context.tr('jobs_history')} (${historial.length})', _verHistorial, () => setState(() => _verHistorial = true)),
      ]),
      const SizedBox(height: 12),
      if (_verHistorial && cobrado > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(context.tr('history_total').replaceAll('{n}', formatoPesos(cobrado)),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: TuDu.verde)),
        ),
      if (lista.isEmpty)
        TarjetaTuDu(
          child: EstadoVacio(
            icono: _verHistorial ? Icons.history_rounded : Icons.handyman_outlined,
            titulo: context.tr(_verHistorial ? 'no_history_title' : 'no_active_jobs_title'),
            cuerpo: context.tr(_verHistorial ? 'no_history_body' : 'no_active_jobs_body'),
          ),
        )
      else
        ...lista.map((t) => _TrabajoCard(trabajo: t, onChat: () => _abrirChat(t))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TuDu.fondo,
      appBar: barraTuDu(context, context.tr('my_services_title'), atras: false, acciones: [
        IconButton(
          tooltip: context.tr('add'),
          icon: const Icon(Icons.add_circle_outline, color: TuDu.verde, size: 28),
          onPressed: _agregar,
        ),
      ]),
      body: _cargando
          ? const Center(child: CircularProgressIndicator(color: TuDu.verde))
          : RefreshIndicator(
              onRefresh: _cargar,
              color: TuDu.verde,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _selector(),
                  const SizedBox(height: 18),
                  if (_seccion == 0)
                    ..._listaTrabajos()
                  else if (_perfiles.isEmpty)
                    TarjetaTuDu(
                      child: EstadoVacio(
                        icono: Icons.work_outline,
                        titulo: context.tr('no_services_title'),
                        cuerpo: context.tr('no_active_services'),
                        textoBoton: context.tr('add_service'),
                        iconoBoton: Icons.add,
                        onBoton: _agregar,
                      ),
                    )
                  else ...[
                    TituloSeccion(context.tr('my_services_offered'), emoji: '🧰'),
                    ..._perfiles.map((p) => _MiServicioCard(perfil: p, onCorregir: _corregir)),
                  ],
                ],
              ),
            ),
    );
  }
}

/// Un trabajo propio: estado, cuánto recibe, fechas y acciones.
class _TrabajoCard extends StatelessWidget {
  final Map<String, dynamic> trabajo;
  final VoidCallback onChat;
  const _TrabajoCard({required this.trabajo, required this.onChat});

  static String _fecha(dynamic iso) {
    final f = DateTime.tryParse('${iso ?? ''}');
    if (f == null) return '';
    const meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
    final l = f.toLocal();
    return '${l.day} ${meses[l.month - 1]} ${l.year}';
  }

  @override
  Widget build(BuildContext context) {
    final t = trabajo;
    final st = '${t['status'] ?? ''}';
    final (texto, color, icono) = switch (st) {
      'PENDIENTE DE PAGO' => (context.tr('st_waiting_payment'), const Color(0xFFB45309), Icons.hourglass_top_rounded),
      'EN PROCESO' => (context.tr('st_in_progress'), TuDu.verde, Icons.handyman_outlined),
      'TERMINADO' => (context.tr('st_delivered'), const Color(0xFF2563EB), Icons.inventory_2_outlined),
      'EN DISPUTA' => (context.tr('st_dispute'), const Color(0xFFB91C1C), Icons.report_gmailerrorred_rounded),
      'FINALIZADO' => (context.tr('st_paid'), const Color(0xFF15803D), Icons.check_circle_rounded),
      'CANCELADO' => (context.tr('st_cancelled'), TuDu.textoSecundario, Icons.block_rounded),
      _ => (st, TuDu.textoSecundario, Icons.info_outline),
    };
    final plazo = plazoEntrega(context, t);
    final ciudad = '${t['city_name'] ?? ''}';
    final fecha = _fecha(t['delivered_at'] ?? t['paid_at'] ?? t['created_at']);
    final conChat = st != 'CANCELADO';

    return TarjetaTuDu(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 6, runSpacing: 6, children: [
          ChipEstado(texto: texto, color: color, icono: icono),
          if (plazo != null) ChipInfo(icono: Icons.event_outlined, texto: plazo.$1, color: plazo.$2),
          if (ciudad.isNotEmpty) ChipInfo(icono: Icons.place_outlined, texto: ciudad),
        ]),
        const SizedBox(height: 10),
        Text('${t['title'] ?? ''}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: TuDu.texto)),
        const SizedBox(height: 8),
        Row(children: [
          Text(formatoPesos(montoDe(t['price_net'] ?? t['budget'])),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: TuDu.verde)),
          const Spacer(),
          if (fecha.isNotEmpty)
            Text(fecha, style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario)),
        ]),
        if (st == 'TERMINADO') ...[
          const SizedBox(height: 8),
          Text(context.tr('delivered_waiting_release'),
              style: const TextStyle(fontSize: 13, color: TuDu.textoSecundario, height: 1.35)),
        ],
        if (estadosConDireccion.contains(st) && t['id'] != null) ...[
          const SizedBox(height: 12),
          BotonDireccion(servicioId: (t['id'] as num).toInt()),
        ],
        if (conChat) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onChat,
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
              label: Text(context.tr('open_chat')),
              style: OutlinedButton.styleFrom(
                foregroundColor: TuDu.verde,
                side: const BorderSide(color: TuDu.verde),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Uno de los servicios propios del aliado, con su estado de revisión.
class _MiServicioCard extends StatelessWidget {
  final Map<String, dynamic> perfil;

  /// Abre la pantalla de corrección de un servicio rechazado.
  final void Function(Map<String, dynamic> servicio) onCorregir;

  static const Color _brandColor = Color(0xFF78BF32);

  const _MiServicioCard({required this.perfil, required this.onCorregir});

  /// Nombre visible de cada campo que el admin puede marcar al rechazar.
  static String _nombreCampo(BuildContext context, String campo) {
    switch (campo) {
      case 'name':
        return context.tr('new_service_name');
      case 'description':
        return context.tr('new_service_description');
      case 'portfolio':
        return context.tr('portfolio_title');
      case 'category':
        return context.tr('service_category');
      default:
        return campo;
    }
  }

  @override
  Widget build(BuildContext context) {
    final servicio = perfil['service'] as Map<String, dynamic>?;
    final categoria = servicio?['category'] as Map<String, dynamic>?;
    final estado = servicio?['review_status'] ?? 'pending';
    final estadoCategoria = categoria?['review_status'] ?? 'approved';
    final campos =
        ((servicio?['rejected_fields'] as List?) ?? []).map((c) => c.toString()).toList();

    late final Color color;
    late final String texto;
    late final IconData icono;
    switch (estado) {
      case 'approved':
        color = const Color(0xFF15803D);
        texto = context.tr('review_approved');
        icono = Icons.check_circle_rounded;
        break;
      case 'rejected':
        color = const Color(0xFFB91C1C);
        texto = context.tr('review_rejected');
        icono = Icons.error_outline_rounded;
        break;
      default:
        color = const Color(0xFFB45309);
        texto = context.tr('review_pending');
        icono = Icons.schedule_rounded;
    }

    // El admin decide servicio y categoría por separado: un servicio puede
    // seguir en espera porque lo que falta aprobar es la categoría nueva que
    // propuso el aliado. Sin decirlo, el aliado no entiende la demora.
    final notaServicio = servicio?['admin_note'] as String?;
    String? aviso;
    if (estado != 'approved') {
      if (estadoCategoria == 'rejected') {
        aviso = context.tr('review_category_rejected');
      } else if (estadoCategoria != 'approved') {
        aviso = context.tr('review_waiting_category');
      }
    }

    return TarjetaTuDu(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      servicio?['name'] ?? '',
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.bold, color: TuDu.texto),
                    ),
                    if (categoria?['name'] != null) ...[
                      const SizedBox(height: 2),
                      Text(categoria!['name'],
                          style: TextStyle(fontSize: 12, color: Colors.black.withValues(alpha: 0.45))),
                    ],
                    if ((perfil['nombre_comercial'] as String?)?.isNotEmpty == true) ...[
                      const SizedBox(height: 2),
                      Text(perfil['nombre_comercial'],
                          style: TextStyle(fontSize: 13, color: Colors.black.withValues(alpha: 0.55))),
                    ],
                  ],
                ),
              ),
              ChipEstado(texto: texto, color: color, icono: icono),
            ],
          ),
          if (aviso != null) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 15, color: Colors.black.withValues(alpha: 0.45)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(aviso,
                      style: TextStyle(fontSize: 12, color: Colors.black.withValues(alpha: 0.6))),
                ),
              ],
            ),
          ],
          // Motivo del rechazo: es lo único que le dice al aliado qué corregir.
          if (estado == 'rejected') ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.red.withValues(alpha: 0.25)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('review_reason_title'),
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.bold, color: Colors.red)),
                  if (notaServicio != null && notaServicio.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(notaServicio,
                        style: TextStyle(fontSize: 13, color: Colors.black.withValues(alpha: 0.75))),
                  ],
                  if (campos.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: campos
                          .map((c) => Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.red.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(_nombreCampo(context, c),
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: Colors.red,
                                        fontWeight: FontWeight.bold)),
                              ))
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => onCorregir(servicio!),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(context.tr('fix_and_resend')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _brandColor,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tab: Perfil
// ─────────────────────────────────────────────────────────────────────────────

/// Perfil del aliado, al estilo de la pantalla de perfil de la app de usuarios:
/// nombre a la izquierda, foto a la derecha, y debajo las opciones.
///
/// Dos cosas propias del aliado:
///  - **Verificación:** con el KYC aprobado se muestra el chulito; mientras el
///    admin no lo revise, una banda naranja arriba lo recuerda.
///  - **Foto:** no se cambia en el acto. Pasa por la misma revisión que la de un
///    cliente, así que mientras hay una solicitud pendiente se avisa.
class _PerfilTab extends StatefulWidget {
  final String allyEmail;

  /// Estado del KYC que ya venía resuelto desde el enrutado.
  final String kycStatus;

  /// Foto aprobada que llega por socket desde el backend de users. Cadena
  /// vacía = el admin ya decidió pero no hay foto nueva (la rechazó).
  final ValueNotifier<String?> avatarEnVivo;

  const _PerfilTab({
    required this.allyEmail,
    required this.avatarEnVivo,
    this.kycStatus = 'approved',
  });

  @override
  State<_PerfilTab> createState() => _PerfilTabState();
}

class _PerfilTabState extends State<_PerfilTab> {
  static const Color _brandColor = Color(0xFF78BF32);

  Map<String, dynamic> _ally = const {};
  bool _cargando = true;

  bool get _verificado => (_ally['kyc_status'] ?? widget.kycStatus) == 'approved';

  @override
  void initState() {
    super.initState();
    _cargar();
    widget.avatarEnVivo.addListener(_aplicarAvatarEnVivo);
  }

  @override
  void dispose() {
    widget.avatarEnVivo.removeListener(_aplicarAvatarEnVivo);
    super.dispose();
  }

  /// El admin decidió sobre la foto mientras el aliado tenía la app abierta.
  void _aplicarAvatarEnVivo() {
    final nueva = widget.avatarEnVivo.value;
    if (nueva == null || !mounted) return;

    setState(() {
      // Cadena vacía = rechazada: no se toca la foto, pero deja de estar en
      // revisión.
      if (nueva.isNotEmpty) _ally = {..._ally, 'avatar_image': nueva};
    });

    _avisar(nueva.isNotEmpty
        ? context.tr('photo_approved')
        : context.tr('photo_rejected'));
  }

  Future<void> _cargar() async {
    try {
      final estado = await AliadoApi.estado(widget.allyEmail);
      if (!mounted) return;
      setState(() {
        _ally = estado['ally'] is Map
            ? Map<String, dynamic>.from(estado['ally'])
            : const {};
        _cargando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _cargando = false);
    }
  }

  /// Solo galería, igual que la foto de perfil en la app de usuarios. La
  /// cámara queda para el KYC, que sí se toma en vivo.
  void _avisar(String mensaje, {bool esError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(mensaje),
      backgroundColor: esError ? AvisoColor.error : AvisoColor.exito,
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator(color: _brandColor));
    }

    // Solo el nombre comercial: es con el que lo ve el cliente. El nombre
    // personal y el correo son datos internos y viven en "Mis datos".
    final comercial = (_ally['nombre_comercial'] as String?) ?? '';

    // Banda sólida con el borde inferior redondeado, igual que el perfil de la
    // app de usuarios pero en azul.
    return Stack(
      children: [
        Container(
          height: 250,
          decoration: BoxDecoration(
            color: kVerdeTudu.withValues(alpha: 0.16),
            borderRadius: const BorderRadius.only(
              bottomLeft: Radius.circular(32),
              bottomRight: Radius.circular(32),
            ),
          ),
        ),
        SafeArea(
        child: RefreshIndicator(
      color: kVerdeTudu,
      onRefresh: _cargar,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        // Las medidas de acá abajo están copiadas del perfil de users para que
        // las dos pantallas queden a la misma altura: padding 16, separación 5
        // sobre el nombre y 15 antes de los accesos, avatar de 80 con borde 3.
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 5),

            // Nombre a la izquierda, foto a la derecha — igual que en users.
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16.0),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            comercial.isEmpty ? widget.allyEmail : comercial,
                            style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.bold,
                                color: Colors.black87),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_verificado) ...[
                          const SizedBox(width: 8),
                          const Icon(Icons.verified, size: 22, color: _brandColor),
                        ],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 16.0),
                  child: _buildFoto(),
                ),
              ],
            ),

            const SizedBox(height: 15),

            // Los tres accesos rápidos, como en el perfil de la app de
            // usuarios. Lo que está acá arriba no se repite en la lista.
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                AccesoRapido(
                  icono: Icons.support_agent,
                  texto: context.tr('support'),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const SupportScreen())),
                ),
                AccesoRapido(
                  icono: Icons.badge_outlined,
                  texto: context.tr('my_data'),
                  onTap: _abrirMisDatos,
                ),
                AccesoRapido(
                  icono: Icons.account_balance_wallet_outlined,
                  texto: context.tr('wallet'),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const WalletScreen())),
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Secciones con título, como "Ajustes" y "Otros" en usuarios.
            TituloSeccion(context.tr('my_business')),
            // El perfil comercial es lo público y tiene sus propias reglas
            // (pasa por revisión), así que se abre aparte de "Mis datos".
            ItemAjuste(
              icono: Icons.storefront_outlined,
              titulo: context.tr('business_profile'),
              onTap: _abrirPerfilComercial,
            ),
            ItemAjuste(
              icono: Icons.location_on_outlined,
              titulo: context.tr('work_zone'),
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const WorkZoneScreen())),
            ),
            ItemAjuste(
              icono: Icons.star_outline_rounded,
              titulo: context.tr('my_ratings'),
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const RatingsScreen())),
            ),
            const SizedBox(height: 22),
            TituloSeccion(context.tr('other')),

            ItemAjuste(
              icono: Icons.logout,
              titulo: context.tr('close_session'),
              destructivo: true,
              onTap: () async {
                  showDialog(
                    context: context,
                    barrierDismissible: false,
                    builder: (context) => const Center(child: CircularProgressIndicator()),
                  );

                  final sessionService =
                      Provider.of<SessionService>(context, listen: false);
                  await sessionService.logout();

                  if (!context.mounted) return;

                  Navigator.of(context).pop(); // Quitar loading
                  Navigator.pushAndRemoveUntil(
                    context,
                    MaterialPageRoute(builder: (_) => const LoginScreen()),
                    (route) => false,
                  );
                },
            ),
            ItemAjuste(
              icono: Icons.delete_outline_rounded,
              titulo: context.tr('delete_account'),
              destructivo: true,
              onTap: () => eliminarCuentaAliado(context),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
      ),
      ),
      ],
    );
  }

  /// Solo la foto, sin botón de cámara encima: en el perfil de la app de
  /// usuarios el avatar tampoco se toca. La foto se cambia desde "Mis datos",
  /// que es el único lugar donde se editan los datos.
  Widget _buildFoto() {
    final url = (_ally['avatar_image'] as String?) ?? '';

    return Container(
      width: 80,
      height: 80,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: url.isEmpty ? kVerdeTudu.withValues(alpha: 0.15) : Colors.transparent,
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            spreadRadius: 2,
            blurRadius: 5,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: url.isEmpty
          ? Icon(Icons.person, size: 40, color: kVerdeTudu.withValues(alpha: 0.7))
          : Image.network(url,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  Icon(Icons.person, size: 40, color: kVerdeTudu.withValues(alpha: 0.7))),
    );
  }

  Future<void> _abrirMisDatos() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AllyPersonalDataScreen(email: widget.allyEmail),
      ),
    );
    // Puede haber cambiado el nombre, el perfil o la foto.
    if (mounted) _cargar();
  }

  Future<void> _abrirPerfilComercial() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AllyBusinessProfileScreen(email: widget.allyEmail),
      ),
    );
    // El nombre comercial se muestra en el encabezado del perfil.
    if (mounted) _cargar();
  }

  /// Tarjeta cuadrada de acceso rápido, con la misma forma que las de users.



}

/// «1 hora», «2 días». La app de usuarios guarda la unidad siempre en plural,
/// así que con cantidad 1 se veía «1 horas».
