import 'package:flutter/material.dart';

/// Pantalla completa de resultado (mockup "¡Pago liberado con éxito!",
/// "¡Tu servicio ha sido cancelado!", "¿Estás satisfecho…?"): icono, título,
/// texto y botones apilados. Cada botón devuelve su valor con pop.
class PantallaResultado<T> extends StatelessWidget {
  final IconData icono;
  final Color color;
  final String titulo;
  final String texto;
  final String? nota;
  final List<(String, T, bool)> botones; // (texto, valor, principal)

  const PantallaResultado({
    super.key,
    required this.icono,
    required this.color,
    required this.titulo,
    required this.texto,
    this.nota,
    required this.botones,
  });

  static Future<T?> mostrar<T>(BuildContext context, PantallaResultado<T> p) =>
      Navigator.push<T>(context, MaterialPageRoute(builder: (_) => p));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(elevation: 0, backgroundColor: Colors.transparent),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 24),
          child: Column(children: [
            const Spacer(),
            Icon(icono, size: 88, color: color),
            const SizedBox(height: 20),
            Text(titulo, textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            const SizedBox(height: 14),
            Text(texto, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, height: 1.4)),
            if (nota != null) ...[
              const SizedBox(height: 16),
              Text(nota!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Colors.grey, height: 1.4)),
            ],
            const Spacer(),
            for (final (t, v, principal) in botones)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: SizedBox(
                  width: double.infinity,
                  child: principal
                      ? ElevatedButton(
                          onPressed: () => Navigator.pop(context, v),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF78BF32),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                          ),
                          child: Text(t, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        )
                      : OutlinedButton(
                          onPressed: () => Navigator.pop(context, v),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF78BF32),
                            side: const BorderSide(color: Color(0xFF78BF32)),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                          ),
                          child: Text(t, style: const TextStyle(fontSize: 15)),
                        ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
