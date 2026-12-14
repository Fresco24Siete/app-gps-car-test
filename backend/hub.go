package main

import (
	"encoding/json"
	"log"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

const (
	defaultWriteWait      = 10 * time.Second
	defaultPongWait       = 60 * time.Second
	defaultPingPeriod     = (defaultPongWait * 9) / 10
	defaultMaxMessageSize = 8192
	sendBufferSize        = 256
)

// Client represents a single connected WebSocket client with a role ("car" or "owner").
type Client struct {
	role      string
	conn      *websocket.Conn
	send      chan []byte
	done      chan struct{}
	closeOnce sync.Once
	hub       *Hub
}

// NewClient creates a new WebSocket client bound to a Hub.
func NewClient(role string, conn *websocket.Conn, hub *Hub) *Client {
	return &Client{
		role: role,
		conn: conn,
		send: make(chan []byte, sendBufferSize),
		done: make(chan struct{}),
		hub:  hub,
	}
}

func (c *Client) close() {
	c.closeOnce.Do(func() {
		close(c.done)
	})
}

func (c *Client) enqueue(msg []byte) bool {
	select {
	case <-c.done:
		return false
	case c.send <- msg:
		return true
	default:
		log.Printf("send buffer full for %s client, dropping message", c.role)
		return false
	}
}

// readPump pumps messages from the WebSocket connection to the Hub.
func (c *Client) readPump() {
	defer func() {
		c.hub.Unregister(c)
		c.close()
		_ = c.conn.Close()
	}()

	c.conn.SetReadLimit(c.hub.maxMessageSize)
	_ = c.conn.SetReadDeadline(time.Now().Add(c.hub.pongWait))
	c.conn.SetPongHandler(func(string) error {
		return c.conn.SetReadDeadline(time.Now().Add(c.hub.pongWait))
	})

	for {
		msgType, message, err := c.conn.ReadMessage()
		if err != nil {
			if websocket.IsUnexpectedCloseError(
				err,
				websocket.CloseGoingAway,
				websocket.CloseNormalClosure,
				websocket.CloseAbnormalClosure,
			) {
				log.Printf("websocket read error (%s): %v", c.role, err)
			}
			break
		}

		if msgType != websocket.TextMessage {
			continue
		}

		if c.role == RoleCar {
			c.hub.HandleCarMessage(message)
		}
	}
}

// writePump pumps messages and periodic keepalive pings from the Hub to the WebSocket connection.
func (c *Client) writePump() {
	ticker := time.NewTicker(c.hub.pingPeriod)
	defer func() {
		ticker.Stop()
		_ = c.conn.Close()
	}()

	for {
		select {
		case <-c.done:
			_ = c.conn.SetWriteDeadline(time.Now().Add(c.hub.writeWait))
			_ = c.conn.WriteMessage(
				websocket.CloseMessage,
				websocket.FormatCloseMessage(websocket.CloseNormalClosure, "connection closed"),
			)
			return
		case msg := <-c.send:
			_ = c.conn.SetWriteDeadline(time.Now().Add(c.hub.writeWait))
			if err := c.conn.WriteMessage(websocket.TextMessage, msg); err != nil {
				return
			}
		case <-ticker.C:
			_ = c.conn.SetWriteDeadline(time.Now().Add(c.hub.writeWait))
			if err := c.conn.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		}
	}
}

// Hub manages the active "car" and "owner" WebSocket connections in memory.
type Hub struct {
	mu    sync.RWMutex
	car   *Client
	owner *Client

	writeWait      time.Duration
	pongWait       time.Duration
	pingPeriod     time.Duration
	maxMessageSize int64
}

// NewHub creates a Hub with default keepalive settings.
func NewHub() *Hub {
	return &Hub{
		writeWait:      defaultWriteWait,
		pongWait:       defaultPongWait,
		pingPeriod:     defaultPingPeriod,
		maxMessageSize: defaultMaxMessageSize,
	}
}

// Status returns whether the car and owner clients are currently connected.
func (h *Hub) Status() (carConnected bool, ownerConnected bool) {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return h.car != nil, h.owner != nil
}

// Register registers a client for its role. If a client is already connected for that role,
// the previous connection is cleanly closed and replaced.
func (h *Hub) Register(client *Client) {
	var replaced *Client
	var targets []*Client

	h.mu.Lock()
	switch client.role {
	case RoleCar:
		replaced = h.car
		h.car = client
	case RoleOwner:
		replaced = h.owner
		h.owner = client
	default:
		h.mu.Unlock()
		return
	}

	carConnected := h.car != nil
	ownerConnected := h.owner != nil
	if h.car != nil {
		targets = append(targets, h.car)
	}
	if h.owner != nil {
		targets = append(targets, h.owner)
	}
	h.mu.Unlock()

	if replaced != nil {
		replaced.close()
	}

	h.sendStatus(targets, StatusMessage{
		Type:           MessageTypeStatus,
		CarConnected:   carConnected,
		OwnerConnected: ownerConnected,
		Message:        client.role + " connected",
	})
}

// Unregister removes a client if it is still the active connection for its role
// and notifies any remaining connected client.
func (h *Hub) Unregister(client *Client) {
	var targets []*Client

	h.mu.Lock()
	removed := false
	switch client.role {
	case RoleCar:
		if h.car == client {
			h.car = nil
			removed = true
		}
	case RoleOwner:
		if h.owner == client {
			h.owner = nil
			removed = true
		}
	}

	if !removed {
		h.mu.Unlock()
		return
	}

	carConnected := h.car != nil
	ownerConnected := h.owner != nil
	if h.car != nil {
		targets = append(targets, h.car)
	}
	if h.owner != nil {
		targets = append(targets, h.owner)
	}
	h.mu.Unlock()

	client.close()

	if len(targets) > 0 {
		h.sendStatus(targets, StatusMessage{
			Type:           MessageTypeStatus,
			CarConnected:   carConnected,
			OwnerConnected: ownerConnected,
			Message:        client.role + " disconnected",
		})
	}
}

// HandleCarMessage validates an incoming message from the car and forwards
// location and trip_event payloads directly to the owner client.
func (h *Hub) HandleCarMessage(raw []byte) {
	var incoming IncomingMessage
	if err := json.Unmarshal(raw, &incoming); err != nil {
		log.Printf("invalid JSON from car: %v", err)
		return
	}

	if incoming.Type != MessageTypeLocation && incoming.Type != MessageTypeTripEvent {
		return
	}

	h.mu.RLock()
	owner := h.owner
	h.mu.RUnlock()

	if owner != nil {
		owner.enqueue(raw)
	}
}

func (h *Hub) sendStatus(targets []*Client, status StatusMessage) {
	payload, err := json.Marshal(status)
	if err != nil {
		log.Printf("failed to marshal status message: %v", err)
		return
	}
	for _, target := range targets {
		target.enqueue(payload)
	}
}
