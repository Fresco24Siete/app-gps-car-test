import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models/coordinate_point.dart';

class LocationPermissionResult {
  final bool granted;
  final String? errorMessage;

  const LocationPermissionResult({
    required this.granted,
    this.errorMessage,
  });
}

class LocationService {
  /// Verifica si los servicios de ubicación están activos y solicita permisos.
  Future<LocationPermissionResult> ensurePermissions() async {
    bool serviceEnabled;
    try {
      serviceEnabled = await Geolocator.isLocationServiceEnabled();
    } catch (e) {
      return LocationPermissionResult(
        granted: false,
        errorMessage: 'No se pudo verificar el servicio de GPS: $e',
      );
    }

    if (!serviceEnabled) {
      return const LocationPermissionResult(
        granted: false,
        errorMessage:
            'El GPS está desactivado. Activa la ubicación en tu dispositivo o usa el Modo Simulación.',
      );
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        return const LocationPermissionResult(
          granted: false,
          errorMessage:
              'Permiso de ubicación denegado. Concédelo para transmitir GPS real o usa el Modo Simulación.',
        );
      }
    }

    if (permission == LocationPermission.deniedForever) {
      return const LocationPermissionResult(
        granted: false,
        errorMessage:
            'Permiso de ubicación bloqueado permanentemente. Habilítalo en ajustes o usa el Modo Simulación.',
      );
    }

    return const LocationPermissionResult(granted: true);
  }

  /// Intervalo predeterminado de envío de coordenadas (15 segundos).
  static const Duration defaultInterval = Duration(seconds: 15);

  /// Stream real de coordenadas GPS usando geolocator, emitiendo cada [interval] (por defecto 15 s).
  Stream<CoordinatePoint> getRealLocationStream({
    Duration interval = defaultInterval,
  }) {
    const locationSettings = LocationSettings(
      accuracy: LocationAccuracy.high,
    );

    late StreamController<CoordinatePoint> controller;
    Timer? timer;
    bool isFetching = false;

    Future<void> emitCurrentPosition() async {
      if (controller.isClosed || isFetching) return;
      isFetching = true;
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: locationSettings,
        );
        if (!controller.isClosed) {
          controller.add(
            CoordinatePoint(
              lat: pos.latitude,
              lng: pos.longitude,
              speed: pos.speed < 0 ? 0.0 : pos.speed,
              heading: pos.heading < 0 ? 0.0 : pos.heading,
              timestamp: pos.timestamp.toUtc(),
            ),
          );
        }
      } catch (e) {
        if (!controller.isClosed) {
          controller.addError(e);
        }
      } finally {
        isFetching = false;
      }
    }

    controller = StreamController<CoordinatePoint>(
      onListen: () {
        emitCurrentPosition();
        timer = Timer.periodic(interval, (_) => emitCurrentPosition());
      },
      onCancel: () {
        timer?.cancel();
      },
    );

    return controller.stream;
  }

  /// Ruta de ejemplo en circuito por la Ciudad de México (Reforma - Chapultepec - Roma - Centro).
  static const List<LatLng> _simulationWaypoints = [
    LatLng(19.4270, -99.1677), // Ángel de la Independencia
    LatLng(19.4255, -99.1725), // Diana Cazadora
    LatLng(19.4232, -99.1782), // Estela de Luz / Entrada Chapultepec
    LatLng(19.4192, -99.1765), // Av. Sonora / Condesa
    LatLng(19.4148, -99.1715), // Parque México
    LatLng(19.4162, -99.1632), // Plaza Río de Janeiro (Roma)
    LatLng(19.4215, -99.1565), // Av. Cuauhtémoc / Insurgentes
    LatLng(19.4285, -99.1540), // Glorieta de las Mujeres que Luchan
    LatLng(19.4335, -99.1485), // Paseo de la Reforma / Juárez
    LatLng(19.4352, -99.1412), // Palacio de Bellas Artes
    LatLng(19.4326, -99.1332), // Zócalo CDMX
    LatLng(19.4358, -99.1455), // Regreso por Av. Hidalgo / Reforma
    LatLng(19.4310, -99.1590), // Reforma / Insurgentes
    LatLng(19.4270, -99.1677), // Vuelta al Ángel
  ];

  /// Genera puntos interpolados suaves cada [interval] (por defecto 15 s) a lo largo de la ruta simulada.
  Stream<CoordinatePoint> getSimulatedLocationStream({
    Duration interval = defaultInterval,
  }) {
    final List<LatLng> denseRoute = _interpolateRoute(_simulationWaypoints, 5);
    int index = 0;

    late StreamController<CoordinatePoint> controller;
    Timer? timer;

    void emitNext() {
      if (controller.isClosed) return;
      final current = denseRoute[index % denseRoute.length];
      final next = denseRoute[(index + 1) % denseRoute.length];
      final heading = _calculateBearing(current, next);
      // Velocidad realista urbana entre ~30 y ~46 km/h (8.3 - 12.8 m/s)
      final speedMs = 9.5 + 2.5 * math.sin(index * 0.4);

      controller.add(
        CoordinatePoint(
          lat: current.latitude,
          lng: current.longitude,
          speed: speedMs,
          heading: heading,
          timestamp: DateTime.now().toUtc(),
        ),
      );
      index++;
    }

    controller = StreamController<CoordinatePoint>(
      onListen: () {
        emitNext();
        timer = Timer.periodic(interval, (_) => emitNext());
      },
      onCancel: () {
        timer?.cancel();
      },
    );

    return controller.stream;
  }

  List<LatLng> _interpolateRoute(List<LatLng> waypoints, int stepsPerSegment) {
    final result = <LatLng>[];
    for (int i = 0; i < waypoints.length - 1; i++) {
      final start = waypoints[i];
      final end = waypoints[i + 1];
      for (int s = 0; s < stepsPerSegment; s++) {
        final t = s / stepsPerSegment;
        result.add(
          LatLng(
            start.latitude + (end.latitude - start.latitude) * t,
            start.longitude + (end.longitude - start.longitude) * t,
          ),
        );
      }
    }
    return result;
  }

  double _calculateBearing(LatLng from, LatLng to) {
    final lat1 = from.latitude * math.pi / 180.0;
    final lat2 = to.latitude * math.pi / 180.0;
    final dLng = (to.longitude - from.longitude) * math.pi / 180.0;

    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    final bearing = math.atan2(y, x) * 180.0 / math.pi;
    return (bearing + 360.0) % 360.0;
  }
}
