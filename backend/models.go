package main

const (
	RoleCar   = "car"
	RoleOwner = "owner"

	MessageTypeLocation  = "location"
	MessageTypeTripEvent = "trip_event"
	MessageTypeStatus    = "status"
)

// IncomingMessage is used to inspect the type of an incoming JSON message.
type IncomingMessage struct {
	Type string `json:"type"`
}

// LocationMessage represents a GPS coordinate update sent by the car client.
type LocationMessage struct {
	Type      string  `json:"type"`
	Lat       float64 `json:"lat"`
	Lng       float64 `json:"lng"`
	Speed     float64 `json:"speed"`
	Heading   float64 `json:"heading"`
	Timestamp string  `json:"timestamp"`
}

// TripEventMessage represents a trip lifecycle event ("start" or "end") sent by the car client.
type TripEventMessage struct {
	Type      string `json:"type"`
	Event     string `json:"event"`
	Timestamp string `json:"timestamp"`
}

// StatusMessage is broadcast by the server when a client connects or disconnects.
type StatusMessage struct {
	Type           string `json:"type"`
	CarConnected   bool   `json:"car_connected"`
	OwnerConnected bool   `json:"owner_connected"`
	Message        string `json:"message"`
}

// HealthResponse is returned by GET /health.
type HealthResponse struct {
	Status         string `json:"status"`
	CarConnected   bool   `json:"car_connected"`
	OwnerConnected bool   `json:"owner_connected"`
}
