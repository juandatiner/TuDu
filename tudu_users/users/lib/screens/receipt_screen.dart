import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../l10n/app_localizations.dart';
import '../services/api.dart';
import '../services/chat_api.dart' show formatoPesos;
import '../widgets/barra_tudu.dart';

/// Comprobante de pago: lo que pagó el cliente, nunca la comisión. Se puede
/// compartir o guardar como PDF.
class ReceiptScreen extends StatefulWidget {
  final int servicioId;
  const ReceiptScreen({super.key, required this.servicioId});

  @override
  State<ReceiptScreen> createState() => _ReceiptScreenState();
}

class _ReceiptScreenState extends State<ReceiptScreen> {
  static const _verde = Color(0xFF78BF32);
  Map<String, dynamic>? _r;
  String? _error;

  @override
  void initState() {
    super.initState();
    Api.get('/services-in-search/${widget.servicioId}/receipt').then((r) {
      if (mounted) setState(() => _r = Map<String, dynamic>.from(r));
    }).catchError((e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    });
  }

  String _metodo(String? m) => switch (m) {
        null => '-',
        'pse' => 'PSE',
        'efecty' => 'Efecty',
        _ => m.toUpperCase(),
      };

  List<(String, String)> _filas(BuildContext context) {
    final r = _r!;
    num n(String k) => (r[k] as num?) ?? 0;
    return [
      (context.tr('receipt_number'), '${r['receipt_number']}'),
      (context.tr('receipt_date'), DateFormat('d MMM yyyy, HH:mm').format(DateTime.parse(r['paid_at']).toLocal())),
      (context.tr('service'), '${r['title']}'),
      if (r['ally_name'] != null) (context.tr('receipt_ally'), '${r['ally_name']}'),
      (context.tr('receipt_method'), _metodo(r['method'])),
      if (r['operation'] != null) (context.tr('receipt_operation'), '${r['operation']}'),
      (context.tr('service'), formatoPesos(n('service_price').toInt())),
      (context.tr('service_fee'), formatoPesos(n('service_fee').toInt())),
      if (n('discount') > 0) (context.tr('discount'), '- ${formatoPesos(n('discount').toInt())}'),
      (context.tr('total'), formatoPesos(n('total').toInt())),
      if (n('refund_amount') > 0) (context.tr('receipt_refunded'), formatoPesos(n('refund_amount').toInt())),
    ];
  }

  Future<void> _compartir() async {
    final filas = _filas(context);
    final titulo = context.tr('receipt_title');
    final nota = context.tr('taxes_included');
    final doc = pw.Document();
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a5,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('tudu', style: pw.TextStyle(fontSize: 28, fontWeight: pw.FontWeight.bold, color: PdfColor.fromInt(0xFF78BF32))),
        pw.SizedBox(height: 6),
        pw.Text(titulo, style: const pw.TextStyle(fontSize: 16)),
        pw.Divider(),
        for (final (k, v) in filas)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 4),
            child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Text(k),
              pw.Flexible(child: pw.Text(v, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
            ]),
          ),
        pw.SizedBox(height: 8),
        pw.Text(nota, style: const pw.TextStyle(fontSize: 10)),
      ]),
    ));
    await Printing.sharePdf(bytes: await doc.save(), filename: '${_r!['receipt_number']}.pdf');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: barraTuDu(context, context.tr('receipt_title')),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : _r == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.all(20), children: [
                  const Icon(Icons.receipt_long, size: 56, color: _verde),
                  const SizedBox(height: 12),
                  for (final (k, v) in _filas(context))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Expanded(child: Text(k, style: const TextStyle(color: Colors.grey))),
                        Flexible(child: Text(v, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.bold))),
                      ]),
                    ),
                  Text(context.tr('taxes_included'), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 24),
                  ElevatedButton.icon(
                    onPressed: _compartir,
                    icon: const Icon(Icons.download),
                    label: Text(context.tr('receipt_download')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _verde,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                    ),
                  ),
                ]),
    );
  }
}
