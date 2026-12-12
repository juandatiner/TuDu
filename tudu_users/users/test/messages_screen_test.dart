import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:users/l10n/app_localizations.dart';
import 'package:users/providers/theme_provider.dart';
import 'package:users/screens/messages_screen.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Mensajes sin conversaciones invita a buscar aliados',
      (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: const MaterialApp(
          locale: Locale('es'),
          supportedLocales: [Locale('es'), Locale('en')],
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: MessagesScreen(userEmail: 'a@b.co'),
        ),
      ),
    );
    // La lista se pide al backend; en el test la petición falla y queda el
    // estado vacío.
    await tester.pumpAndSettle();

    // Se puede entrar: título, estado vacío y botón para buscar aliados.
    expect(find.text('Aún no tienes conversaciones'), findsOneWidget);
    expect(find.text('Buscar aliados'), findsOneWidget);

    // La pestaña Mensajes queda marcada en la barra inferior.
    final barra = tester.widget<BottomNavigationBar>(
        find.byType(BottomNavigationBar));
    expect(barra.currentIndex, 1);
  });
}
