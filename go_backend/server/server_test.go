package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

var operator = strings.Repeat("a", 32)
var agent = strings.Repeat("b", 32)

func call(t *testing.T, h http.Handler, path, method, token string) *httptest.ResponseRecorder {
	t.Helper()
	r := httptest.NewRequest(method, path, nil)
	if token != "" {
		r.Header.Set("Authorization", "Bearer "+token)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}
func TestRoleSeparationAndReadOnly(t *testing.T) {
	h := newHub(operator, agent).routes()
	for _, token := range []string{"", agent, strings.Repeat("c", 32)} {
		if w := call(t, h, "/api/listAgents", "GET", token); w.Code != 401 {
			t.Fatalf("list: %d", w.Code)
		}
		if w := call(t, h, "/api/agents/node/diskSpace", "POST", token); w.Code != 401 {
			t.Fatalf("command: %d", w.Code)
		}
	}
	if w := call(t, h, "/api/listAgents", "GET", operator); w.Code != 200 || w.Body.String() != "{\"agents\":[]}\n" {
		t.Fatalf("list: %d %s", w.Code, w.Body.String())
	}
	if w := call(t, h, "/api/agents/node/reboot", "POST", operator); w.Code != 403 {
		t.Fatalf("reboot: %d", w.Code)
	}
	if w := call(t, h, "/api/agents/node/diskSpace", "GET", operator); w.Code != 405 {
		t.Fatalf("wrong method: %d", w.Code)
	}
	if w := call(t, h, "/ws?id=node", "GET", operator); w.Code != 401 {
		t.Fatalf("operator enrolled agent: %d", w.Code)
	}
}
func TestAuthenticatedLocalRoundTrip(t *testing.T) {
	srv := httptest.NewServer(newHub(operator, agent).routes())
	defer srv.Close()
	dialer := websocket.Dialer{HandshakeTimeout: 2 * time.Second}
	ws := "ws" + strings.TrimPrefix(srv.URL, "http") + "/ws?id=test-node"
	headers := http.Header{"Authorization": []string{"Bearer " + agent}}
	bad := http.Header{"Authorization": []string{"Bearer " + agent}, "Origin": []string{"http://example.com"}}
	if c, resp, err := dialer.Dial(ws, bad); err == nil {
		c.Close()
		t.Fatal("browser origin accepted")
	} else if resp == nil || resp.StatusCode != 403 {
		t.Fatalf("unexpected origin rejection: %v", err)
	}
	c, _, err := dialer.Dial(ws, headers)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if dup, response, err := dialer.Dial(ws, headers); err == nil {
		dup.Close()
		t.Fatal("duplicate accepted")
	} else if response == nil || response.StatusCode != 409 {
		t.Fatalf("duplicate: %v", err)
	}
	c.SetReadDeadline(time.Now().Add(3 * time.Second))
	errCh := make(chan error, 1)
	go func() {
		var cmd AgentCommand
		if err := c.ReadJSON(&cmd); err != nil {
			errCh <- err
			return
		}
		resp := AgentResponse{RequestID: cmd.RequestID, Action: cmd.Action, Status: "success", Data: json.RawMessage(`{"total":100,"used":50,"free":50}`)}
		errCh <- c.WriteJSON(resp)
	}()
	req, _ := http.NewRequest("POST", srv.URL+"/api/agents/test-node/diskSpace", nil)
	req.Header.Set("Authorization", "Bearer "+operator)
	res, err := (&http.Client{Timeout: 4 * time.Second}).Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if err := <-errCh; err != nil {
		t.Fatal(err)
	}
	var out AgentResponse
	if res.StatusCode != 200 || json.NewDecoder(res.Body).Decode(&out) != nil || out.Status != "success" {
		t.Fatalf("unexpected result: %d", res.StatusCode)
	}
}
