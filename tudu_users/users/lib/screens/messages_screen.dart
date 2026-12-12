import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/user_api.dart';
import '../services/chat_api.dart';
import 'chat_screen.dart';
import '../models/service.dart';
import '../providers/theme_provider.dart';
import '../l10n/app_localizations.dart';
import 'all_services_screen.dart';
import 'user_services_screen.dart';
import 'profile_screen.dart';

/// Pestaña Mensajes: la lista de conversaciones con aliados.
///
/// Sin conversaciones se muestra el estado vacío, que invita a buscar aliados.
/// Al volver de un chat se recarga la lista (último mensaje y no leídos).
class MessagesScreen extends StatefulWidget {
  final String userEmail;

  const MessagesScreen({super.key, required this.userEmail});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  static const int _indiceMensajes = 1;

  /// Conversaciones del usuario (GET /chats).
  final List<Map<String, dynamic>> _conversaciones = [];
  bool _cargando = true;

  /// Catálogo para el botón "Buscar aliados" (lo pide AllServicesScreen).
  List<Service> _catalogo = [];

  @override
  void initState() {
    super.initState();
    _cargarConversaciones();
    _cargarCatalogo();
  }

  Future<void> _cargarConversaciones() async {
    try {
      final chats = await ChatApi.lista();
      if (!mounted) return;
      setState(() {
        _conversaciones
          ..clear()
          ..addAll(chats);
        _cargando = false;
      });
    } catch (e) {
      debugPrint('Error cargando chats: $e');
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _abrir(Map<String, dynamic> c) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          chatId: (c['id'] as num).toInt(),
          nombre: c['name']?.toString() ?? '',
          avatarUrl: c['avatar_image']?.toString(),
          userEmail: widget.userEmail,
        ),
      ),
    );
    _cargarConversaciones();
  }

  Future<void> _cargarCatalogo() async {
    try {
      final json = await ServicioService.catalogo();
      if (!mounted) return;
      setState(() {
        _catalogo = json.map((j) => Service.fromJson(j)).toList();
      });
    } catch (e) {
      debugPrint('Error cargando catálogo: $e');
    }
  }

  void _buscarAliados() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AllServicesScreen(
          services: _catalogo,
          userEmail: widget.userEmail,
        ),
      ),
    );
  }

  void _onItemTapped(int index) {
    if (index == _indiceMensajes) return;

    if (index == 0) {
      Navigator.popUntil(context, (route) => route.isFirst);
      return;
    }
    final Widget destino = index == 2
        ? UserServicesScreen(userEmail: widget.userEmail)
        : ProfileScreen(userEmail: widget.userEmail);
    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => destino,
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 300),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: themeProvider.scaffoldBgColor,
      appBar: AppBar(
        backgroundColor: themeProvider.cardBgColor,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: ThemeProvider.primaryColor),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: Text(
          context.tr('messages'),
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: themeProvider.textColor,
          ),
        ),
      ),
      body: SafeArea(
        child: _cargando
            ? const Center(child: CircularProgressIndicator())
            : _conversaciones.isEmpty
                ? _buildVacio(themeProvider)
                : _buildLista(themeProvider),
      ),
      bottomNavigationBar: BottomNavigationBar(
        items: <BottomNavigationBarItem>[
          BottomNavigationBarItem(
              icon: const Icon(Icons.home), label: context.tr('home')),
          BottomNavigationBarItem(
              icon: const Icon(Icons.message), label: context.tr('messages')),
          BottomNavigationBarItem(
              icon: const Icon(Icons.work), label: context.tr('services')),
          BottomNavigationBarItem(
              icon: const Icon(Icons.person), label: context.tr('profile')),
        ],
        currentIndex: _indiceMensajes,
        selectedItemColor: ThemeProvider.primaryColor,
        unselectedItemColor:
            themeProvider.isDarkMode ? Colors.grey[600] : Colors.grey,
        onTap: _onItemTapped,
        type: BottomNavigationBarType.fixed,
        backgroundColor: themeProvider.cardBgColor,
        elevation: 10,
      ),
    );
  }

  Widget _buildVacio(ThemeProvider themeProvider) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: ThemeProvider.primaryColor.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.chat_bubble_outline,
                size: 56,
                color: ThemeProvider.primaryColor,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              context.tr('no_conversations_title'),
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: themeProvider.textColor,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              context.tr('no_conversations_body'),
              style: TextStyle(
                fontSize: 14,
                color: themeProvider.secondaryTextColor,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            ElevatedButton.icon(
              onPressed: _buscarAliados,
              icon: const Icon(Icons.search),
              label: Text(
                context.tr('find_allies_btn'),
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: ThemeProvider.primaryColor,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
                elevation: 5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Lista de conversaciones: aliado, último mensaje y hora.
  Widget _buildLista(ThemeProvider themeProvider) {
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _conversaciones.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 80),
      itemBuilder: (context, i) {
        final c = _conversaciones[i];
        final noLeido = c['unread'] == true;
        final fecha = DateTime.tryParse(c['last_message_at']?.toString() ?? '')?.toLocal();
        final hoy = DateTime.now();
        final hora = fecha == null
            ? ''
            : (fecha.year == hoy.year && fecha.month == hoy.month && fecha.day == hoy.day)
                ? '${fecha.hour.toString().padLeft(2, '0')}:${fecha.minute.toString().padLeft(2, '0')}'
                : '${fecha.day}/${fecha.month}';
        final avatar = c['avatar_image']?.toString();
        return ListTile(
          onTap: () => _abrir(c),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          leading: CircleAvatar(
            radius: 26,
            backgroundColor: ThemeProvider.primaryColor,
            backgroundImage: avatar != null && avatar.startsWith('http') ? NetworkImage(avatar) : null,
            child: avatar == null ? const Icon(Icons.storefront, color: Colors.white) : null,
          ),
          title: Text(
            c['name']?.toString() ?? '',
            style: TextStyle(
              fontWeight: noLeido ? FontWeight.bold : FontWeight.w600,
              color: themeProvider.textColor,
            ),
          ),
          subtitle: Text(
            c['last_message']?.toString() ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: themeProvider.secondaryTextColor),
          ),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(hora, style: TextStyle(fontSize: 12, color: themeProvider.secondaryTextColor)),
              if (noLeido)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(color: ThemeProvider.primaryColor, shape: BoxShape.circle),
                ),
            ],
          ),
          key: ValueKey(c['id']),
        );
      },
    );
  }
}
