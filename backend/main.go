package main

import (
	"log"
	"net/http"
	"os"

	"github.com/gin-gonic/gin"
	"github.com/gorilla/websocket"
)

var wsUpgrader = websocket.Upgrader{
	ReadBufferSize:  1024,
	WriteBufferSize: 1024,
	CheckOrigin: func(r *http.Request) bool {
		return true
	},
}

func corsMiddleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Header("Access-Control-Allow-Origin", "*")
		c.Header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
		c.Header("Access-Control-Allow-Headers", "Origin, Content-Type, Accept, Authorization, X-Requested-With")

		if c.Request.Method == http.MethodOptions {
			c.AbortWithStatus(http.StatusNoContent)
			return
		}

		c.Next()
	}
}

// SetupRouter configures all HTTP and WebSocket routes for the backend server.
func SetupRouter(hub *Hub) *gin.Engine {
	router := gin.New()
	router.Use(gin.Logger(), gin.Recovery(), corsMiddleware())

	router.GET("/health", func(c *gin.Context) {
		carConnected, ownerConnected := hub.Status()
		c.JSON(http.StatusOK, HealthResponse{
			Status:         "ok",
			CarConnected:   carConnected,
			OwnerConnected: ownerConnected,
		})
	})

	router.GET("/ws", func(c *gin.Context) {
		role := c.Query("role")
		if role != RoleCar && role != RoleOwner {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "invalid or missing role; must be 'car' or 'owner'",
			})
			return
		}

		conn, err := wsUpgrader.Upgrade(c.Writer, c.Request, nil)
		if err != nil {
			log.Printf("websocket upgrade failed for role %s: %v", role, err)
			return
		}

		client := NewClient(role, conn, hub)
		hub.Register(client)

		go client.writePump()
		go client.readPump()
	})

	return router
}

func main() {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	hub := NewHub()
	router := SetupRouter(hub)

	addr := ":" + port
	log.Printf("GPS Car Tracker WebSocket server listening on %s", addr)
	if err := router.Run(addr); err != nil {
		log.Fatalf("server failed: %v", err)
	}
}
