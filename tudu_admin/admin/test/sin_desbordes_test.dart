import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:admin/screens/contact_violations_screen.dart';
import 'package:admin/screens/coupons_screen.dart';
import 'package:admin/screens/dashboard_screen.dart';
import 'package:admin/screens/directory_screen.dart';
import 'package:admin/screens/kyc_review_screen.dart';
import 'package:admin/screens/login_screen.dart';
import 'package:admin/screens/money_screen.dart';
import 'package:admin/screens/onboarding_screen.dart';
import 'package:admin/screens/photo_change_requests_screen.dart';
import 'package:admin/screens/profile_changes_review_screen.dart';
import 'package:admin/screens/services_catalog_screen.dart';
import 'package:admin/screens/services_review_screen.dart';
import 'package:admin/screens/support_admin_screen.dart';

import 'fuentes_reales.dart';

/// Ninguna pantalla del panel puede mostrar la franja de desbordamiento, ni
/// en el teléfono más pequeño (320×568) ni con letra grande (135%).
final _pantallas = <String, Widget Function()>{
  'Onboarding': () => const OnboardingScreen(),
  'Login': () => const LoginScreen(),
  'Dashboard': () => const DashboardScreen(),
  'Directorio clientes': () => const DirectoryScreen(aliados: false),
  'Directorio aliados': () => const DirectoryScreen(aliados: true),
  'Fotos': () => const PhotoChangeRequestsScreen(),
  'Cupones': () => const CouponsScreen(),
  'Catálogo': () => const ServiciosCatalogoScreen(),
  'KYC': () => const Scaffold(body: KycReviewScreen()),
  'Cambios de perfil': () => const Scaffold(body: CambiosPerfilReviewScreen()),
  'Servicios por revisar': () => const Scaffold(body: ServiciosReviewScreen()),
  'Contacto bloqueado': () => const Scaffold(body: ContactViolationsScreen()),
  'Dinero': () => const Scaffold(body: MoneyScreen()),
  'Soporte': () => const SupportAdminScreen(),
};

const _escenarios = <String, (Size, double)>{
  'SE': (Size(320, 568), 1.0),
  'letra grande': (Size(375, 667), 1.35),
};

void main() {
  setUpAll(cargarFuentesReales);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final e in _escenarios.entries) {
    for (final p in _pantallas.entries) {
      testWidgets('${p.key} · ${e.key}', (tester) async {
        tester.view.physicalSize = e.value.$1 * 3;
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

        await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(e.value.$2)),
            child: child!,
          ),
          home: p.value(),
        ));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
        FlutterError.onError = anterior;

        expect(errores, isEmpty, reason: errores.toSet().join('\n'));
      });
    }
  }
}
