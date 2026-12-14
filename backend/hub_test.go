package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/gorilla/websocket"
)

func init() {
	gin.SetMode(gin.TestMode)
}

func startTestServer(t *testing.T) (*httptest.Server, *Hub) {
	t.Helper()
	hub := NewHub()
	router := SetupRouter(hub)
	server := httptest.NewServer(router)
	t.Cleanup(server.Close)
	return server, hub
}

func wsURL(server *httptest.Server, role string) string {
	u := "ws" + strings.TrimPrefix(server.URL, "http") + "/ws"
	if role != "" {
		u += "?role=" + role
	}
	return u
}

func dialWS(t *testing.T, url string) *websocket.Conn {
	t.Helper()
	conn, resp, err := websocket.DefaultDialer.Dial(url, nil)
	if err != nil {
		t.Fatalf("failed to dial %s: %v (resp=%v)", url, err, resp)
	}
	t.Cleanup(func() {
		_ = conn.Close()
	})
	return conn
}

func readJSONMessage[T any](t *testing.T, conn *websocket.Conn) T {
	t.Helper()
	_ = conn.SetReadDeadline(time.Now().Add(2 * time.Second))
	_, data, err := conn.ReadMessage()
	if err != nil {
		t.Fatalf("failed to read websocket message: %v", err)
	}
	var out T
	if err := json.Unmarshal(data, &out); err != nil {
		t.Fatalf("failed to unmarshal message %q: %v", string(data), err)
	}
	return out
}

func TestHealthEndpointAndCORS(t *testing.T) {
	server, _ := startTestServer(t)

	// Check initial health response and CORS header.
	resp, err := http.Get(server.URL + "/health")
	if err != nil {
		t.Fatalf("GET /health failed: %v", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected status 200, got %d", resp.StatusCode)
	}
	if got := resp.Header.Get("Access-Control-Allow-Origin"); got != "*" {
		t.Fatalf("expected Access-Control-Allow-Origin '*', got %q", got)
	}

	var health HealthResponse
	if err := json.NewDecoder(resp.Body).Decode(&health); err != nil {
		t.Fatalf("failed to decode health response: %v", err)
	}
	if health.Status != "ok" || health.CarConnected || health.OwnerConnected {
		t.Fatalf("unexpected initial health: %+v", health)
	}

	// Connect car and verify health updates.
	carConn := dialWS(t, wsURL(server, RoleCar))
	_ = readJSONMessage[StatusMessage](t, carConn)

	resp2, err := http.Get(server.URL + "/health")
	if err != nil {
		t.Fatalf("GET /health failed: %v", err)
	}
	defer resp2.Body.Close()

	var health2 HealthResponse
	if err := json.NewDecoder(resp2.Body).Decode(&health2); err != nil {
		t.Fatalf("failed to decode health response: %v", err)
	}
	if health2.Status != "ok" || !health2.CarConnected || health2.OwnerConnected {
		t.Fatalf("expected car_connected=true, owner_connected=false, got %+v", health2)
	}
}

func TestInvalidRoleRejected(t *testing.T) {
	server, _ := startTestServer(t)

	cases := []struct {
		name string
		url  string
	}{
		{name: "missing role", url: wsURL(server, "")},
		{name: "unknown role", url: wsURL(server, "admin")},
		{name: "uppercase role", url: wsURL(server, "CAR")},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			conn, resp, err := websocket.DefaultDialer.Dial(tc.url, nil)
			if err == nil {
				_ = conn.Close()
				t.Fatalf("expected dial error for %s, but succeeded", tc.name)
			}
			if resp == nil || resp.StatusCode != http.StatusBadRequest {
				status := 0
				if resp != nil {
					status = resp.StatusCode
				}
				t.Fatalf("expected 400 Bad Request for %s, got %d (err=%v)", tc.name, status, err)
			}
		})
	}
}

func TestCarToOwnerRouting(t *testing.T) {
	server, _ := startTestServer(t)

	ownerConn := dialWS(t, wsURL(server, RoleOwner))
	ownerInit := readJSONMessage[StatusMessage](t, ownerConn)
	if !ownerInit.OwnerConnected || ownerInit.CarConnected {
		t.Fatalf("unexpected owner initial status: %+v", ownerInit)
	}

	carConn := dialWS(t, wsURL(server, RoleCar))
	_ = readJSONMessage[StatusMessage](t, carConn)
	ownerStatus := readJSONMessage[StatusMessage](t, ownerConn)
	if !ownerStatus.CarConnected || !ownerStatus.OwnerConnected {
		t.Fatalf("expected both connected in status, got %+v", ownerStatus)
	}

	// Send location update from car and verify owner receives it verbatim.
	loc := LocationMessage{
		Type:      MessageTypeLocation,
		Lat:       19.4326,
		Lng:       -99.1332,
		Speed:     10.5,
		Heading:   45.0,
		Timestamp: "2026-12-14T15:20:00Z",
	}
	if err := carConn.WriteJSON(loc); err != nil {
		t.Fatalf("failed to send location: %v", err)
	}

	gotLoc := readJSONMessage[LocationMessage](t, ownerConn)
	if gotLoc != loc {
		t.Fatalf("location mismatch: expected %+v, got %+v", loc, gotLoc)
	}

	// Send trip_event from car and verify owner receives it.
	tripEvent := TripEventMessage{
		Type:      MessageTypeTripEvent,
		Event:     "start",
		Timestamp: "2026-12-14T15:20:05Z",
	}
	if err := carConn.WriteJSON(tripEvent); err != nil {
		t.Fatalf("failed to send trip_event: %v", err)
	}

	gotTrip := readJSONMessage[TripEventMessage](t, ownerConn)
	if gotTrip != tripEvent {
		t.Fatalf("trip_event mismatch: expected %+v, got %+v", tripEvent, gotTrip)
	}
}

func TestStatusBroadcastsOnConnectAndDisconnect(t *testing.T) {
	server, _ := startTestServer(t)

	ownerConn := dialWS(t, wsURL(server, RoleOwner))
	s1 := readJSONMessage[StatusMessage](t, ownerConn)
	if s1.Type != MessageTypeStatus || s1.CarConnected || !s1.OwnerConnected || s1.Message != "owner connected" {
		t.Fatalf("unexpected status on owner connect: %+v", s1)
	}

	carConn := dialWS(t, wsURL(server, RoleCar))
	carStatus := readJSONMessage[StatusMessage](t, carConn)
	if carStatus.Type != MessageTypeStatus || !carStatus.CarConnected || !carStatus.OwnerConnected || carStatus.Message != "car connected" {
		t.Fatalf("unexpected status for car on car connect: %+v", carStatus)
	}
	ownerStatus := readJSONMessage[StatusMessage](t, ownerConn)
	if ownerStatus.Type != MessageTypeStatus || !ownerStatus.CarConnected || !ownerStatus.OwnerConnected || ownerStatus.Message != "car connected" {
		t.Fatalf("unexpected status for owner on car connect: %+v", ownerStatus)
	}

	// Disconnect car and verify owner gets disconnect status notification.
	if err := carConn.Close(); err != nil {
		t.Fatalf("failed to close car connection: %v", err)
	}

	disconnectStatus := readJSONMessage[StatusMessage](t, ownerConn)
	if disconnectStatus.Type != MessageTypeStatus || disconnectStatus.CarConnected || !disconnectStatus.OwnerConnected || disconnectStatus.Message != "car disconnected" {
		t.Fatalf("unexpected status on car disconnect: %+v", disconnectStatus)
	}
}

func TestReconnectionReplacement(t *testing.T) {
	server, _ := startTestServer(t)

	ownerConn := dialWS(t, wsURL(server, RoleOwner))
	_ = readJSONMessage[StatusMessage](t, ownerConn)

	carConn1 := dialWS(t, wsURL(server, RoleCar))
	_ = readJSONMessage[StatusMessage](t, carConn1)
	_ = readJSONMessage[StatusMessage](t, ownerConn)

	// Connect a second car client; the first should be cleanly closed and replaced.
	carConn2 := dialWS(t, wsURL(server, RoleCar))
	sCar2 := readJSONMessage[StatusMessage](t, carConn2)
	if !sCar2.CarConnected || !sCar2.OwnerConnected || sCar2.Message != "car connected" {
		t.Fatalf("unexpected status for replacement car: %+v", sCar2)
	}
	sOwner := readJSONMessage[StatusMessage](t, ownerConn)
	if !sOwner.CarConnected || !sOwner.OwnerConnected || sOwner.Message != "car connected" {
		t.Fatalf("unexpected status for owner on car replacement: %+v", sOwner)
	}

	// Verify old car connection receives close / read error.
	_ = carConn1.SetReadDeadline(time.Now().Add(2 * time.Second))
	if _, _, err := carConn1.ReadMessage(); err == nil {
		t.Fatalf("expected old car connection to be closed, but read succeeded")
	}

	// Verify replacement car can route location messages to owner.
	loc := LocationMessage{
		Type:      MessageTypeLocation,
		Lat:       20.6597,
		Lng:       -103.3496,
		Speed:     15.2,
		Heading:   180.0,
		Timestamp: "2026-12-14T15:25:00Z",
	}
	if err := carConn2.WriteJSON(loc); err != nil {
		t.Fatalf("failed to write location from replacement car: %v", err)
	}

	gotLoc := readJSONMessage[LocationMessage](t, ownerConn)
	if gotLoc != loc {
		t.Fatalf("location from replacement car mismatch: expected %+v, got %+v", loc, gotLoc)
	}
}
