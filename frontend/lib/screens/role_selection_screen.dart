import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/trip_storage_service.dart';
import '../services/websocket_service.dart';
import 'car_screen.dart';
import 'owner_screen.dart';

class RoleSelectionScreen extends StatefulWidget {
  const RoleSelectionScreen({super.key});

  @override
  State<RoleSelectionScreen> createState() => _RoleSelectionScreenState();
}

class _RoleSelectionScreenState extends State<RoleSelectionScreen> {
  final TripStorageService _storage = TripStorageService();
  final TextEditingController _urlController = TextEditingController();

  bool _isLoadingUrl = true;
  bool _showServerSettings = false;
  String? _urlError;

  @override
  void initState() {
    super.initState();
    _loadServerUrl();
  }

  Future<void> _loadServerUrl() async {
    final savedUrl = await _storage.getSavedServerUrl();
    if (!mounted) return;
    setState(() {
      _urlController.text = savedUrl;
      _isLoadingUrl = false;
    });
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  bool _validateAndSaveUrl() {
    final url = _urlController.text.trim();
    if (url.isEmpty || (!url.startsWith('ws://') && !url.startsWith('wss://'))) {
      setState(() {
        _urlError = 'La URL debe comenzar con ws:// o wss://';
        _showServerSettings = true;
      });
      return false;
    }

    final parsed = Uri.tryParse(url);
    if (parsed == null || parsed.host.isEmpty) {
      setState(() {
        _urlError = 'Ingresa una dirección de servidor válida.';
        _showServerSettings = true;
      });
      return false;
    }

    setState(() => _urlError = null);
    _storage.saveServerUrl(url);
    return true;
  }

  Future<void> _resetToDefaultUrl() async {
    await _storage.resetServerUrl();
    final defaultUrl = WebSocketService.getDefaultServerUrl();
    if (!mounted) return;
    setState(() {
      _urlController.text = defaultUrl;
      _urlError = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('URL restablecida a $defaultUrl')),
    );
  }

  void _openCarMode() {
    if (!_validateAndSaveUrl()) return;
    final serverUrl = _urlController.text.trim();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CarScreen(serverUrl: serverUrl),
      ),
    );
  }

  void _openOwnerMode() {
    if (!_validateAndSaveUrl()) return;
    final serverUrl = _urlController.text.trim();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OwnerScreen(serverUrl: serverUrl),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Encabezado
                  Icon(
                    Icons.gps_fixed_rounded,
                    size: 56,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'GPS Car Tracker',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '¿Eres Carro o Dueño?',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Elige el rol de este dispositivo para iniciar el rastreo en tiempo real.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 28),

                  // Tarjeta: Soy Carro
                  _RoleCard(
                    title: 'Soy Carro',
                    subtitle:
                        'Transmite coordenadas GPS en tiempo real o mediante ruta simulada.',
                    icon: Icons.directions_car_rounded,
                    accentColor: const Color(0xFF2563EB),
                    onTap: _isLoadingUrl ? null : _openCarMode,
                  ),
                  const SizedBox(height: 16),

                  // Tarjeta: Soy Dueño
                  _RoleCard(
                    title: 'Soy Dueño',
                    subtitle:
                        'Visualiza el carro en vivo sobre OpenStreetMap y guarda trayectos en tu teléfono.',
                    icon: Icons.map_rounded,
                    accentColor: const Color(0xFF059669),
                    onTap: _isLoadingUrl ? null : _openOwnerMode,
                  ),
                  const SizedBox(height: 28),

                  // Configuración del servidor WebSocket
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.dns_rounded),
                          title: const Text(
                            'Servidor WebSocket',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            _isLoadingUrl
                                ? 'Cargando...'
                                : _urlController.text.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Icon(
                            _showServerSettings
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                          ),
                          onTap: () {
                            setState(() {
                              _showServerSettings = !_showServerSettings;
                            });
                          },
                        ),
                        if (_showServerSettings)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Divider(),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: _urlController,
                                  keyboardType: TextInputType.url,
                                  decoration: InputDecoration(
                                    labelText: 'URL del servidor WebSocket',
                                    hintText: kIsWeb
                                        ? 'ws://localhost:8080/ws'
                                        : 'ws://192.168.1.100:8080/ws',
                                    errorText: _urlError,
                                    border: const OutlineInputBorder(),
                                    prefixIcon: const Icon(Icons.link_rounded),
                                  ),
                                  onChanged: (_) {
                                    if (_urlError != null) {
                                      setState(() => _urlError = null);
                                    }
                                  },
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  kIsWeb
                                      ? 'En Web se detecta automáticamente el host actual (/ws). Puedes cambiarlo si tu backend corre en otro puerto.'
                                      : 'En emulador Android usa ws://10.0.2.2:8080/ws. En un teléfono físico usa la IP local de tu PC (ej. ws://192.168.1.50:8080/ws).',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    TextButton.icon(
                                      onPressed: _resetToDefaultUrl,
                                      icon: const Icon(Icons.restore_rounded,
                                          size: 18),
                                      label: const Text('Restablecer'),
                                    ),
                                    const SizedBox(width: 8),
                                    FilledButton.tonalIcon(
                                      onPressed: () {
                                        if (_validateAndSaveUrl()) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                  'URL del servidor guardada.'),
                                            ),
                                          );
                                        }
                                      },
                                      icon: const Icon(Icons.save_rounded,
                                          size: 18),
                                      label: const Text('Guardar'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final VoidCallback? onTap;

  const _RoleCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: accentColor.withAlpha(30),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  icon,
                  size: 32,
                  color: accentColor,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
