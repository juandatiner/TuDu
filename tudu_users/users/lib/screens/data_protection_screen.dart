import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../l10n/app_localizations.dart';
import '../providers/language_provider.dart';
import '../services/api.dart';
import '../services/auth_store.dart';
import '../services/session_service.dart';
import '../services/user_api.dart';
import '../widgets/avisos.dart';
import 'login_screen.dart';

class DataProtectionScreen extends StatefulWidget {
  const DataProtectionScreen({super.key});

  @override
  State<DataProtectionScreen> createState() => _DataProtectionScreenState();
}

class _DataProtectionScreenState extends State<DataProtectionScreen> {
  bool _eliminando = false;

  /// Eliminar la cuenta: lo exigen Apple, Google Play y Meta, y es un derecho
  /// del titular (Ley 1581). Se pide confirmación y el servidor decide si se
  /// puede (con un servicio en curso no).
  Future<void> _eliminarCuenta() async {
    final sesion = Provider.of<SessionService>(context, listen: false);
    final tema = Provider.of<ThemeProvider>(context, listen: false);
    final idioma = Provider.of<LanguageProvider>(context, listen: false);
    final email = sesion.userEmail;
    if (email == null) return;

    final confirmado = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: tema.cardBgColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: AvisoColor.error.withValues(alpha: 0.10), shape: BoxShape.circle),
              child: const Icon(Icons.delete_forever_rounded, color: AvisoColor.error, size: 30),
            ),
            const SizedBox(height: 16),
            Text(ctx.tr('delete_account_title'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: tema.textColor)),
            const SizedBox(height: 10),
            Text(ctx.tr('delete_account_body'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, height: 1.4, color: tema.secondaryTextColor)),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AvisoColor.error,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(ctx.tr('delete_account_confirm'), style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.tr('cancel'), style: TextStyle(color: tema.secondaryTextColor)),
            ),
          ]),
        ),
      ),
    );
    if (confirmado != true || !mounted) return;

    setState(() => _eliminando = true);
    try {
      await PerfilService.eliminarCuenta(email);
      await sesion.clearAllSessionData();
      await AuthStore.clear();
      tema.clearUser();
      idioma.clearUser();
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('delete_account_done')), backgroundColor: AvisoColor.exito),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _eliminando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e is ApiException ? e.message : context.tr('otp_connection_error')),
        backgroundColor: AvisoColor.error,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    final loc = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: themeProvider.scaffoldBgColor,
      appBar: AppBar(
        backgroundColor: themeProvider.cardBgColor,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFF78BF32)),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          loc.translate('data_protection'),
          style: TextStyle(
            color: themeProvider.textColor,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 24),

                // Contenido de protección de datos
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: themeProvider.cardBgColor,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: themeProvider.shadowColor,
                        spreadRadius: 1,
                        blurRadius: 2,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        loc.translate('data_protection_policy'),
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: themeProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        loc.translate('data_collection_title'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF78BF32),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        loc.translate('data_collection_text'),
                        style: TextStyle(
                          fontSize: 14,
                          color: themeProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        loc.translate('data_usage_title'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF78BF32),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        loc.translate('data_usage_text'),
                        style: TextStyle(
                          fontSize: 14,
                          color: themeProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        loc.translate('data_sharing_title'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF78BF32),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        loc.translate('data_sharing_text'),
                        style: TextStyle(
                          fontSize: 14,
                          color: themeProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        loc.translate('data_security_title'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF78BF32),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        loc.translate('data_security_text'),
                        style: TextStyle(
                          fontSize: 14,
                          color: themeProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        loc.translate('data_rights_title'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF78BF32),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        loc.translate('data_rights_text'),
                        style: TextStyle(
                          fontSize: 14,
                          color: themeProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        loc.translate('data_cookies_title'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF78BF32),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        loc.translate('data_cookies_text'),
                        style: TextStyle(
                          fontSize: 14,
                          color: themeProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        loc.translate('data_contact_title'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF78BF32),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        loc.translate('data_contact_text'),
                        style: TextStyle(
                          fontSize: 14,
                          color: themeProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        loc.translate('data_last_update'),
                        style: TextStyle(
                          fontSize: 12,
                          color: themeProvider.secondaryTextColor,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AvisoColor.error,
                      side: BorderSide(color: AvisoColor.error.withValues(alpha: 0.5)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                    ),
                    onPressed: _eliminando ? null : _eliminarCuenta,
                    icon: _eliminando
                        ? const SizedBox(
                            width: 18, height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: AvisoColor.error))
                        : const Icon(Icons.delete_outline_rounded),
                    label: Text(loc.translate('delete_account'),
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
