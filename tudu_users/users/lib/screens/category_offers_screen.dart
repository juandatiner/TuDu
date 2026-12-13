import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../l10n/app_localizations.dart';
import '../services/session_service.dart';
import '../services/user_api.dart';
import 'publish_service_screen.dart';
import 'chat_screen.dart';
import '../services/api.dart';
import '../services/ubicacion_service.dart';
import '../services/chat_api.dart';
import '../widgets/resenas.dart';

/// Ofertas de aliados — un item por (aliado, servicio). Sirve para una
/// categoría entera (ej. "Aseo de hogar": lavar baños de Juan, limpiar cocina
/// de Pablo) o para un solo servicio del catálogo ([serviceId]).
class CategoryOffersScreen extends StatefulWidget {
  final int? categoryId;
  final int? serviceId;
  final String categoryName;

  /// Descripción del servicio, cuando la pantalla es de uno solo.
  final String? description;

  const CategoryOffersScreen({
    super.key,
    this.categoryId,
    this.serviceId,
    required this.categoryName,
    this.description,
  }) : assert(categoryId != null || serviceId != null);

  @override
  State<CategoryOffersScreen> createState() => _CategoryOffersScreenState();
}

class _CategoryOffersScreenState extends State<CategoryOffersScreen> {
  List<Map<String, dynamic>> _ofertas = [];
  bool _cargando = true;

  // Filtro por ciudad: por defecto la de la primera dirección del cliente.
  int? _ciudadId;
  String? _ciudadNombre;

  @override
  void initState() {
    super.initState();
    _iniciar();
  }

  Future<void> _iniciar() async {
    final c = await UbicacionService.ciudadActual();
    if (c != null) {
      _ciudadId = c.$1;
      _ciudadNombre = c.$2;
    }
    _cargar();
  }

  Future<void> _elegirCiudad() async {
    final r = await showModalBottomSheet<(int?, String?)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _SelectorCiudad(),
    );
    if (r == null || r.$1 == null) return;
    UbicacionService.fijar(r.$1!, r.$2 ?? '');
    setState(() {
      _ciudadId = r.$1;
      _ciudadNombre = r.$2;
    });
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final ofertas = await CategoriaService.ofertas(
          categoryId: widget.categoryId, serviceId: widget.serviceId, cityId: _ciudadId);
      if (!mounted) return;
      setState(() {
        _ofertas = ofertas;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargando = false);
    }
  }

  void _abrirDetalle(Map<String, dynamic> oferta, ThemeProvider themeProvider) {
    final fotos = (oferta['photos'] as List?)?.cast<String>() ?? [];

    showModalBottomSheet(
      context: context,
      backgroundColor: themeProvider.cardBgColor,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.9,
        expand: false,
        builder: (_, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              oferta['nombre_comercial'] ??
                  '${oferta['ally_nombre'] ?? ''} ${oferta['ally_apellido'] ?? ''}'.trim(),
              style: TextStyle(
                  fontSize: 20, fontWeight: FontWeight.bold, color: themeProvider.textColor),
            ),
            const SizedBox(height: 4),
            Text(
              oferta['service_name'] ?? '',
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF78BF32)),
            ),
            if ((oferta['frase_presentacion'] as String?)?.isNotEmpty == true) ...[
              const SizedBox(height: 10),
              Text(
                '"${oferta['frase_presentacion']}"',
                style: TextStyle(
                    fontSize: 15,
                    fontStyle: FontStyle.italic,
                    color: themeProvider.secondaryTextColor),
              ),
            ],
            if ((oferta['resumen'] as String?)?.isNotEmpty == true) ...[
              const SizedBox(height: 14),
              Text(oferta['resumen'],
                  style: TextStyle(fontSize: 15, height: 1.4, color: themeProvider.textColor)),
            ],
            if (fotos.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(context.tr('previous_work'),
                  style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.bold, color: themeProvider.textColor)),
              const SizedBox(height: 10),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: fotos.length,
                itemBuilder: (_, i) => ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.network(fotos[i], fit: BoxFit.cover),
                ),
              ),
            ],
            if (oferta['ally_id'] != null) ...[
              const SizedBox(height: 20),
              ResenasAliado(allyId: (oferta['ally_id'] as num).toInt()),
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                // El trato se arma por chat con el aliado: propuesta, precio y
                // plazo. Publicar una solicitud abierta queda como alternativa.
                onPressed: oferta['ally_id'] == null ? null : () => _escribirAliado(oferta),
                icon: const Icon(Icons.chat_bubble_outline),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF78BF32),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                label: Text(context.tr('chat_contact_ally'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: () => _pedirServicio(oferta['service_name']),
                child: Text(context.tr('request_this_service'),
                    style: const TextStyle(color: Color(0xFF78BF32), fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _escribirAliado(Map<String, dynamic> oferta) async {
    final email = Provider.of<SessionService>(context, listen: false).userEmail;
    final nombre = (oferta['nombre_comercial'] as String?)?.isNotEmpty == true
        ? oferta['nombre_comercial'] as String
        : '${oferta['ally_nombre'] ?? ''} ${oferta['ally_apellido'] ?? ''}'.trim();
    try {
      final id = await ChatApi.abrirConAliado((oferta['ally_id'] as num).toInt(),
          serviceId: (oferta['service_id'] as num?)?.toInt());
      if (!mounted) return;
      Navigator.pop(context); // cierra la hoja del aliado
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            chatId: id,
            nombre: nombre,
            avatarUrl: oferta['ally_avatar'] as String?,
            userEmail: email ?? '',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  /// En la pantalla de un servicio: su descripción arriba de la lista.
  bool get _encabezado =>
      widget.serviceId != null && (widget.description ?? '').isNotEmpty;

  Widget _buildEncabezado(ThemeProvider themeProvider) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.description!,
              style: TextStyle(
                  fontSize: 15, height: 1.4, color: themeProvider.textColor)),
          const SizedBox(height: 18),
          Text(context.tr('allies_offering'),
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: themeProvider.textColor)),
        ],
      ),
    );
  }

  void _pedirServicio(String? nombreServicio) {
    final email =
        Provider.of<SessionService>(context, listen: false).userEmail;
    if (email == null) return;
    Navigator.of(context).popUntil((r) => r is! PopupRoute);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PublishServiceScreen(
            userEmail: email, tituloInicial: nombreServicio),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: themeProvider.scaffoldBgColor,
      appBar: AppBar(
        backgroundColor: themeProvider.scaffoldBgColor,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFF78BF32)),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Nombre completo del servicio (antes se cortaba en el AppBar) y la
        // ciudad en pequeño, para cambiarla.
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.categoryName,
                style: TextStyle(
                    fontSize: 24, fontWeight: FontWeight.bold, color: themeProvider.textColor, height: 1.2)),
            const SizedBox(height: 6),
            InkWell(
              onTap: _elegirCiudad,
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.place_outlined, size: 15, color: Color(0xFF78BF32)),
                  const SizedBox(width: 4),
                  Text(_ciudadNombre ?? context.tr('choose_city'),
                      style: const TextStyle(fontSize: 13, color: Color(0xFF78BF32), fontWeight: FontWeight.w600)),
                  const Icon(Icons.expand_more, size: 16, color: Color(0xFF78BF32)),
                ]),
              ),
            ),
          ]),
        ),
        Expanded(child: _cargando
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF78BF32)))
          : _ofertas.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          context.tr(widget.serviceId != null
                              ? 'offers_empty_service'
                              : 'offers_empty_category'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: themeProvider.secondaryTextColor,
                              fontSize: 15,
                              height: 1.4),
                        ),
                        if (widget.serviceId != null) ...[
                          const SizedBox(height: 20),
                          ElevatedButton(
                            onPressed: () => _pedirServicio(widget.categoryName),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF78BF32),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 28, vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(30)),
                            ),
                            child: Text(context.tr('request_this_service'),
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: const Color(0xFF78BF32),
                  onRefresh: _cargar,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _ofertas.length + (_encabezado ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, indice) {
                      if (_encabezado && indice == 0) {
                        return _buildEncabezado(themeProvider);
                      }
                      final oferta = _ofertas[indice - (_encabezado ? 1 : 0)];
                      final fotos = (oferta['photos'] as List?) ?? [];
                      final nombre = (oferta['nombre_comercial'] as String?)?.isNotEmpty == true
                          ? oferta['nombre_comercial']
                          : '${oferta['ally_nombre'] ?? ''} ${oferta['ally_apellido'] ?? ''}'.trim();

                      return Material(
                        color: themeProvider.cardBgColor,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _abrirDetalle(oferta, themeProvider),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: oferta['ally_avatar'] != null
                                      ? Image.network(oferta['ally_avatar'],
                                          width: 56, height: 56, fit: BoxFit.cover)
                                      : fotos.isNotEmpty
                                      ? Image.network(fotos.first,
                                          width: 56, height: 56, fit: BoxFit.cover)
                                      : Container(
                                          width: 56,
                                          height: 56,
                                          color: const Color(0xFF78BF32).withValues(alpha: 0.12),
                                          child: const Icon(Icons.person_outline,
                                              color: Color(0xFF78BF32)),
                                        ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      // En la pantalla de un servicio el
                                      // nombre del servicio ya es el título:
                                      // la tarjeta lleva primero al aliado.
                                      Text(
                                        widget.serviceId != null
                                            ? nombre
                                            : oferta['service_name'] ?? '',
                                        style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: themeProvider.textColor),
                                      ),
                                      if (widget.serviceId == null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        nombre,
                                        style: TextStyle(
                                            fontSize: 13, color: themeProvider.secondaryTextColor),
                                      ),
                                      ],
                                      if (oferta['modality'] == 'virtual')
                                        Text(context.tr('modality_virtual'),
                                            style: const TextStyle(fontSize: 12, color: Color(0xFF78BF32), fontWeight: FontWeight.w600))
                                      else if (oferta['ally_city'] != null)
                                        Text(
                                          [oferta['ally_neighborhood'], oferta['ally_city']]
                                              .where((x) => x != null && '$x'.isNotEmpty)
                                              .join(', '),
                                          style: TextStyle(fontSize: 12, color: themeProvider.secondaryTextColor),
                                        ),
                                      if (oferta['rating'] != null)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2),
                                          child: Row(children: [
                                            const Icon(Icons.star_rounded, size: 15, color: Colors.amber),
                                            const SizedBox(width: 2),
                                            Text('${oferta['rating']} (${oferta['reviews_count']})',
                                                style: TextStyle(fontSize: 12, color: themeProvider.secondaryTextColor)),
                                          ]),
                                        ),
                                      if ((oferta['frase_presentacion'] as String?)?.isNotEmpty ==
                                          true) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          oferta['frase_presentacion'],
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontStyle: FontStyle.italic,
                                            color: themeProvider.secondaryTextColor,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Icon(Icons.chevron_right, color: themeProvider.secondaryTextColor),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),)
      ])
    );
  }
}

/// Elegir ciudad para filtrar: departamento → ciudad, o toda Colombia.
class _SelectorCiudad extends StatefulWidget {
  const _SelectorCiudad();

  @override
  State<_SelectorCiudad> createState() => _SelectorCiudadState();
}

class _SelectorCiudadState extends State<_SelectorCiudad> {
  List<Map<String, dynamic>> _deptos = [];
  List<Map<String, dynamic>> _ciudades = [];
  int? _depto;

  @override
  void initState() {
    super.initState();
    Api.get('/departments').then((r) {
      if (mounted) setState(() => _deptos = List<Map<String, dynamic>>.from(r['departments'] ?? []));
    }).catchError((_) {});
  }

  Future<void> _verCiudades(int depto) async {
    setState(() {
      _depto = depto;
      _ciudades = [];
    });
    final r = await Api.get('/cities', query: {'department_id': '$depto'});
    if (mounted) setState(() => _ciudades = List<Map<String, dynamic>>.from(r['cities'] ?? []));
  }

  @override
  Widget build(BuildContext context) {
    final lista = _depto == null ? _deptos : _ciudades;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(children: [
          ListTile(
            leading: _depto == null
                ? const Icon(Icons.place_outlined, color: Color(0xFF78BF32))
                : IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => setState(() => _depto = null)),
            title: Text(_depto == null ? context.tr('choose_department') : context.tr('city'),
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(children: [
              for (final x in lista)
                ListTile(
                  title: Text('${x['name']}'),
                  trailing: _depto == null ? const Icon(Icons.chevron_right) : null,
                  onTap: () => _depto == null
                      ? _verCiudades((x['id'] as num).toInt())
                      : Navigator.pop(context, ((x['id'] as num).toInt(), x['name'] as String?)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
