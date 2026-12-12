import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../providers/theme_provider.dart';
import '../services/api.dart';
import '../services/chat_api.dart' show formatoPesos;
import '../services/payments_api.dart';
import '../services/session_service.dart';
import '../widgets/avisos.dart';
import 'user_cards_screen.dart';

/// Pago de un servicio acordado (mockup "Resumen de tu pago" + estados del
/// pago). El cliente ve el precio del servicio, la tarifa de servicio y el
/// total con impuestos incluidos; la comisión de tudu no se ve.
class CheckoutScreen extends StatefulWidget {
  final int servicioId;
  final String titulo;

  const CheckoutScreen({super.key, required this.servicioId, required this.titulo});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  Map<String, dynamic>? _resumen;
  List<Map<String, dynamic>> _tarjetas = [];
  Map<String, dynamic>? _elegida;
  int _cuotas = 1;
  bool _cargando = true;
  bool _pagando = false;
  String? _resultado; // approved | pending | rejected

  static const _opcionesCuotas = [1, 2, 3, 6, 9, 12, 24, 36];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final res = await Future.wait([PagosApi.resumen(widget.servicioId), PagosApi.tarjetas()]);
      if (!mounted) return;
      setState(() {
        _resumen = res[0] as Map<String, dynamic>;
        _tarjetas = List<Map<String, dynamic>>.from(res[1] as List);
        _elegida = _tarjetas.isNotEmpty ? _tarjetas.first : null;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargando = false);
      _aviso('$e', AvisoColor.error);
    }
  }

  void _aviso(String m, Color c) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), backgroundColor: c));

  Future<void> _agregarTarjeta() async {
    final email = Provider.of<SessionService>(context, listen: false).userEmail ?? '';
    await Navigator.push(context, MaterialPageRoute(builder: (_) => MyCardsScreen(userEmail: email)));
    _cargar();
  }

  Future<void> _pagar() async {
    final t = _elegida;
    if (t == null) return;
    final c = TextEditingController();
    final cvv = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${ctx.tr('card_cvv_title')} •••• ${t['last_four']}'),
        content: TextField(
          controller: c,
          autofocus: true,
          obscureText: true,
          maxLength: 4,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'CVV', helperText: ctx.tr('card_cvv_not_saved')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('back'))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, c.text.length >= 3 ? c.text : null),
            child: Text(ctx.tr('confirm_payment'), style: const TextStyle(color: ThemeProvider.primaryColor)),
          ),
        ],
      ),
    );
    if (cvv == null) return;
    setState(() => _pagando = true);
    try {
      final r = await PagosApi.pagar(
        servicioId: widget.servicioId,
        tarjeta: t,
        cvv: cvv,
        cuotas: t['type'] == 'credit_card' ? _cuotas : 1,
      );
      if (mounted) setState(() => _resultado = r['status'] as String?);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _resultado = 'rejected');
        debugPrint('Pago rechazado: ${e.code} ${e.message}');
      }
    } finally {
      if (mounted) setState(() => _pagando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Provider.of<ThemeProvider>(context);
    return PopScope(
      canPop: _resultado == null || _resultado == 'rejected',
      child: Scaffold(
        backgroundColor: tema.scaffoldBgColor,
        appBar: AppBar(
          backgroundColor: tema.cardBgColor,
          elevation: 0,
          automaticallyImplyLeading: _resultado == null,
          iconTheme: const IconThemeData(color: ThemeProvider.primaryColor),
          centerTitle: true,
          title: Text(context.tr('payment_summary'),
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: tema.textColor)),
        ),
        body: SafeArea(
          child: _cargando
              ? const Center(child: CircularProgressIndicator())
              : _resultado != null
                  ? _estado(tema)
                  : _resumen == null
                      ? Center(child: Text(context.tr('not_payable'), style: TextStyle(color: tema.secondaryTextColor)))
                      : _formulario(tema),
        ),
      ),
    );
  }

  Widget _fila(String k, int v, ThemeProvider tema, {bool total = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(
            child: Text(k,
                style: TextStyle(
                    fontSize: total ? 18 : 15,
                    fontWeight: total ? FontWeight.bold : FontWeight.normal,
                    color: total ? tema.textColor : tema.secondaryTextColor)),
          ),
          Text(formatoPesos(v),
              style: TextStyle(fontSize: total ? 20 : 15, fontWeight: FontWeight.bold, color: tema.textColor)),
        ]),
      );

  Widget _formulario(ThemeProvider tema) {
    final r = _resumen!;
    final total = (r['total'] as num).toInt();
    final credito = _elegida?['type'] == 'credit_card';
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(widget.titulo, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: tema.textColor)),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: tema.cardBgColor, borderRadius: BorderRadius.circular(16)),
        child: Column(children: [
          _fila(context.tr('service'), (r['service_price'] as num).toInt(), tema),
          _fila(context.tr('service_fee'), (r['service_fee'] as num).toInt(), tema),
          const Divider(),
          _fila(context.tr('total'), total, tema, total: true),
          Align(
            alignment: Alignment.centerRight,
            child: Text(context.tr('taxes_included'), style: TextStyle(fontSize: 12, color: tema.secondaryTextColor)),
          ),
        ]),
      ),
      const SizedBox(height: 20),
      Text(context.tr('pay_with'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: tema.textColor)),
      const SizedBox(height: 8),
      for (final t in _tarjetas)
        Card(
          color: tema.cardBgColor,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: _elegida == t ? ThemeProvider.primaryColor : Colors.transparent, width: 2),
          ),
          child: ListTile(
            onTap: () => setState(() => _elegida = t),
            leading: Icon(Icons.credit_card, color: _elegida == t ? ThemeProvider.primaryColor : tema.secondaryTextColor),
            title: Text('${(t['brand'] ?? '').toString().toUpperCase()} •••• ${t['last_four']}',
                style: TextStyle(color: tema.textColor)),
            subtitle: Text(
                '${t['type'] == 'debit_card' ? context.tr('debit') : context.tr('credit')}'
                '${t['issuer'] != null ? ' · ${t['issuer']}' : ''}',
                style: TextStyle(color: tema.secondaryTextColor)),
          ),
        ),
      TextButton.icon(
        onPressed: _agregarTarjeta,
        icon: const Icon(Icons.add, color: ThemeProvider.primaryColor),
        label: Text(context.tr('add_card'), style: const TextStyle(color: ThemeProvider.primaryColor)),
      ),
      if (credito) ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<int>(
          initialValue: _cuotas,
          decoration: InputDecoration(
            labelText: context.tr('installments'),
            helperText: context.tr('installments_interest_note'),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          items: [
            for (final n in _opcionesCuotas)
              DropdownMenuItem(value: n, child: Text('${n}x  ${formatoPesos((total / n).ceil())}')),
          ],
          onChanged: (v) => setState(() => _cuotas = v ?? 1),
        ),
      ],
      const SizedBox(height: 24),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: _elegida == null || _pagando ? null : _pagar,
          style: ElevatedButton.styleFrom(
            backgroundColor: ThemeProvider.primaryColor,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          ),
          child: _pagando
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text('${context.tr('confirm_payment')} ${formatoPesos(total)}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        ),
      ),
      const SizedBox(height: 12),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.lock_outline, size: 16, color: tema.secondaryTextColor),
        const SizedBox(width: 6),
        Flexible(
          child: Text(context.tr('payment_protected_note'),
              textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: tema.secondaryTextColor)),
        ),
      ]),
    ]);
  }

  /// Mockup: estado exitoso / en proceso / cancelado del pago.
  Widget _estado(ThemeProvider tema) {
    final datos = {
      'approved': (Icons.verified, ThemeProvider.primaryColor, 'payment_ok_title', 'payment_ok_body'),
      'pending': (Icons.hourglass_top, Colors.orange, 'payment_pending_title', 'payment_pending_body'),
      'rejected': (Icons.error_outline, Colors.red, 'payment_failed_title', 'payment_failed_body'),
    }[_resultado]!;
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(datos.$1, size: 84, color: datos.$2),
        const SizedBox(height: 20),
        Text(context.tr(datos.$3),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: tema.textColor)),
        const SizedBox(height: 12),
        Text(context.tr(datos.$4),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 15, height: 1.4, color: tema.secondaryTextColor)),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () => _resultado == 'rejected'
                ? setState(() => _resultado = null)
                : Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: ThemeProvider.primaryColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
            ),
            child: Text(context.tr(_resultado == 'rejected' ? 'try_again' : 'accept'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ),
      ]),
    );
  }
}
