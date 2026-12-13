import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fuentes_reales.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:users/l10n/app_localizations.dart';
import 'package:users/models/service.dart';
import 'package:users/models/service_in_search.dart';
import 'package:users/providers/language_provider.dart';
import 'package:users/providers/theme_provider.dart';
import 'package:users/providers/user_avatar_provider.dart';
import 'package:users/services/session_service.dart';
import 'package:users/screens/all_services_screen.dart';
import 'package:users/screens/allies_by_service_screen.dart';
import 'package:users/screens/appearance_screen.dart';
import 'package:users/screens/categories_screen.dart';
import 'package:users/screens/category_offers_screen.dart';
import 'package:users/screens/chat_screen.dart';
import 'package:users/screens/checkout_screen.dart';
import 'package:users/screens/data_protection_screen.dart';
import 'package:users/screens/kyc_verification_screen.dart';
import 'package:users/screens/language_screen.dart';
import 'package:users/screens/login_screen.dart';
import 'package:users/screens/messages_screen.dart';
import 'package:users/screens/onboarding_screen.dart';
import 'package:users/screens/otp_screen.dart';
import 'package:users/screens/profile_screen.dart';
import 'package:users/screens/publish_service_screen.dart';
import 'package:users/screens/receipt_screen.dart';
import 'package:users/screens/registration_screen.dart';
import 'package:users/screens/search_screen.dart';
import 'package:users/screens/service_detail_screen.dart';
import 'package:users/screens/support_screen.dart';
import 'package:users/screens/terms_and_conditions_screen.dart';
import 'package:users/screens/user_addresses_screen.dart';
import 'package:users/screens/user_cards_screen.dart';
import 'package:users/screens/user_personal_data_screen.dart';
import 'package:users/screens/user_services_screen.dart';
import 'package:users/screens/verification_success_screen.dart';

/// Ninguna pantalla puede mostrar la franja amarilla y negra de
/// desbordamiento ("A RenderFlex overflowed by N pixels").
///
/// Cada pantalla se dibuja en el teléfono más pequeño que soportamos
/// (iPhone SE, 320×568) y en uno mediano con letra grande (accesibilidad al
/// 135%), en español y en inglés. El backend no responde en los tests, así
/// que se ven los estados de carga, vacío y error, que es donde más se
/// rompen los textos largos.
const _correo = 'persona.con.correo.bastante.largo@ejemplo.com.co';

final _servicio = ServiceInSearch(
  id: 1,
  title: 'Reparación de humedad en el techo del baño principal y pintura',
  description: 'Hay una mancha de humedad grande en el techo del baño. ' * 4,
  timeQuantity: 3,
  timeUnit: 'días',
  budget: '1,250,000',
  workerInfo: 'Tercer piso sin ascensor',
  assigned: true,
  allyEmail: 'aliado@ejemplo.com',
  status: 'EN PROCESO',
  createdAt: DateTime.now().toIso8601String(),
  priceGross: 1250000,
  dueAt: DateTime.now().add(const Duration(days: 2)),
);

final _pantallas = <String, Widget Function()>{
  'Onboarding': () => const OnboardingScreen(),
  'Login': () => const LoginScreen(),
  'OTP': () => const OtpScreen(email: _correo),
  'Registro': () => const RegistrationScreen(email: _correo),
  'Verificación exitosa': () => const VerificationSuccessScreen(email: _correo),
  'Verificación exitosa (cuenta vinculada)': () =>
      const VerificationSuccessScreen(email: _correo, cuentaVinculada: true, isAfterRegistration: true),
  'Categorías': () => const CategoriesScreen(),
  'Ofertas de categoría': () => const CategoryOffersScreen(categoryId: 1, categoryName: 'Aire acondicionado y refrigeración'),
  'Todos los servicios': () => AllServicesScreen(
        services: [for (var i = 0; i < 6; i++) Service(id: i, name: 'Mantenimiento de aire acondicionado $i')],
        userEmail: _correo,
      ),
  'Aliados por servicio': () =>
      AlliesByServiceScreen(service: Service(id: 1, name: 'Mantenimiento de aire acondicionado y refrigeración')),
  'Buscar': () => const SearchScreen(userEmail: _correo),
  'Publicar servicio': () => const PublishServiceScreen(userEmail: _correo),
  'Mis servicios': () => const UserServicesScreen(userEmail: _correo),
  'Detalle de servicio': () => ServiceDetailScreen(service: _servicio, userEmail: _correo),
  'Checkout': () => const CheckoutScreen(servicioId: 1, titulo: 'Reparación de humedad en el techo del baño principal'),
  'Recibo': () => const ReceiptScreen(servicioId: 1),
  'Mensajes': () => const MessagesScreen(userEmail: _correo),
  'Chat': () => const ChatScreen(chatId: 1, nombre: 'Juan Sebastián Rodríguez Montoya', userEmail: _correo),
  'Perfil': () => const ProfileScreen(userEmail: _correo),
  'Mis datos': () => const MyDataScreen(userEmail: _correo),
  'Direcciones': () => const UserAddressesScreen(userEmail: _correo),
  'Tarjetas': () => const MyCardsScreen(userEmail: _correo),
  'KYC': () => const KycVerificationScreen(email: _correo),
  'Apariencia': () => const AppearanceScreen(),
  'Idioma': () => const LanguageScreen(),
  'Protección de datos': () => const DataProtectionScreen(),
  'Soporte': () => const SupportScreen(),
  'Términos': () => const TermsAndConditionsScreen(),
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
      // ignore: avoid_print
      print('\n=== DESBORDES ===\n${problemas.join('\n')}');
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
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ChangeNotifierProvider(create: (_) => LanguageProvider()),
            ChangeNotifierProvider(create: (_) => SessionService()),
            ChangeNotifierProvider(create: (_) => UserAvatarProvider()),
          ],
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
        // Desmontar antes de terminar: cancela temporizadores y sockets.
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
