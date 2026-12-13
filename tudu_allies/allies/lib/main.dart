import 'package:flutter/material.dart';
import 'widgets/avisos.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'l10n/app_localizations.dart';
import 'screens/onboarding_screen.dart';
import 'services/auth_store.dart';
import 'services/session_service.dart';

/// `runWithClient` hace que todas las llamadas de `package:http` de la app pasen
/// por el cliente que añade el `Authorization: Bearer`.
///
/// El arranque entero va dentro de la zona, `ensureInitialized()` incluido, para
/// no provocar el aviso de "Zone mismatch" de Flutter.
void main() {
  http.runWithClient(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      // El token debe estar en memoria antes de la primera petición.
      await AuthStore.load();

      runApp(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => SessionService()),
          ],
          child: const MyApp(),
        ),
      );
    },
    () => AuthenticatedClient(),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TuDu Aliados',
      debugShowCheckedModeBanner: false,
      // Mismo tema que la app de usuarios (modo claro): fondo, tarjetas,
      // barras superiores, campos y botones. Así las dos se ven de la misma
      // familia; el azul de aliados solo va en la barra inferior y el sello.
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF4F2F2),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF78BF32),
          brightness: Brightness.light,
        ).copyWith(primary: const Color(0xFF78BF32)),
        cardColor: Colors.white,
        dividerColor: Colors.grey.withValues(alpha: 0.2),
        snackBarTheme: temaAvisos,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          foregroundColor: Colors.black,
          elevation: 0,
          centerTitle: true,
          iconTheme: IconThemeData(color: Color(0xFF78BF32)),
          titleTextStyle: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.black),
        ),
        // Misma flecha de volver en todas las pantallas (la de usuarios).
        actionIconTheme: ActionIconThemeData(
          backButtonIconBuilder: (_) => const Icon(Icons.arrow_back, color: Color(0xFF78BF32)),
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(color: Color(0xFF78BF32)),
        inputDecorationTheme: InputDecorationTheme(
          fillColor: Colors.white,
          filled: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.grey.withValues(alpha: 0.3)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF78BF32), width: 2),
          ),
          // El rojo del error debe ganarle al verde de foco.
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFF44336), width: 2),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFF44336), width: 2),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF78BF32),
            foregroundColor: Colors.white,
          ),
        ),
      ),
      // El idioma sale del dispositivo: antes estaba fijado a español y en un
      // teléfono en inglés igual salía todo en español.
      supportedLocales: const [
        Locale('es'),
        Locale('en'),
      ],
      localeResolutionCallback: (deviceLocale, supported) {
        final idioma = deviceLocale?.languageCode;
        return idioma == 'en' ? const Locale('en') : const Locale('es');
      },
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const OnboardingScreen(),
    );
  }
}
