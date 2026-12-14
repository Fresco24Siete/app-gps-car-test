import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/trip.dart';
import 'websocket_service.dart';

class TripStorageService {
  static const String _tripsKey = 'gps_car_tracker_saved_trips_v1';
  static const String _serverUrlKey = 'gps_car_tracker_server_url_v1';

  Future<String> getSavedServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_serverUrlKey);
    if (saved != null && saved.trim().isNotEmpty) {
      return saved.trim();
    }
    return WebSocketService.getDefaultServerUrl();
  }

  Future<void> saveServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_serverUrlKey, url.trim());
  }

  Future<void> resetServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_serverUrlKey);
  }

  Future<List<Trip>> loadTrips() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tripsKey);
    if (raw == null || raw.isEmpty) {
      return [];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final trips = decoded
          .whereType<Map<String, dynamic>>()
          .map(Trip.fromJson)
          .toList();
      trips.sort((a, b) => b.startTime.compareTo(a.startTime));
      return trips;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveTrip(Trip trip) async {
    final trips = await loadTrips();
    trips.removeWhere((t) => t.id == trip.id);
    trips.insert(0, trip);
    await _persistTrips(trips);
  }

  Future<void> deleteTrip(String tripId) async {
    final trips = await loadTrips();
    trips.removeWhere((t) => t.id == tripId);
    await _persistTrips(trips);
  }

  Future<void> _persistTrips(List<Trip> trips) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(trips.map((t) => t.toJson()).toList());
    await prefs.setString(_tripsKey, encoded);
  }
}
