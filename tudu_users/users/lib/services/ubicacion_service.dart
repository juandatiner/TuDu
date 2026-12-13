import 'dart:ui' show Locale;
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

import 'api.dart';

/// Ciudad del cliente para filtrar aliados: primero la del GPS del celular
/// (precisión baja, solo para saber la ciudad), si no la de su primera
/// dirección guardada. Nunca se envía la ubicación exacta al servidor: solo
/// el nombre de la ciudad para buscarla en el catálogo.
class UbicacionService {
  static (int, String)? _cache;

  static Future<(int, String)?> ciudadActual() async {
    if (_cache != null) return _cache;
    _cache = await _desdeGps() ?? await _desdeDireccion();
    return _cache;
  }

  /// La elegida a mano reemplaza la detectada durante la sesión.
  static void fijar(int id, String nombre) => _cache = (id, nombre);

  static Future<(int, String)?> _desdeGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permiso = await Geolocator.checkPermission();
      if (permiso == LocationPermission.denied) permiso = await Geolocator.requestPermission();
      if (permiso == LocationPermission.denied || permiso == LocationPermission.deniedForever) return null;
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 8)),
      );
      final marcas = await Geocoding(locale: const Locale("es", "CO")).placemarkFromCoordinates(pos.latitude, pos.longitude);
      if (marcas.isEmpty) return null;
      final m = marcas.first;
      final nombre = (m.locality?.isNotEmpty == true ? m.locality : m.subAdministrativeArea) ?? '';
      if (nombre.isEmpty) return null;
      final r = await Api.get('/cities/resolve', query: {'name': nombre, 'department': m.administrativeArea ?? ''});
      return ((r['city_id'] as num).toInt(), r['city_name'] as String);
    } catch (_) {
      return null;
    }
  }

  static Future<(int, String)?> _desdeDireccion() async {
    try {
      final c = await Api.get('/my-city');
      final id = (c['city_id'] as num?)?.toInt();
      return id == null ? null : (id, c['city_name'] as String);
    } catch (_) {
      return null;
    }
  }
}
