import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../screens/login_screen.dart';
import '../services/api.dart';
import '../services/session_service.dart';
import 'avisos.dart';

/// Eliminar la cuenta del aliado: lo exigen Apple, Google Play y Meta, y es un
/// derecho del titular (Ley 1581). Pide confirmación; el servidor decide si se
/// puede (con un trabajo en curso o dinero por recibir, no).
Future<void> eliminarCuentaAliado(BuildContext context) async {
  final sesion = Provider.of<SessionService>(context, listen: false);
  final email = sesion.userEmail;
  if (email == null) return;

  final confirmado = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.white,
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
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.black87)),
          const SizedBox(height: 10),
          Text(ctx.tr('delete_account_body'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, height: 1.4, color: Color(0xFF666666))),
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
            child: Text(ctx.tr('cancel'), style: const TextStyle(color: Color(0xFF666666))),
          ),
        ]),
      ),
    ),
  );
  if (confirmado != true || !context.mounted) return;

  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: CircularProgressIndicator()),
  );
  try {
    await Api.delete('/allies/$email');
    await sesion.clearAllSessionData();
    if (!context.mounted) return;
    Navigator.of(context).pop();
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.tr('delete_account_done')), backgroundColor: AvisoColor.exito),
    );
  } catch (e) {
    if (!context.mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(e is ApiException ? e.message : context.tr('connection_error')),
      backgroundColor: AvisoColor.error,
    ));
  }
}
