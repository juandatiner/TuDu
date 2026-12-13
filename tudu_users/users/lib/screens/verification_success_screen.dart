import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'login_screen.dart';
import 'package:provider/provider.dart';
import 'dart:async';
import '../services/auth_api.dart';
import '../services/session_service.dart';
import 'registration_screen.dart';
import 'home_screen.dart';

class VerificationSuccessScreen extends StatefulWidget {
  final String email;
  final bool isAfterRegistration;

  /// Ya tenía cuenta con este correo y entró con Google: se avisa aquí mismo
  /// que quedó vinculada, en vez de con una barra de aviso.
  final bool cuentaVinculada;

  const VerificationSuccessScreen({
    super.key,
    required this.email,
    this.isAfterRegistration = false,
    this.cuentaVinculada = false,
  });

  @override
  State<VerificationSuccessScreen> createState() =>
      _VerificationSuccessScreenState();
}

class _VerificationSuccessScreenState extends State<VerificationSuccessScreen> {
  @override
  void initState() {
    super.initState();
    _registerSessionAndNavigate();
  }

  Future<void> _registerSessionAndNavigate() async {
    // Recién registrado: la fila ya existe, así que la sesión se puede guardar
    // y de acá se pasa a la app.
    if (widget.isAfterRegistration) {
      await _registrarSesion();
      _irA(() => HomeScreen(userEmail: widget.email));
      return;
    }

    // Viene del código del correo. Si la cuenta ya existe se abre la sesión y
    // entra; si no, esta pantalla es solo el "verificación exitosa" antes del
    // formulario — la sesión no se puede registrar todavía porque la fila del
    // usuario aún no existe.
    // Si la consulta falla no se asume "no existe": eso mandaba al registro
    // a alguien que ya tenía cuenta. Se reintenta y, si sigue fallando, se
    // vuelve al login con el motivo.
    bool? existe;
    for (var intento = 0; intento < 3 && existe == null; intento++) {
      try {
        existe = await AuthApi.existeUsuario(widget.email);
      } catch (_) {
        await Future.delayed(const Duration(seconds: 1));
      }
    }
    if (existe == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('otp_connection_error'))));
      Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => const LoginScreen()));
      return;
    }

    if (!mounted) return;

    if (existe) {
      await _registrarSesion();
      _irA(() => HomeScreen(userEmail: widget.email));
    } else {
      _irA(() => RegistrationScreen(email: widget.email));
    }
  }

  Future<void> _registrarSesion() async {
    final sessionService = Provider.of<SessionService>(context, listen: false);
    await sessionService.registerSession(widget.email);
  }

  /// Deja el visto verde en pantalla el tiempo suficiente para leerlo.
  void _irA(Widget Function() destino) {
    Timer(Duration(seconds: widget.cuentaVinculada ? 3 : 2), () {
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => destino()),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    // Desplazable y sin encogerse con el teclado: viniendo del login el
    // teclado puede seguir abierto, y con la tarjeta de "cuenta vinculada" o
    // letra grande la columna fija no cabía (franja de desbordamiento).
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Container(
        color: const Color(0xFFF4F2F2),
        child: SafeArea(
          child: LayoutBuilder(
              builder: (context, caja) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: caja.maxHeight),
                      child: Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text(
                              'Tu',
                              style: TextStyle(
                                fontFamily: 'TitanOne',
                                fontSize: 80,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF78BF32),
                                height: 0.8,
                              ),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Du',
                              style: TextStyle(
                                fontFamily: 'TitanOne',
                                fontSize: 80,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF78BF32),
                                height: 0.8,
                              ),
                            ),
                            const SizedBox(height: 40),
                            const Icon(
                              Icons.check_circle,
                              size: 100,
                              color: Color(0xFF78BF32),
                            ),
                            const SizedBox(height: 20),
                            Text(
                              context.tr('verification_success_title'),
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                                color: Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              context.tr('redirecting'),
                              style: TextStyle(
                                  fontSize: 16, color: Colors.black54),
                            ),
                            if (widget.cuentaVinculada) ...[
                              const SizedBox(height: 28),
                              Container(
                                margin:
                                    const EdgeInsets.symmetric(horizontal: 32),
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.grey.withValues(alpha: 0.2),
                                      spreadRadius: 1,
                                      blurRadius: 3,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Row(children: [
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF78BF32)
                                          .withValues(alpha: 0.12),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.link_rounded,
                                        color: Color(0xFF78BF32), size: 22),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                              context.tr('google_linked_title'),
                                              style: const TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.black87)),
                                          const SizedBox(height: 4),
                                          Text(context.tr('google_linked_body'),
                                              style: const TextStyle(
                                                  fontSize: 13,
                                                  color: Color(0xFF666666),
                                                  height: 1.35)),
                                        ]),
                                  ),
                                ]),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  )),
        ),
      ),
    );
  }
}
