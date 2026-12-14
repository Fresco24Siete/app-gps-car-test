import 'package:latlong2/latlong.dart';

import 'coordinate_point.dart';

class Trip {
  final String id;
  final String name;
  final DateTime startTime;
  final DateTime endTime;
  final List<CoordinatePoint> points;

  const Trip({
    required this.id,
    required this.name,
    required this.startTime,
    required this.endTime,
    required this.points,
  });

  double get distanceKm {
    if (points.length < 2) return 0.0;
    const distance = Distance();
    double totalMeters = 0.0;
    for (int i = 0; i < points.length - 1; i++) {
      totalMeters += distance(
        points[i].toLatLng(),
        points[i + 1].toLatLng(),
      );
    }
    return totalMeters / 1000.0;
  }

  Duration get duration => endTime.difference(startTime);

  List<LatLng> get latLngPoints => points.map((p) => p.toLatLng()).toList();

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'startTime': startTime.toUtc().toIso8601String(),
        'endTime': endTime.toUtc().toIso8601String(),
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory Trip.fromJson(Map<String, dynamic> json) {
    final rawPoints = json['points'] as List<dynamic>? ?? [];
    return Trip(
      id: json['id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      name: json['name']?.toString() ?? 'Trayecto sin nombre',
      startTime: DateTime.tryParse(json['startTime']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      endTime: DateTime.tryParse(json['endTime']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      points: rawPoints
          .whereType<Map<String, dynamic>>()
          .map(CoordinatePoint.fromJson)
          .toList(),
    );
  }
}
