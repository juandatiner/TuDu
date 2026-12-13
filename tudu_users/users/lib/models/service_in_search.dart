class ServiceInSearch {
  final int id;
  final String title;
  final String description;
  final int timeQuantity;
  final String timeUnit;
  final String budget;
  final String workerInfo;
  final bool assigned;

  /// Aliado que tomó el servicio (null mientras nadie lo toma).
  final String? allyEmail;
  final String status;
  final String createdAt;

  /// Precio acordado por chat (lo que paga el cliente, sin la tarifa).
  final int? priceGross;
  final int? paidTotal;
  final DateTime? dueAt;
  final DateTime? paidAt;
  final DateTime? deliveredAt;

  /// "Retrasado" no se guarda: es EN PROCESO con la entrega vencida.
  String get effectiveStatus =>
      status == 'EN PROCESO' && dueAt != null && dueAt!.isBefore(DateTime.now()) ? 'RETRASADO' : status;

  ServiceInSearch({
    required this.id,
    required this.title,
    required this.description,
    required this.timeQuantity,
    required this.timeUnit,
    required this.budget,
    required this.workerInfo,
    required this.assigned,
    this.allyEmail,
    required this.status,
    required this.createdAt,
    this.priceGross,
    this.paidTotal,
    this.dueAt,
    this.paidAt,
    this.deliveredAt,
  });

  /// Formatea un número con separadores de miles (comas) y redondea a centenas
  static String _formatBudget(String budget) {
    // Eliminar comas y puntos existentes
    final numericValue = budget.replaceAll(',', '').replaceAll('.', '');
    if (numericValue.isEmpty) return budget;

    final number = double.tryParse(numericValue);
    if (number == null) return budget;

    // Redondear a centenas (últimos 2 dígitos a 0)
    final roundedNumber = (number / 100).round() * 100;

    // Separador de miles con punto, como se escribe en Colombia ($85.000)
    return roundedNumber.toStringAsFixed(0).replaceAllMapped(
          RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
          (match) => '${match[1]}.',
        );
  }

  /// Fecha de publicación en la hora del teléfono ("12 dic 2026"). El servidor
  /// guarda UTC: cortar el texto daba el día siguiente en la noche colombiana.
  String get fechaPublicacion {
    final f = DateTime.tryParse(createdAt)?.toLocal();
    if (f == null) return createdAt.length >= 10 ? createdAt.substring(0, 10) : createdAt;
    const meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
    return '${f.day} ${meses[f.month - 1]} ${f.year}';
  }

  factory ServiceInSearch.fromJson(Map<String, dynamic> json) {
    return ServiceInSearch(
      id: json['id'],
      title: json['title'] ?? '',
      // Los servicios acordados por chat no traen presupuesto ni duración:
      // el precio va en price_gross y la entrega en due_at.
      description: json['description'] ?? '',
      timeQuantity: json['time_quantity'] ?? 0,
      timeUnit: json['time_unit'] ?? '',
      budget: _formatBudget((json['price_gross'] ?? json['budget'])?.toString() ?? '0'),
      workerInfo: json['worker_info'] ?? '',
      assigned: json['assigned'] == 1,
      allyEmail: json['ally_email'],
      status: json['status'] ??
          (json['assigned'] == 1 ? 'En Proceso' : 'En Espera'),
      createdAt: json['created_at'],
      priceGross: json['price_gross'],
      paidTotal: json['paid_total'],
      dueAt: DateTime.tryParse(json['due_at'] ?? '')?.toLocal(),
      paidAt: DateTime.tryParse(json['paid_at'] ?? '')?.toLocal(),
      deliveredAt: DateTime.tryParse(json['delivered_at'] ?? '')?.toLocal(),
    );
  }
}
