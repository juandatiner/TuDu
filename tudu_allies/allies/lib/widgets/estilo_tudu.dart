import 'package:flutter/material.dart';

/// Piezas visuales copiadas de la app de usuarios (modo claro), para que la
/// app de aliados se vea igual: mismos títulos, tarjetas, sombras y estados
/// vacíos. El verde es la marca; el azul de aliados solo va en la barra
/// inferior y en el sello ALIADOS.
class TuDu {
  static const Color verde = Color(0xFF78BF32);
  static const Color fondo = Color(0xFFF4F2F2);
  static const Color tarjeta = Colors.white;
  static const Color texto = Colors.black;
  static const Color textoSecundario = Color(0xFF666666);
  static Color get sombra => Colors.grey.withValues(alpha: 0.2);

  /// Sombra de las tarjetas de la app de usuarios.
  static List<BoxShadow> get sombraTarjeta => [
        BoxShadow(color: sombra, spreadRadius: 1, blurRadius: 3, offset: const Offset(0, 2)),
      ];
}

/// Barra superior de las pantallas de la app de usuarios: fondo blanco,
/// título centrado en negrita 24 y flecha verde.
PreferredSizeWidget barraTuDu(BuildContext context, String titulo,
    {List<Widget>? acciones, bool atras = true}) {
  return AppBar(
    backgroundColor: TuDu.tarjeta,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    automaticallyImplyLeading: false,
    leading: atras && Navigator.canPop(context)
        ? IconButton(
            icon: const Icon(Icons.arrow_back, color: TuDu.verde),
            onPressed: () => Navigator.pop(context),
          )
        : null,
    centerTitle: true,
    title: Text(titulo,
        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: TuDu.texto)),
    actions: acciones,
  );
}

/// Título de sección (como "💡 Sugerencias" o "Ajustes" en usuarios).
class TituloSeccion extends StatelessWidget {
  final String texto;
  final String? emoji;
  final Widget? accion;
  const TituloSeccion(this.texto, {super.key, this.emoji, this.accion});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        if (emoji != null) ...[
          Text(emoji!, style: const TextStyle(fontSize: 24)),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(texto,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: TuDu.texto)),
        ),
        if (accion != null) accion!,
      ]),
    );
  }
}

/// Fila de opción del perfil de usuarios (ícono verde, texto, flecha).
class ItemAjuste extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final VoidCallback onTap;
  final bool destructivo;
  final Widget? extra;
  const ItemAjuste(
      {super.key, required this.icono, required this.titulo, required this.onTap, this.destructivo = false, this.extra});

  @override
  Widget build(BuildContext context) {
    final color = destructivo ? Colors.red : TuDu.verde;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          color: TuDu.tarjeta,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(color: TuDu.sombra, spreadRadius: 1, blurRadius: 2, offset: const Offset(0, 1)),
          ],
        ),
        child: Row(children: [
          Icon(icono, size: 24, color: color),
          const SizedBox(width: 16),
          Expanded(
            child: Text(titulo,
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w500, color: destructivo ? Colors.red : TuDu.texto)),
          ),
          if (extra != null) extra!,
          const Icon(Icons.chevron_right, size: 20, color: TuDu.textoSecundario),
        ]),
      ),
    );
  }
}

/// Acceso rápido del perfil de usuarios (Soporte, Mis datos...).
class AccesoRapido extends StatelessWidget {
  final IconData icono;
  final String texto;
  final VoidCallback onTap;
  const AccesoRapido({super.key, required this.icono, required this.texto, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 100,
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: TuDu.tarjeta,
          borderRadius: BorderRadius.circular(12),
          boxShadow: TuDu.sombraTarjeta,
        ),
        child: Column(children: [
          Icon(icono, size: 32, color: TuDu.verde),
          const SizedBox(height: 8),
          Text(texto,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: TuDu.texto)),
        ]),
      ),
    );
  }
}

/// Estado vacío de usuarios: círculo verde suave, título, texto y botón.
class EstadoVacio extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String cuerpo;
  final String? textoBoton;
  final IconData? iconoBoton;
  final VoidCallback? onBoton;
  const EstadoVacio(
      {super.key,
      required this.icono,
      required this.titulo,
      required this.cuerpo,
      this.textoBoton,
      this.iconoBoton,
      this.onBoton});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(color: TuDu.verde.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: Icon(icono, size: 56, color: TuDu.verde),
          ),
          const SizedBox(height: 24),
          Text(titulo,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: TuDu.texto)),
          const SizedBox(height: 10),
          Text(cuerpo,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: TuDu.textoSecundario, height: 1.4)),
          if (textoBoton != null && onBoton != null) ...[
            const SizedBox(height: 32),
            BotonPildora(texto: textoBoton!, icono: iconoBoton, onPressed: onBoton),
          ],
        ]),
      ),
    );
  }
}

/// Botón verde redondeado de usuarios ("Publicar", "Buscar aliados").
class BotonPildora extends StatelessWidget {
  final String texto;
  final IconData? icono;
  final VoidCallback? onPressed;
  const BotonPildora({super.key, required this.texto, this.icono, this.onPressed});

  @override
  Widget build(BuildContext context) {
    final estilo = ElevatedButton.styleFrom(
      backgroundColor: TuDu.verde,
      foregroundColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      elevation: 5,
    );
    final etiqueta = Text(texto, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold));
    return icono == null
        ? ElevatedButton(onPressed: onPressed, style: estilo, child: etiqueta)
        : ElevatedButton.icon(onPressed: onPressed, style: estilo, icon: Icon(icono), label: etiqueta);
  }
}

/// Tarjeta blanca redondeada con la sombra de usuarios.
class TarjetaTuDu extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final VoidCallback? onTap;
  const TarjetaTuDu(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(16),
      this.margin = const EdgeInsets.only(bottom: 12),
      this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: TuDu.tarjeta,
        borderRadius: BorderRadius.circular(16),
        boxShadow: TuDu.sombraTarjeta,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Chip de estado sobrio (fondo suave, texto e ícono en el color).
class ChipEstado extends StatelessWidget {
  final String texto;
  final Color color;
  final IconData? icono;
  const ChipEstado({super.key, required this.texto, required this.color, this.icono});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.28), width: 0.8),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icono != null) ...[
          Icon(icono, size: 13, color: color),
          const SizedBox(width: 5),
        ],
        Text(texto, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color, letterSpacing: 0.2)),
      ]),
    );
  }
}
