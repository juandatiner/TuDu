import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import '../providers/theme_provider.dart';
import '../services/api.dart';
import '../services/chat_api.dart' show formatoPesos;
import '../services/payments_api.dart';
import '../services/session_service.dart';
import '../widgets/avisos.dart';
import 'user_cards_screen.dart';
import 'user_addresses_screen.dart';
import '../services/user_api.dart' show DireccionService;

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

  /// card | pse | efecty
  String _metodo = 'card';
  List<Map<String, dynamic>> _bancos = [];
  String? _banco;
  String _tipoPersona = 'individual';
  String _tipoDoc = 'CC';
  final _documento = TextEditingController();
  Map<String, dynamic>? _efectivo; // referencia y comprobante de Efecty
  final _cuponCtrl = TextEditingController();
  Map<String, dynamic>? _cupon; // { code, discount } ya validado

  // Dónde se hace el servicio: id de una dirección guardada, o 'virtual'.
  List<Map<String, dynamic>> _direcciones = [];
  Object? _lugar;
  bool _probandoCupon = false;

  static const _opcionesCuotas = [1, 2, 3, 6, 9, 12, 24, 36];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _cuponCtrl.dispose();
    _documento.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final email = Provider.of<SessionService>(context, listen: false).userEmail ?? '';
      final res = await Future.wait([
        PagosApi.resumen(widget.servicioId),
        PagosApi.tarjetas(),
        DireccionService.listar(email),
      ]);
      if (!mounted) return;
      setState(() {
        _resumen = res[0] as Map<String, dynamic>;
        _tarjetas = List<Map<String, dynamic>>.from(res[1] as List);
        _direcciones = List<Map<String, dynamic>>.from(res[2] as List);
        if (_resumen!['address_virtual'] == true) {
          _lugar = 'virtual';
        } else if (_lugar == null && _direcciones.length == 1) {
          _lugar = _direcciones.first['id'];
        }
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

  /// Fija en el servidor dónde se hace el servicio. Sin esto no se puede pagar.
  Future<bool> _asegurarLugar() async {
    if (_lugar == null) {
      _aviso(context.tr('service_place_required'), AvisoColor.alerta);
      return false;
    }
    try {
      await PagosApi.fijarDireccion(widget.servicioId,
          virtual: _lugar == 'virtual', direccionId: _lugar is int ? _lugar as int : null);
      return true;
    } on ApiException catch (e) {
      _aviso(e.message, AvisoColor.error);
      return false;
    }
  }

  Future<void> _agregarDireccion() async {
    final email = Provider.of<SessionService>(context, listen: false).userEmail ?? '';
    await Navigator.push(context, MaterialPageRoute(builder: (_) => UserAddressesScreen(userEmail: email)));
    _cargar();
  }

  Widget _campoLugar(ThemeProvider tema) {
    Widget opcion(Object valor, IconData icono, String titulo, String? sub) {
      final sel = _lugar == valor;
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _lugar = valor),
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: sel ? ThemeProvider.primaryColor.withValues(alpha: 0.08) : tema.cardBgColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: sel ? ThemeProvider.primaryColor : Colors.grey.withValues(alpha: 0.25)),
          ),
          child: Row(children: [
            Icon(icono, color: ThemeProvider.primaryColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(titulo, style: TextStyle(fontWeight: FontWeight.w600, color: tema.textColor)),
                if (sub != null && sub.isNotEmpty)
                  Text(sub, style: TextStyle(fontSize: 12, color: tema.secondaryTextColor)),
              ]),
            ),
            Icon(sel ? Icons.radio_button_checked : Icons.radio_button_off,
                color: sel ? ThemeProvider.primaryColor : tema.secondaryTextColor),
          ]),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(context.tr('service_place'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: tema.textColor)),
      const SizedBox(height: 4),
      Text(context.tr('service_place_hint'), style: TextStyle(fontSize: 12, color: tema.secondaryTextColor)),
      const SizedBox(height: 10),
      for (final d in _direcciones)
        opcion(
          d['id'] as Object,
          Icons.location_on_outlined,
          (d['address_name'] ?? '').toString(),
          [
            '${d['type_via'] ?? ''} ${d['number_principal'] ?? ''}'.trim(),
            d['city_name'],
          ].where((x) => x != null && x.toString().isNotEmpty).join(', '),
        ),
      opcion('virtual', Icons.videocam_outlined, context.tr('service_place_virtual'), null),
      TextButton.icon(
        onPressed: _agregarDireccion,
        icon: const Icon(Icons.add_location_alt_outlined, color: ThemeProvider.primaryColor),
        label: Text(context.tr('add_address'), style: const TextStyle(color: ThemeProvider.primaryColor)),
      ),
    ]);
  }

  Future<void> _pagar() async {
    final t = _elegida;
    if (t == null) return;
    if (!await _asegurarLugar()) return;
    if (!mounted) return;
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
        cupon: _cupon?['code'] as String?,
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

  Future<void> _aplicarCupon() async {
    final codigo = _cuponCtrl.text.trim().toUpperCase();
    if (codigo.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() => _probandoCupon = true);
    try {
      final c = await PagosApi.probarCupon(widget.servicioId, codigo);
      if (mounted) setState(() => _cupon = c);
    } on ApiException catch (e) {
      _aviso(e.message, AvisoColor.alerta);
    } finally {
      if (mounted) setState(() => _probandoCupon = false);
    }
  }

  Widget _campoCupon(ThemeProvider tema) {
    if (_cupon != null) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.local_offer, color: ThemeProvider.primaryColor),
        title: Text('${context.tr('coupon')} ${_cupon!['code']}', style: TextStyle(color: tema.textColor)),
        trailing: TextButton(
          onPressed: () => setState(() { _cupon = null; _cuponCtrl.clear(); }),
          child: Text(context.tr('remove'), style: const TextStyle(color: ThemeProvider.primaryColor)),
        ),
      );
    }
    return Row(children: [
      Expanded(
        child: TextField(
          controller: _cuponCtrl,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: context.tr('coupon_question'),
            prefixIcon: const Icon(Icons.local_offer_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            isDense: true,
          ),
          onSubmitted: (_) => _aplicarCupon(),
        ),
      ),
      const SizedBox(width: 8),
      TextButton(
        onPressed: _probandoCupon ? null : _aplicarCupon,
        child: _probandoCupon
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(context.tr('apply'), style: const TextStyle(color: ThemeProvider.primaryColor)),
      ),
    ]);
  }

  Future<void> _elegirMetodo(String m) async {
    setState(() => _metodo = m);
    if (m == 'pse' && _bancos.isEmpty) {
      try {
        final b = await PagosApi.bancosPse();
        if (mounted) setState(() => _bancos = b);
      } catch (e) {
        _aviso('$e', AvisoColor.error);
      }
    }
  }

  Future<void> _pagarSinTarjeta() async {
    if (_documento.text.trim().length < 5 || (_metodo == 'pse' && _banco == null)) {
      _aviso(context.tr('payment_fill_fields'), AvisoColor.alerta);
      return;
    }
    if (!await _asegurarLugar()) return;
    if (!mounted) return;
    setState(() => _pagando = true);
    try {
      final r = await PagosApi.pagarSinTarjeta(
        servicioId: widget.servicioId,
        metodo: _metodo,
        tipoDocumento: _tipoDoc,
        documento: _documento.text.trim(),
        bancoId: _banco,
        tipoPersona: _tipoPersona,
        cupon: _cupon?['code'] as String?,
      );
      if (!mounted) return;
      if (_metodo == 'pse' && r['redirect_url'] != null) {
        await launchUrl(Uri.parse(r['redirect_url']), mode: LaunchMode.externalApplication);
        if (mounted) setState(() => _resultado = 'pending');
      } else {
        setState(() {
          _efectivo = _metodo == 'efecty' ? r : null;
          _resultado = 'pending';
        });
      }
    } on ApiException catch (e) {
      _aviso(e.message, AvisoColor.error);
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
    final descuento = ((_cupon?['discount'] as num?) ?? 0).toInt();
    final total = (r['total'] as num).toInt() - descuento;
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
          if (descuento > 0) _fila(context.tr('discount'), -descuento, tema),
          const Divider(),
          _fila(context.tr('total'), total, tema, total: true),
          Align(
            alignment: Alignment.centerRight,
            child: Text(context.tr('taxes_included'), style: TextStyle(fontSize: 12, color: tema.secondaryTextColor)),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      _campoCupon(tema),
      const SizedBox(height: 20),
      _campoLugar(tema),
      const SizedBox(height: 20),
      Text(context.tr('pay_with'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: tema.textColor)),
      const SizedBox(height: 8),
      SegmentedButton<String>(
        segments: [
          ButtonSegment(value: 'card', icon: const Icon(Icons.credit_card), label: Text(context.tr('pay_card'))),
          const ButtonSegment(value: 'pse', icon: Icon(Icons.account_balance), label: Text('PSE')),
          ButtonSegment(value: 'efecty', icon: const Icon(Icons.payments_outlined), label: Text(context.tr('pay_cash'))),
        ],
        selected: {_metodo},
        onSelectionChanged: (v) => _elegirMetodo(v.first),
        style: SegmentedButton.styleFrom(selectedBackgroundColor: ThemeProvider.primaryColor.withValues(alpha: 0.18)),
      ),
      const SizedBox(height: 12),
      if (_metodo == 'card') ...[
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
      ] else ...[
        if (_metodo == 'pse') ...[
          DropdownButtonFormField<String>(
            initialValue: _banco,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr('bank'), border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
            items: [for (final b in _bancos) DropdownMenuItem(value: '${b['id']}', child: Text('${b['name']}'))],
            onChanged: (v) => setState(() => _banco = v),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _tipoPersona,
            decoration: InputDecoration(labelText: context.tr('person_type'), border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
            items: [
              DropdownMenuItem(value: 'individual', child: Text(context.tr('person_natural'))),
              DropdownMenuItem(value: 'association', child: Text(context.tr('person_legal'))),
            ],
            onChanged: (v) => setState(() => _tipoPersona = v ?? 'individual'),
          ),
          const SizedBox(height: 12),
        ],
        Row(children: [
          SizedBox(
            width: 100,
            child: DropdownButtonFormField<String>(
              initialValue: _tipoDoc,
              decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
              items: [for (final t in ['CC', 'CE', 'NIT', 'PAS']) DropdownMenuItem(value: t, child: Text(t))],
              onChanged: (v) => setState(() => _tipoDoc = v ?? 'CC'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _documento,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: context.tr('document_number'), border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Text(context.tr(_metodo == 'pse' ? 'pse_note' : 'cash_note'),
            style: TextStyle(fontSize: 12, color: tema.secondaryTextColor)),
      ],
      const SizedBox(height: 24),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: _pagando || (_metodo == 'card' && _elegida == null)
              ? null
              : (_metodo == 'card' ? _pagar : _pagarSinTarjeta),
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
        if (_efectivo != null) ...[
          const SizedBox(height: 20),
          Text('${context.tr('cash_reference')}: ${_efectivo!['reference'] ?? '-'}',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: tema.textColor)),
          if (_efectivo!['ticket_url'] != null)
            TextButton.icon(
              onPressed: () => launchUrl(Uri.parse(_efectivo!['ticket_url']), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.receipt_long, color: ThemeProvider.primaryColor),
              label: Text(context.tr('cash_view_ticket'), style: const TextStyle(color: ThemeProvider.primaryColor)),
            ),
        ],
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
