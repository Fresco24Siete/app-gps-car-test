import 'package:latlong2/latlong.dart';

class CoordinatePoint {
  final double lat;
  final double lng;
  final double speed; // metros por segundo (m/s)
  final double heading; // grados (0 - 360)
  final DateTime timestamp;

  const CoordinatePoint({
    required this.lat,
    required this.lng,
    this.speed = 0.0,
    this.heading = 0.0,
    required this.timestamp,
  });

  double get speedKmh => speed < 0 ? 0.0 : speed * 3.6;

  LatLng toLatLng() => LatLng(lat, lng);

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lng': lng,
        'speed': speed,
        'heading': heading,
        'timestamp': timestamp.toUtc().toIso8601String(),
      };

  Map<String, dynamic> toWebSocketJson() => {
        'type': 'location',
        'lat': lat,
        'lng': lng,
        'speed': speed,
        'heading': heading,
        'timestamp': timestamp.toUtc().toIso8601String(),
      };

  factory CoordinatePoint.fromJson(Map<String, dynamic> json) {
    final rawLat = json['lat'];
    final rawLng = json['lng'];
    final rawSpeed = json['speed'];
    final rawHeading = json['heading'];
    final rawTimestamp = json['timestamp'];

    DateTime parsedTime;
    if (rawTimestamp is String && rawTimestamp.isNotEmpty) {
      parsedTime = DateTime.tryParse(rawTimestamp) ?? DateTime.now().toUtc();
    } else {
      parsedTime = DateTime.now().toUtc();
    }

    return CoordinatePoint(
      lat: (rawLat is num) ? rawLat.toDouble() : 0.0,
      lng: (rawLng is num) ? rawLng.toDouble() : 0.0,
      speed: (rawSpeed is num) ? rawSpeed.toDouble() : 0.0,
      heading: (rawHeading is num) ? rawHeading.toDouble() : 0.0,
      timestamp: parsedTime,
    );
  }
}
