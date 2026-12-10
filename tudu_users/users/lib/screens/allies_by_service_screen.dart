import 'package:flutter/material.dart';
import '../models/service.dart';
import 'category_offers_screen.dart';

/// Pantalla de un servicio del catálogo: su descripción y los aliados
/// aprobados que lo ofrecen. Antes era un texto de relleno («Aquí se muestra
/// la información detallada…») con un botón Contratar que no hacía nada.
class AlliesByServiceScreen extends StatelessWidget {
  final Service service;

  const AlliesByServiceScreen({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    return CategoryOffersScreen(
      serviceId: service.id,
      categoryName: service.name,
      description: service.description,
    );
  }
}
