import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fuentes_reales.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:allies/l10n/app_localizations.dart';
import 'package:allies/services/session_service.dart';
import 'package:allies/screens/ally_business_profile_screen.dart';
import 'package:allies/screens/ally_personal_data_screen.dart';
import 'package:allies/screens/ally_profile_setup_screen.dart';
import 'package:allies/screens/chat_screen.dart';
import 'package:allies/screens/home_screen.dart';
import 'package:allies/screens/kyc_verification_screen.dart';
import 'package:allies/screens/login_screen.dart';
import 'package:allies/screens/onboarding_screen.dart';
import 'package:allies/screens/otp_screen.dart';
import 'package:allies/screens/ratings_screen.dart';
import 'package:allies/screens/registration_screen.dart';
import 'package:allies/screens/service_fix_screen.dart';
import 'package:allies/screens/service_setup_screen.dart';
import 'package:allies/screens/support_screen.dart';
import 'package:allies/screens/verification_success_screen.dart';
import 'package:allies/screens/wallet_screen.dart';
import 'package:allies/screens/work_zone_screen.dart';

/// Ninguna pantalla de aliados puede mostrar la franja de desbordamiento,
/// ni en el teléfono más pequeño (320×568) ni con letra grande (135%).
const _correo = 'persona.con.correo.bastante.largo@ejemplo.com.co';
final _cambios = ValueNotifier<int>(0);

final _pantallas = <String, Widget Function()>{
  'Onboarding': () => const OnboardingScreen(),
  'Login': () => const LoginScreen(),
  'OTP': () => const OtpScreen(email: _correo),
  'Registro': () => const RegistrationScreen(email: _correo),
  'Verificación exitosa': () => const VerificationSuccessScreen(email: _correo),
  'Perfil inicial': () => const AllyProfileSetupScreen(email: _correo),
  'Configurar servicio': () => const ServiceSetupScreen(email: _correo),
  'Corregir servicio': () => const ServiceFixScreen(
        email: _correo,
        servicio: {
          'id': 1,
          'name': 'Mantenimiento de aire acondicionado y refrigeración industrial',
          'description': 'Descripción larga del servicio que ofrece el aliado.',
          'review_status': 'rejected',
          'admin_note': 'La descripción no explica qué incluye el servicio ni cuánto tarda en hacerse.',
          'rejected_fields': ['name', 'description', 'portfolio'],
        },
      ),
  'KYC': () => const KycVerificationScreen(email: _correo),
  'Inicio (en revisión)': () => const AllyHomeScreen(allyEmail: _correo),
  'Inicio (aprobado)': () => const AllyHomeScreen(allyEmail: _correo, kycStatus: 'approved'),
  'Chat': () => ChatScreen(chatId: 1, nombre: 'Juan Sebastián Rodríguez Montoya', cambios: _cambios),
  'Mis datos': () => const AllyPersonalDataScreen(email: _correo),
  'Perfil comercial': () => const AllyBusinessProfileScreen(email: _correo),
  'Calificaciones': () => const RatingsScreen(),
  'Billetera': () => const WalletScreen(),
  'Zona de trabajo': () => const WorkZoneScreen(),
  'Soporte': () => const SupportScreen(),
};

class _Escenario {
  final String nombre;
  final Size tamano;
  final double letra;
  final Locale idioma;
  const _Escenario(this.nombre, this.tamano, this.letra, this.idioma);
}

const _escenarios = [
  _Escenario('SE es', Size(320, 568), 1.0, Locale('es')),
  _Escenario('SE en', Size(320, 568), 1.0, Locale('en')),
  _Escenario('letra grande', Size(375, 667), 1.35, Locale('es')),
];

void main() {
  setUpAll(cargarFuentesReales);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final problemas = <String>[];
  tearDownAll(() {
    if (problemas.isNotEmpty) {
      debugPrint('\n=== DESBORDES ===\n${problemas.join('\n')}');
    }
  });

  for (final e in _escenarios) {
    for (final p in _pantallas.entries) {
      testWidgets('${p.key} · ${e.nombre}', (tester) async {
        tester.view.physicalSize = e.tamano * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        final errores = <String>[];
        final anterior = FlutterError.onError;
        FlutterError.onError = (d) {
          final t = d.exceptionAsString();
          if (t.contains('overflowed')) {
            final linea = d.toString().split('\n').firstWhere(
                  (l) => l.contains('lib/') && l.contains('.dart'),
                  orElse: () => '',
                );
            errores.add('${t.split('\n').first} ${linea.trim()}');
          }
        };

        await tester.pumpWidget(MultiProvider(
          providers: [ChangeNotifierProvider(create: (_) => SessionService())],
          child: MaterialApp(
            locale: e.idioma,
            supportedLocales: const [Locale('es'), Locale('en')],
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(e.letra)),
              child: child!,
            ),
            home: p.value(),
          ),
        ));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
        FlutterError.onError = anterior;

        if (errores.isNotEmpty) {
          problemas.add('${p.key} · ${e.nombre}: ${errores.toSet().join(' | ')}');
        }
        expect(errores, isEmpty, reason: errores.toSet().join('\n'));
      });
    }
  }
}
