# GPS Car Tracker

Sistema de rastreo GPS vehicular en tiempo real compuesto por un backend ligero en **Go + Gin + WebSockets** y una aplicación cliente en **Flutter + OpenStreetMap**, completamente dockerizado.

---

## Arquitectura

```
┌───────────────────────────┐          WebSocket (/ws?role=car)          ┌──────────────────────────────┐
│  Teléfono en el Carro     │ ─────────────────────────────────────────▶ │   Backend Go + Gin           │
│  (Flutter: "Soy Carro")   │    Coordenadas GPS / Eventos de viaje      │   Enrutador en memoria       │
└───────────────────────────┘                                            │   (sin base de datos)        │
                                                                         │   Puerto 8080                │
┌───────────────────────────┐          WebSocket (/ws?role=owner)        │                              │
│  Teléfono del Dueño       │ ◀───────────────────────────────────────── │   Reenvía en tiempo real     │
│  (Flutter: "Soy Dueño")   │    Mapa OpenStreetMap + Historial local    └──────────────────────────────┘
└───────────────────────────┘
```

- **Backend (`backend/`)**: Servidor en **Go + Gin + Gorilla WebSocket** que funciona como enrutador en memoria (sin base de datos). Mantiene el estado de conexión de los roles `car` y `owner`, reenvía las actualizaciones de ubicación y eventos de viaje del carro hacia el dueño en tiempo real, y notifica cambios de conexión/desconexión a ambos clientes.
- **Frontend (`frontend/`)**: Aplicación **Flutter** (Web, Android e iOS) con mapas interactivos de **OpenStreetMap** (`flutter_map` + `latlong2`).
  - **Modo "Soy Carro"**: Envía coordenadas GPS reales (`geolocator`) o rutas de prueba mediante **Modo Simulación** cada 15 segundos, además de eventos de inicio y fin de viaje.
  - **Modo "Soy Dueño"**: Visualiza la ubicación del vehículo en vivo sobre OpenStreetMap, dibuja la polilínea del recorrido actual y guarda automáticamente el historial de viajes en el almacenamiento local del dispositivo (`shared_preferences`).
- **Proxy Nginx (`frontend/nginx.conf`)**: En el entorno Web/Docker, Nginx sirve la aplicación Flutter Web en el puerto `80` (expuesto en `3000`) y hace proxy reverso de `/ws` y `/health` hacia `backend:8080`.

---

## Ejecución con Docker Compose (Web)

### Requisitos
- [Docker](https://docs.docker.com/get-docker/) y Docker Compose v2+.

### Levantar el proyecto

```bash
docker compose up --build
```

Para ejecutarlo en segundo plano:

```bash
docker compose up --build -d
```

### Probar en el navegador

1. Abre **http://localhost:3000** en **dos pestañas** del navegador:
   - **Pestaña 1 — "Soy Carro"**: Selecciona el rol **Soy Carro**, conéctate al servidor (por defecto apunta a `/ws` vía Nginx) y activa el **Modo Simulación** para comenzar a emitir coordenadas GPS y eventos de viaje sin necesidad de moverte físicamente.
   - **Pestaña 2 — "Soy Dueño"**: Selecciona el rol **Soy Dueño** y conéctate. Verás el marcador del vehículo moviéndose en vivo sobre OpenStreetMap junto con la ruta trazada. Al finalizar un viaje, quedará guardado localmente en el historial de viajes del dueño.
2. Verifica el estado del backend en **http://localhost:8080/health** (o a través del proxy en **http://localhost:3000/health**).

### Detener los contenedores

```bash
docker compose down
```

---

## Ejecución en Teléfonos Físicos (Android / iOS)

Para usar la app en dos teléfonos físicos conectados a la misma red Wi-Fi (LAN) que el servidor:

1. Levanta el backend en tu PC o servidor (con `docker compose up -d` o `cd backend && go run .`).
2. Obtén la dirección IP local de tu PC en la red Wi-Fi:
   - **Linux**: `hostname -I` o `ip addr`
   - **macOS**: `ipconfig getifaddr en0`
   - **Windows**: `ipconfig`
   *(Ejemplo: `192.168.1.50`)*
3. Asegúrate de que el firewall permita tráfico entrante en el puerto **8080**.
4. Compila e instala la app Flutter en cada dispositivo:
   ```bash
   cd frontend
   flutter pub get
   flutter run
   ```
5. En la pantalla inicial de la app en ambos teléfonos, configura la URL del servidor WebSocket apuntando a la IP local de tu PC o al servidor en producción:
   ```text
   ws://<IP_LOCAL>:8080/ws
   ```
   *(Producción VPS: `wss://gps.fresco24siete.tech/ws` — Web: `https://gps.fresco24siete.tech`)*
6. En el teléfono del vehículo selecciona **Soy Carro** (con permisos de ubicación habilitados) y en tu teléfono selecciona **Soy Dueño**.

---

## Protocolo WebSocket

- **Endpoint**: `GET /ws?role=car` o `GET /ws?role=owner`
- **Healthcheck**: `GET /health` → `{"status":"ok","car_connected":false,"owner_connected":false}`

### Mensajes JSON

1. **Actualización de ubicación** (`car` → `owner`):
   ```json
   {
     "type": "location",
     "lat": 19.4326,
     "lng": -99.1332,
     "speed": 42.5,
     "heading": 180.0,
     "timestamp": "2026-01-01T12:00:00Z"
   }
   ```

2. **Evento de viaje** (`car` → `owner`):
   ```json
   {
     "type": "trip_event",
     "event": "start",
     "timestamp": "2026-01-01T12:00:00Z"
   }
   ```
   Valores de `event`: `"start"` | `"end"`.

3. **Estado de conexión** (`server` → `car` y `owner`):
   ```json
   {
     "type": "status",
     "car_connected": true,
     "owner_connected": true,
     "message": "owner connected"
   }
   ```
