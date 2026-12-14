import 'dart:async';

import 'package:flutter/material.dart';

import '../models/coordinate_point.dart';
import '../services/location_service.dart';
import '../services/websocket_service.dart';

class CarScreen extends StatefulWidget {
  final String serverUrl;

  const CarScreen({
    super.key,
    required this.serverUrl,
  });

  @override
  State<CarScreen> createState() => _CarScreenState();
}

class _CarScreenState extends State<CarScreen> {
  final WebSocketService _wsService = WebSocketService();
  final LocationService _locationService = LocationService();

  StreamSubscription<WsConnectionState>? _wsStateSub;
  StreamSubscription<StatusMessage>? _statusSub;
  StreamSubscription<CoordinatePoint>? _locationSub;

  WsConnectionState _connectionState = WsConnectionState.disconnected;
  bool _ownerConnected = false;
  bool _isTransmitting = false;
  bool _simulationMode = false;

  CoordinatePoint? _lastPoint;
  int _sentPointsCount = 0;
  String? _errorMessage;
  String? _serverStatusMessage;

  @override
  void initState() {
    super.initState();
    _wsStateSub = _wsService.connectionStateStream.listen((state) {
      if (!mounted) return;
      setState(() {
        _connectionState = state;
        if (state == WsConnectionState.error) {
          _errorMessage = _wsService.lastError;
        } else if (state == WsConnectionState.connected) {
          _errorMessage = null;
        }
        if (state != WsConnectionState.connected) {
          _ownerConnected = false;
        }
      });
    });

    _statusSub = _wsService.statusStream.listen((status) {
      if (!mounted) return;
      setState(() {
        _ownerConnected = status.ownerConnected;
        if (status.message.isNotEmpty) {
          _serverStatusMessage = status.message;
        }
      });
    });

    _connectToServer();
  }

  Future<void> _connectToServer() async {
    setState(() => _errorMessage = null);
    await _wsService.connect(widget.serverUrl, 'car');
  }

  Future<void> _startTransmission() async {
    if (_isTransmitting) return;

    if (!_wsService.isConnected) {
      await _connectToServer();
      if (!_wsService.isConnected) {
        if (!mounted) return;
        setState(() {
          _errorMessage =
              'No hay conexión con el servidor. Verifica la URL y reconecta.';
        });
        return;
      }
    }

    Stream<CoordinatePoint> stream;
    if (_simulationMode) {
      stream = _locationService.getSimulatedLocationStream(
        interval: LocationService.defaultInterval,
      );
    } else {
      final permission = await _locationService.ensurePermissions();
      if (!permission.granted) {
        if (!mounted) return;
        setState(() {
          _errorMessage = permission.errorMessage;
        });
        return;
      }
      stream = _locationService.getRealLocationStream(
        interval: LocationService.defaultInterval,
      );
    }

    _wsService.sendTripEvent('start');

    setState(() {
      _isTransmitting = true;
      _sentPointsCount = 0;
      _errorMessage = null;
    });

    _locationSub = stream.listen(
      (point) {
        _wsService.sendLocation(point);
        if (!mounted) return;
        setState(() {
          _lastPoint = point;
          _sentPointsCount++;
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _errorMessage = 'Error leyendo GPS: $error';
        });
        _stopTransmission(sendEndEvent: true);
      },
    );
  }

  Future<void> _stopTransmission({bool sendEndEvent = true}) async {
    await _locationSub?.cancel();
    _locationSub = null;

    if (_isTransmitting && sendEndEvent && _wsService.isConnected) {
      _wsService.sendTripEvent('end');
    }

    if (!mounted) return;
    setState(() {
      _isTransmitting = false;
    });
  }

  @override
  void dispose() {
    if (_isTransmitting && _wsService.isConnected) {
      _wsService.sendTripEvent('end');
    }
    _locationSub?.cancel();
    _wsStateSub?.cancel();
    _statusSub?.cancel();
    _wsService.dispose();
    super.dispose();
  }

  Color _connectionColor() {
    switch (_connectionState) {
      case WsConnectionState.connected:
        return const Color(0xFF16A34A);
      case WsConnectionState.connecting:
        return const Color(0xFFD97706);
      case WsConnectionState.error:
        return const Color(0xFFDC2626);
      case WsConnectionState.disconnected:
        return const Color(0xFF64748B);
    }
  }

  String _connectionLabel() {
    switch (_connectionState) {
      case WsConnectionState.connected:
        return 'Conectado al servidor';
      case WsConnectionState.connecting:
        return 'Conectando...';
      case WsConnectionState.error:
        return 'Error de conexión';
      case WsConnectionState.disconnected:
        return 'Desconectado';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connColor = _connectionColor();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Modo Carro (Emisor GPS)'),
        actions: [
          IconButton(
            tooltip: 'Reconectar al servidor',
            onPressed: _connectionState == WsConnectionState.connecting
                ? null
                : _connectToServer,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Estado de conexión y dueño
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: connColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _connectionLabel(),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (_connectionState != WsConnectionState.connected)
                              TextButton.icon(
                                onPressed: _connectionState ==
                                        WsConnectionState.connecting
                                    ? null
                                    : _connectToServer,
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text('Reconectar'),
                              ),
                          ],
                        ),
                        const Divider(height: 20),
                        Row(
                          children: [
                            Icon(
                              _ownerConnected
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                              size: 20,
                              color: _ownerConnected
                                  ? const Color(0xFF16A34A)
                                  : const Color(0xFF64748B),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _ownerConnected
                                    ? 'Dueño conectado y recibiendo señal'
                                    : 'Dueño desconectado',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: _ownerConnected
                                      ? const Color(0xFF15803D)
                                      : theme.colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_serverStatusMessage != null &&
                            _serverStatusMessage!.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _serverStatusMessage!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Banner de error si existe
                if (_errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              color: Color(0xFFB91C1C),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                style: const TextStyle(
                                  color: Color(0xFF991B1B),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (!_simulationMode) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () {
                                setState(() {
                                  _simulationMode = true;
                                  _errorMessage = null;
                                });
                              },
                              child: const Text('Activar Modo Simulación'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Toggle Modo Simulación
                Card(
                  child: SwitchListTile(
                    value: _simulationMode,
                    onChanged: _isTransmitting
                        ? null
                        : (value) {
                            setState(() {
                              _simulationMode = value;
                              _errorMessage = null;
                            });
                          },
                    secondary: Icon(
                      _simulationMode
                          ? Icons.route_rounded
                          : Icons.my_location_rounded,
                      color: theme.colorScheme.primary,
                    ),
                    title: const Text(
                      'Modo Simulación',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      _simulationMode
                          ? 'Enviará una ruta simulada en movimiento cada 15 s (ideal para pruebas en interiores o navegador).'
                          : 'Enviará la ubicación del sensor GPS real cada 15 s.',
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // Botón principal Iniciar / Detener
                SizedBox(
                  height: 60,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _isTransmitting
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF2563EB),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: _isTransmitting
                        ? () => _stopTransmission(sendEndEvent: true)
                        : _startTransmission,
                    icon: Icon(
                      _isTransmitting
                          ? Icons.stop_circle_rounded
                          : Icons.play_arrow_rounded,
                      size: 28,
                    ),
                    label: Text(
                      _isTransmitting
                          ? 'Detener Transmisión'
                          : (_simulationMode
                              ? 'Iniciar Simulación GPS'
                              : 'Iniciar Transmisión GPS'),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                // Panel de telemetría
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.analytics_outlined),
                            const SizedBox(width: 8),
                            Text(
                              'Telemetría en Tiempo Real',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const Spacer(),
                            if (_isTransmitting)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFDCFCE7),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  'EN VIVO',
                                  style: TextStyle(
                                    color: Color(0xFF15803D),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const Divider(height: 24),
                        Row(
                          children: [
                            Expanded(
                              child: _MetricTile(
                                label: 'Latitud',
                                value: _lastPoint != null
                                    ? _lastPoint!.lat.toStringAsFixed(6)
                                    : '--',
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _MetricTile(
                                label: 'Longitud',
                                value: _lastPoint != null
                                    ? _lastPoint!.lng.toStringAsFixed(6)
                                    : '--',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _MetricTile(
                                label: 'Velocidad',
                                value: _lastPoint != null
                                    ? '${_lastPoint!.speedKmh.toStringAsFixed(1)} km/h'
                                    : '--',
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _MetricTile(
                                label: 'Puntos enviados',
                                value: '$_sentPointsCount',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  final String label;
  final String value;

  const _MetricTile({
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
