import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';

import '../models/coordinate_point.dart';
import '../models/trip.dart';
import '../services/trip_storage_service.dart';
import '../services/websocket_service.dart';

class OwnerScreen extends StatefulWidget {
  final String serverUrl;

  const OwnerScreen({
    super.key,
    required this.serverUrl,
  });

  @override
  State<OwnerScreen> createState() => _OwnerScreenState();
}

class _OwnerScreenState extends State<OwnerScreen> {
  static const LatLng _defaultCenter = LatLng(19.4326, -99.1332);

  final WebSocketService _wsService = WebSocketService();
  final TripStorageService _storageService = TripStorageService();
  final MapController _mapController = MapController();
  final DateFormat _dateFormat = DateFormat('dd/MM/yyyy HH:mm');

  StreamSubscription<WsConnectionState>? _wsStateSub;
  StreamSubscription<StatusMessage>? _statusSub;
  StreamSubscription<CoordinatePoint>? _locationSub;
  StreamSubscription<TripEventMessage>? _tripEventSub;

  WsConnectionState _connectionState = WsConnectionState.disconnected;
  bool _carConnected = false;
  bool _autoFollow = true;

  // Datos en vivo
  final List<CoordinatePoint> _livePoints = [];
  DateTime? _liveTripStartTime;
  CoordinatePoint? _lastCarPoint;

  // Trayectos guardados localmente
  List<Trip> _savedTrips = [];
  Trip? _viewingSavedTrip;

  @override
  void initState() {
    super.initState();
    _loadSavedTrips();

    _wsStateSub = _wsService.connectionStateStream.listen((state) {
      if (!mounted) return;
      setState(() {
        _connectionState = state;
        if (state != WsConnectionState.connected) {
          _carConnected = false;
        }
      });
    });

    _statusSub = _wsService.statusStream.listen((status) {
      if (!mounted) return;
      setState(() {
        _carConnected = status.carConnected;
      });
    });

    _locationSub = _wsService.locationStream.listen(_handleIncomingLocation);
    _tripEventSub = _wsService.tripEventStream.listen(_handleTripEvent);

    _connectToServer();
  }

  Future<void> _connectToServer() async {
    await _wsService.connect(widget.serverUrl, 'owner');
  }

  Future<void> _loadSavedTrips() async {
    final trips = await _storageService.loadTrips();
    if (!mounted) return;
    setState(() {
      _savedTrips = trips;
    });
  }

  void _handleIncomingLocation(CoordinatePoint point) {
    if (!mounted) return;
    setState(() {
      _carConnected = true;
      _lastCarPoint = point;
      _liveTripStartTime ??= point.timestamp;
      _livePoints.add(point);
    });

    if (_viewingSavedTrip == null && _autoFollow) {
      final currentZoom = _mapController.camera.zoom;
      final targetZoom = currentZoom < 14.5 ? 15.5 : currentZoom;
      _mapController.move(point.toLatLng(), targetZoom);
    }
  }

  Future<void> _handleTripEvent(TripEventMessage event) async {
    if (!mounted) return;
    if (event.event == 'start') {
      setState(() {
        _livePoints.clear();
        _liveTripStartTime = event.timestamp;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El carro inició un nuevo trayecto.'),
          duration: Duration(seconds: 2),
        ),
      );
    } else if (event.event == 'end') {
      if (_livePoints.isNotEmpty) {
        await _saveCurrentLiveTrip(autoSaved: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('El carro finalizó la transmisión.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _saveCurrentLiveTrip({bool autoSaved = false}) async {
    if (_livePoints.isEmpty) return;

    final startTime = _liveTripStartTime ?? _livePoints.first.timestamp;
    final endTime = _livePoints.last.timestamp;
    final now = DateTime.now();

    final trip = Trip(
      id: now.millisecondsSinceEpoch.toString(),
      name: 'Trayecto ${_dateFormat.format(startTime.toLocal())}',
      startTime: startTime,
      endTime: endTime,
      points: List<CoordinatePoint>.from(_livePoints),
    );

    await _storageService.saveTrip(trip);
    final updatedTrips = await _storageService.loadTrips();

    if (!mounted) return;
    setState(() {
      _savedTrips = updatedTrips;
      if (autoSaved) {
        _livePoints.clear();
        _liveTripStartTime = null;
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          autoSaved
              ? 'Trayecto finalizado y guardado automáticamente (${trip.points.length} puntos).'
              : 'Trayecto guardado en el dispositivo (${trip.points.length} puntos).',
        ),
      ),
    );
  }

  Future<void> _deleteSavedTrip(Trip trip) async {
    await _storageService.deleteTrip(trip.id);
    final updatedTrips = await _storageService.loadTrips();
    if (!mounted) return;
    setState(() {
      _savedTrips = updatedTrips;
      if (_viewingSavedTrip?.id == trip.id) {
        _viewingSavedTrip = null;
      }
    });
  }

  void _viewSavedTrip(Trip trip) {
    setState(() {
      _viewingSavedTrip = trip;
      _autoFollow = false;
    });

    final latLngs = trip.latLngPoints;
    if (latLngs.length >= 2) {
      final bounds = LatLngBounds.fromPoints(latLngs);
      if (bounds.north == bounds.south && bounds.east == bounds.west) {
        _mapController.move(latLngs.first, 16.0);
      } else {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: bounds,
            padding: const EdgeInsets.all(56),
          ),
        );
      }
    } else if (latLngs.length == 1) {
      _mapController.move(latLngs.first, 16.0);
    }
  }

  void _returnToLiveMode() {
    setState(() {
      _viewingSavedTrip = null;
      _autoFollow = true;
    });
    if (_lastCarPoint != null) {
      _mapController.move(_lastCarPoint!.toLatLng(), 15.5);
    }
  }

  void _centerOnCar() {
    if (_viewingSavedTrip != null) {
      _viewSavedTrip(_viewingSavedTrip!);
      return;
    }
    setState(() => _autoFollow = true);
    if (_lastCarPoint != null) {
      _mapController.move(_lastCarPoint!.toLatLng(), 16.0);
    }
  }

  double _calculateLiveDistanceKm() {
    if (_livePoints.length < 2) return 0.0;
    const distance = Distance();
    double meters = 0.0;
    for (int i = 0; i < _livePoints.length - 1; i++) {
      meters += distance(
        _livePoints[i].toLatLng(),
        _livePoints[i + 1].toLatLng(),
      );
    }
    return meters / 1000.0;
  }

  void _openSavedTripsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.55,
                minChildSize: 0.35,
                maxChildSize: 0.85,
                builder: (_, scrollController) {
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.history_rounded),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'Trayectos Guardados',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Text(
                              '${_savedTrips.length}',
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: _savedTrips.isEmpty
                            ? const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(24),
                                  child: Text(
                                    'Aún no hay trayectos guardados en este dispositivo.\n\nLos trayectos se guardan automáticamente cuando el carro detiene la transmisión o al tocar "Guardar Trayecto".',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              )
                            : ListView.separated(
                                controller: scrollController,
                                itemCount: _savedTrips.length,
                                separatorBuilder: (_, __) =>
                                    const Divider(height: 1),
                                itemBuilder: (_, index) {
                                  final trip = _savedTrips[index];
                                  final isSelected =
                                      _viewingSavedTrip?.id == trip.id;
                                  return ListTile(
                                    selected: isSelected,
                                    leading: CircleAvatar(
                                      backgroundColor: isSelected
                                          ? const Color(0xFF2563EB)
                                          : const Color(0xFFE2E8F0),
                                      foregroundColor: isSelected
                                          ? Colors.white
                                          : const Color(0xFF334155),
                                      child: const Icon(Icons.route_rounded),
                                    ),
                                    title: Text(
                                      trip.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${trip.points.length} puntos • ${trip.distanceKm.toStringAsFixed(2)} km',
                                    ),
                                    trailing: IconButton(
                                      tooltip: 'Eliminar trayecto',
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: Color(0xFFDC2626),
                                      ),
                                      onPressed: () async {
                                        await _deleteSavedTrip(trip);
                                        setModalState(() {});
                                      },
                                    ),
                                    onTap: () {
                                      Navigator.of(sheetContext).pop();
                                      _viewSavedTrip(trip);
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _wsStateSub?.cancel();
    _statusSub?.cancel();
    _locationSub?.cancel();
    _tripEventSub?.cancel();
    _wsService.dispose();
    _mapController.dispose();
    super.dispose();
  }

  List<LatLng> _activePolylinePoints() {
    if (_viewingSavedTrip != null) {
      return _viewingSavedTrip!.latLngPoints;
    }
    return _livePoints.map((p) => p.toLatLng()).toList();
  }

  List<Marker> _buildMarkers() {
    final markers = <Marker>[];

    if (_viewingSavedTrip != null) {
      final pts = _viewingSavedTrip!.latLngPoints;
      if (pts.isNotEmpty) {
        markers.add(
          Marker(
            point: pts.first,
            width: 44,
            height: 44,
            child: const _MapPinBadge(
              icon: Icons.flag_rounded,
              color: Color(0xFF16A34A),
              tooltip: 'Inicio',
            ),
          ),
        );
      }
      if (pts.length > 1) {
        markers.add(
          Marker(
            point: pts.last,
            width: 44,
            height: 44,
            child: const _MapPinBadge(
              icon: Icons.sports_score_rounded,
              color: Color(0xFFDC2626),
              tooltip: 'Fin',
            ),
          ),
        );
      }
      return markers;
    }

    // Modo en vivo
    if (_livePoints.isNotEmpty) {
      markers.add(
        Marker(
          point: _livePoints.first.toLatLng(),
          width: 36,
          height: 36,
          child: const _MapPinBadge(
            icon: Icons.flag_rounded,
            color: Color(0xFF16A34A),
            tooltip: 'Inicio del trayecto',
          ),
        ),
      );
    }

    if (_lastCarPoint != null) {
      markers.add(
        Marker(
          point: _lastCarPoint!.toLatLng(),
          width: 52,
          height: 52,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF2563EB),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x55000000),
                  blurRadius: 8,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: const Icon(
              Icons.directions_car_rounded,
              color: Colors.white,
              size: 26,
            ),
          ),
        ),
      );
    }

    return markers;
  }

  @override
  Widget build(BuildContext context) {
    final polylinePoints = _activePolylinePoints();
    final isViewingSaved = _viewingSavedTrip != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(isViewingSaved ? 'Trayecto Guardado' : 'Modo Dueño (Mapa)'),
        actions: [
          if (isViewingSaved)
            TextButton.icon(
              onPressed: _returnToLiveMode,
              icon: const Icon(Icons.sensors_rounded, size: 18),
              label: const Text('En Vivo'),
            ),
          IconButton(
            tooltip: 'Reconectar al servidor',
            onPressed: _connectionState == WsConnectionState.connecting
                ? null
                : _connectToServer,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Stack(
        children: [
          // Mapa OpenStreetMap
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _defaultCenter,
              initialZoom: 13.0,
              onPositionChanged: (_, hasGesture) {
                if (hasGesture && _autoFollow && !isViewingSaved) {
                  setState(() => _autoFollow = false);
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.gps_car_tracker',
              ),
              if (polylinePoints.length >= 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: polylinePoints,
                      strokeWidth: 5.0,
                      color: isViewingSaved
                          ? const Color(0xFF059669)
                          : const Color(0xFF2563EB),
                    ),
                  ],
                ),
              MarkerLayer(markers: _buildMarkers()),
              const RichAttributionWidget(
                attributions: [
                  TextSourceAttribution('OpenStreetMap contributors'),
                ],
              ),
            ],
          ),

          // Badges superiores de estado
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _StatusBadge(
                      label: _connectionState == WsConnectionState.connected
                          ? 'Servidor conectado'
                          : (_connectionState == WsConnectionState.connecting
                              ? 'Conectando...'
                              : 'Servidor desconectado'),
                      color: _connectionState == WsConnectionState.connected
                          ? const Color(0xFF16A34A)
                          : (_connectionState == WsConnectionState.connecting
                              ? const Color(0xFFD97706)
                              : const Color(0xFFDC2626)),
                      icon: Icons.cloud_done_rounded,
                    ),
                    _StatusBadge(
                      label: _carConnected
                          ? 'Carro conectado'
                          : 'Carro desconectado',
                      color: _carConnected
                          ? const Color(0xFF2563EB)
                          : const Color(0xFF64748B),
                      icon: Icons.directions_car_rounded,
                    ),
                  ],
                ),
                if (isViewingSaved) ...[
                  const SizedBox(height: 8),
                  Card(
                    color: const Color(0xFF065F46),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.history_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${_viewingSavedTrip!.name} (${_viewingSavedTrip!.distanceKm.toStringAsFixed(2)} km)',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                            ),
                            onPressed: _returnToLiveMode,
                            child: const Text('Volver a En Vivo'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Controles flotantes del mapa (derecha)
          Positioned(
            right: 12,
            bottom: 140,
            child: Column(
              children: [
                FloatingActionButton.small(
                  heroTag: 'zoom_in',
                  tooltip: 'Acercar',
                  onPressed: () {
                    _mapController.move(
                      _mapController.camera.center,
                      _mapController.camera.zoom + 1,
                    );
                  },
                  child: const Icon(Icons.add_rounded),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'zoom_out',
                  tooltip: 'Alejar',
                  onPressed: () {
                    _mapController.move(
                      _mapController.camera.center,
                      _mapController.camera.zoom - 1,
                    );
                  },
                  child: const Icon(Icons.remove_rounded),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'center_car',
                  tooltip: isViewingSaved
                      ? 'Ajustar al trayecto'
                      : (_autoFollow
                          ? 'Siguiendo al carro'
                          : 'Centrar en el carro'),
                  backgroundColor: _autoFollow && !isViewingSaved
                      ? const Color(0xFF2563EB)
                      : null,
                  foregroundColor:
                      _autoFollow && !isViewingSaved ? Colors.white : null,
                  onPressed: _centerOnCar,
                  child: const Icon(Icons.my_location_rounded),
                ),
              ],
            ),
          ),

          // Panel inferior con métricas y botones de trayectos
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Card(
              elevation: 4,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _BottomMetric(
                          label: 'Velocidad',
                          value: isViewingSaved
                              ? '--'
                              : (_lastCarPoint != null
                                  ? '${_lastCarPoint!.speedKmh.toStringAsFixed(1)} km/h'
                                  : '--'),
                        ),
                        _BottomMetric(
                          label: 'Puntos',
                          value: isViewingSaved
                              ? '${_viewingSavedTrip!.points.length}'
                              : '${_livePoints.length}',
                        ),
                        _BottomMetric(
                          label: 'Distancia',
                          value: isViewingSaved
                              ? '${_viewingSavedTrip!.distanceKm.toStringAsFixed(2)} km'
                              : '${_calculateLiveDistanceKm().toStringAsFixed(2)} km',
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _openSavedTripsSheet,
                            icon: const Icon(Icons.history_rounded, size: 18),
                            label: Text(
                              'Trayectos (${_savedTrips.length})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: isViewingSaved
                              ? FilledButton.icon(
                                  onPressed: _returnToLiveMode,
                                  icon: const Icon(Icons.sensors_rounded,
                                      size: 18),
                                  label: const Text('Volver a En Vivo'),
                                )
                              : FilledButton.icon(
                                  onPressed: _livePoints.isEmpty
                                      ? null
                                      : () => _saveCurrentLiveTrip(
                                            autoSaved: false,
                                          ),
                                  icon:
                                      const Icon(Icons.save_rounded, size: 18),
                                  label: const Text('Guardar Trayecto'),
                                ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;

  const _StatusBadge({
    required this.label,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(240),
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _MapPinBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String tooltip;

  const _MapPinBadge({
    required this.icon,
    required this.color,
    required this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2.5),
          boxShadow: const [
            BoxShadow(
              color: Color(0x44000000),
              blurRadius: 5,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}

class _BottomMetric extends StatelessWidget {
  final String label;
  final String value;

  const _BottomMetric({
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}
