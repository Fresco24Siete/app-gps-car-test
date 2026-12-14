import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/coordinate_point.dart';

enum WsConnectionState {
  disconnected,
  connecting,
  connected,
  error,
}

class TripEventMessage {
  final String event; // 'start' | 'end'
  final DateTime timestamp;

  const TripEventMessage({
    required this.event,
    required this.timestamp,
  });

  factory TripEventMessage.fromJson(Map<String, dynamic> json) {
    return TripEventMessage(
      event: json['event']?.toString() ?? '',
      timestamp: DateTime.tryParse(json['timestamp']?.toString() ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}

class StatusMessage {
  final bool carConnected;
  final bool ownerConnected;
  final String message;

  const StatusMessage({
    required this.carConnected,
    required this.ownerConnected,
    required this.message,
  });

  factory StatusMessage.fromJson(Map<String, dynamic> json) {
    return StatusMessage(
      carConnected: json['car_connected'] == true,
      ownerConnected: json['owner_connected'] == true,
      message: json['message']?.toString() ?? '',
    );
  }
}

class WebSocketService {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;

  final _connectionStateController =
      StreamController<WsConnectionState>.broadcast();
  final _locationController = StreamController<CoordinatePoint>.broadcast();
  final _tripEventController = StreamController<TripEventMessage>.broadcast();
  final _statusController = StreamController<StatusMessage>.broadcast();

  WsConnectionState _currentState = WsConnectionState.disconnected;
  String? _lastError;
  bool _isDisposed = false;

  Stream<WsConnectionState> get connectionStateStream =>
      _connectionStateController.stream;
  Stream<CoordinatePoint> get locationStream => _locationController.stream;
  Stream<TripEventMessage> get tripEventStream => _tripEventController.stream;
  Stream<StatusMessage> get statusStream => _statusController.stream;

  WsConnectionState get currentState => _currentState;
  bool get isConnected => _currentState == WsConnectionState.connected;
  String? get lastError => _lastError;

  static String getDefaultServerUrl() {
    if (kIsWeb) {
      final base = Uri.base;
      if (base.host.isNotEmpty) {
        final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
        final hasCustomPort =
            base.hasPort && base.port != 80 && base.port != 443;
        final portSegment = hasCustomPort ? ':${base.port}' : '';
        return '$wsScheme://${base.host}$portSegment/ws';
      }
      return 'ws://localhost:8080/ws';
    }
    return 'ws://10.0.2.2:8080/ws';
  }

  Uri _buildRoleUri(String baseUrl, String role) {
    final trimmed = baseUrl.trim();
    final parsed = Uri.parse(trimmed);
    final queryParams = Map<String, String>.from(parsed.queryParameters);
    queryParams['role'] = role;
    return parsed.replace(queryParameters: queryParams);
  }

  void _setState(WsConnectionState newState, {String? error}) {
    if (_isDisposed) return;
    _currentState = newState;
    _lastError = error;
    if (!_connectionStateController.isClosed) {
      _connectionStateController.add(newState);
    }
  }

  Future<void> connect(String baseUrl, String role) async {
    await disconnect();
    if (_isDisposed) return;

    _setState(WsConnectionState.connecting);

    try {
      final uri = _buildRoleUri(baseUrl, role);
      final channel = WebSocketChannel.connect(uri);
      _channel = channel;

      await channel.ready;
      if (_isDisposed || _channel != channel) return;

      _setState(WsConnectionState.connected);

      _subscription = channel.stream.listen(
        _handleMessage,
        onError: (Object error) {
          _setState(
            WsConnectionState.error,
            error: 'Error de conexión: $error',
          );
        },
        onDone: () {
          if (_currentState != WsConnectionState.error) {
            _setState(WsConnectionState.disconnected);
          }
        },
        cancelOnError: false,
      );
    } catch (e) {
      _setState(
        WsConnectionState.error,
        error: 'No se pudo conectar al servidor: $e',
      );
    }
  }

  void _handleMessage(dynamic raw) {
    if (_isDisposed || raw == null) return;
    try {
      final decoded = jsonDecode(raw.toString());
      if (decoded is! Map<String, dynamic>) return;

      final type = decoded['type']?.toString();
      switch (type) {
        case 'location':
          if (!_locationController.isClosed) {
            _locationController.add(CoordinatePoint.fromJson(decoded));
          }
          break;
        case 'trip_event':
          if (!_tripEventController.isClosed) {
            _tripEventController.add(TripEventMessage.fromJson(decoded));
          }
          break;
        case 'status':
          if (!_statusController.isClosed) {
            _statusController.add(StatusMessage.fromJson(decoded));
          }
          break;
      }
    } catch (_) {
      // Ignorar mensajes mal formados
    }
  }

  void sendLocation(CoordinatePoint point) {
    if (!isConnected || _channel == null) return;
    try {
      _channel!.sink.add(jsonEncode(point.toWebSocketJson()));
    } catch (e) {
      _setState(WsConnectionState.error, error: 'Error al enviar ubicación: $e');
    }
  }

  void sendTripEvent(String event) {
    if (!isConnected || _channel == null) return;
    try {
      final payload = {
        'type': 'trip_event',
        'event': event,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };
      _channel!.sink.add(jsonEncode(payload));
    } catch (e) {
      _setState(WsConnectionState.error, error: 'Error al enviar evento: $e');
    }
  }

  Future<void> disconnect() async {
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _channel?.sink.close();
    } catch (_) {
      // Ignorar errores al cerrar
    }
    _channel = null;
    if (_currentState != WsConnectionState.disconnected) {
      _setState(WsConnectionState.disconnected);
    }
  }

  void dispose() {
    _isDisposed = true;
    _subscription?.cancel();
    try {
      _channel?.sink.close();
    } catch (_) {}
    _connectionStateController.close();
    _locationController.close();
    _tripEventController.close();
    _statusController.close();
  }
}
