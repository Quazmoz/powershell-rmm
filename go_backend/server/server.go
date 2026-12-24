// Local, read-only development hub. Do not expose this listener to a network.
package main

import (
	"encoding/json"
	"log"
	"net/http"
	"os"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/Quazmoz/powershell-rmm/go_backend/internal/localconfig"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
)

type AgentCommand struct {
	RequestID string `json:"requestID"`
	Action    string `json:"action"`
}
type AgentResponse struct {
	RequestID string          `json:"requestID"`
	Action    string          `json:"action"`
	Status    string          `json:"status"`
	Error     string          `json:"error,omitempty"`
	Data      json.RawMessage `json:"data,omitempty"`
}
type Client struct {
	ID       string
	Conn     *websocket.Conn
	writeMux sync.Mutex
}
type pendingRequest struct {
	client *Client
	action string
	reply  chan AgentResponse
}
type Hub struct {
	clients       map[string]*Client
	clientsMux    sync.RWMutex
	upgrader      websocket.Upgrader
	pending       map[string]pendingRequest
	pendingMux    sync.Mutex
	operatorToken string
	agentToken    string
}

func newHub(operatorToken, agentToken string) *Hub {
	return &Hub{
		clients:       make(map[string]*Client),
		pending:       make(map[string]pendingRequest),
		operatorToken: operatorToken,
		agentToken:    agentToken,
		upgrader: websocket.Upgrader{CheckOrigin: func(r *http.Request) bool {
			// The native Go agent does not send an Origin. Reject browser origins.
			return r.Header.Get("Origin") == ""
		}, HandshakeTimeout: 5 * time.Second},
	}
}
func (h *Hub) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/ws", h.handleAgentConnection)
	mux.HandleFunc("/api/agents/", h.handleAPICommands)
	mux.HandleFunc("/api/listAgents", h.handleListAgents)
	return mux
}
func validAgentID(id string) bool {
	if len(id) == 0 || len(id) > 253 {
		return false
	}
	for _, r := range id {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_' || r == '.') {
			return false
		}
	}
	return id != "." && id != ".."
}
func (h *Hub) handleAgentConnection(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	if !localconfig.Authorized(r, h.agentToken) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	agentID := r.URL.Query().Get("id")
	if !validAgentID(agentID) {
		http.Error(w, "invalid agent ID", http.StatusBadRequest)
		return
	}
	h.clientsMux.Lock()
	if _, exists := h.clients[agentID]; exists {
		h.clientsMux.Unlock()
		http.Error(w, "agent already connected", http.StatusConflict)
		return
	}
	conn, err := h.upgrader.Upgrade(w, r, nil)
	if err != nil {
		h.clientsMux.Unlock()
		return
	}
	client := &Client{ID: agentID, Conn: conn}
	h.clients[agentID] = client
	h.clientsMux.Unlock()
	defer func() {
		conn.Close()
		h.clientsMux.Lock()
		if h.clients[agentID] == client {
			delete(h.clients, agentID)
		}
		h.clientsMux.Unlock()
	}()
	conn.SetReadLimit(64 * 1024)
	for {
		_, message, err := conn.ReadMessage()
		if err != nil {
			return
		}
		var resp AgentResponse
		if json.Unmarshal(message, &resp) != nil {
			continue
		}
		h.pendingMux.Lock()
		if p, ok := h.pending[resp.RequestID]; ok && p.client == client && p.action == resp.Action {
			// Duplicate replies and abandoned requests must not block the hub.
			select {
			case p.reply <- resp:
			default:
			}
		}
		h.pendingMux.Unlock()
	}
}
func (h *Hub) handleAPICommands(w http.ResponseWriter, r *http.Request) {
	if !localconfig.Authorized(r, h.operatorToken) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/agents/"), "/")
	if len(parts) != 2 || !validAgentID(parts[0]) {
		http.Error(w, "invalid agent path", http.StatusBadRequest)
		return
	}
	id, action := parts[0], parts[1]
	if action != "diskSpace" && action != "os_info" {
		http.Error(w, "action not supported in this read-only prototype", http.StatusForbidden)
		return
	}
	if (action == "diskSpace" && r.Method != http.MethodPost) || (action == "os_info" && r.Method != http.MethodGet) {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	h.clientsMux.RLock()
	client := h.clients[id]
	h.clientsMux.RUnlock()
	if client == nil {
		http.Error(w, "agent not connected", http.StatusNotFound)
		return
	}
	command := AgentCommand{RequestID: uuid.NewString(), Action: action}
	p := pendingRequest{client: client, action: action, reply: make(chan AgentResponse, 1)}
	h.pendingMux.Lock()
	h.pending[command.RequestID] = p
	h.pendingMux.Unlock()
	defer func() { h.pendingMux.Lock(); delete(h.pending, command.RequestID); h.pendingMux.Unlock() }()
	client.writeMux.Lock()
	client.Conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	err := client.Conn.WriteJSON(command)
	client.writeMux.Unlock()
	if err != nil {
		http.Error(w, "agent unavailable", http.StatusBadGateway)
		return
	}
	timer := time.NewTimer(15 * time.Second)
	defer timer.Stop()
	select {
	case resp := <-p.reply:
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(resp)
	case <-timer.C:
		http.Error(w, "agent response timed out", http.StatusGatewayTimeout)
	case <-r.Context().Done():
	}
}
func (h *Hub) handleListAgents(w http.ResponseWriter, r *http.Request) {
	if !localconfig.Authorized(r, h.operatorToken) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	if r.Method != http.MethodGet {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	h.clientsMux.RLock()
	ids := make([]string, 0, len(h.clients))
	for id := range h.clients {
		ids = append(ids, id)
	}
	h.clientsMux.RUnlock()
	sort.Strings(ids)
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]interface{}{"agents": ids})
}
func main() {
	operatorToken, agentToken := os.Getenv("RMM_OPERATOR_TOKEN"), os.Getenv("RMM_AGENT_TOKEN")
	if !localconfig.ValidToken(operatorToken) || !localconfig.ValidToken(agentToken) || operatorToken == agentToken {
		log.Fatal("set distinct RMM_OPERATOR_TOKEN and RMM_AGENT_TOKEN values, each 32–256 non-whitespace ASCII characters")
	}
	addr, err := localconfig.ListenAddress(os.Getenv("RMM_LISTEN_ADDR"))
	if err != nil {
		log.Fatal(err)
	}
	h := newHub(operatorToken, agentToken)
	server := &http.Server{Addr: addr, Handler: h.routes(), ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 10 * time.Second, WriteTimeout: 25 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 16 * 1024}
	log.Printf("Local read-only hub listening on %s", addr)
	log.Fatal(server.ListenAndServe())
}
