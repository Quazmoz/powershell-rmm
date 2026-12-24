package localconfig

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestListenAddress(t *testing.T) {
	for _, value := range []string{"0.0.0.0:8080", ":8080", "192.0.2.1:8080", "localhost:8080", "127.0.0.1:0"} {
		if _, err := ListenAddress(value); err == nil {
			t.Errorf("accepted %q", value)
		}
	}
	for _, value := range []string{"", "127.0.0.1:8080", "[::1]:8080"} {
		if _, err := ListenAddress(value); err != nil {
			t.Errorf("rejected %q: %v", value, err)
		}
	}
}

func TestAgentURL(t *testing.T) {
	for _, value := range []string{"ws://example.com:8080/ws", "ws://127.0.0.1:8080/ws?token=x", "ws://user@127.0.0.1:8080/ws", "ws://127.0.0.1:8080/other", "http://127.0.0.1:8080/ws"} {
		if _, err := AgentURL(value); err == nil {
			t.Errorf("accepted %q", value)
		}
	}
	if _, err := AgentURL(""); err != nil {
		t.Fatal(err)
	}
}
func TestAuthorized(t *testing.T) {
	token := strings.Repeat("a", 32)
	req := httptest.NewRequest("GET", "/", nil)
	if Authorized(req, token) || Authorized(req, "") {
		t.Fatal("missing credential accepted")
	}
	req.Header.Set("Authorization", "Bearer "+token)
	if !Authorized(req, token) || Authorized(req, strings.Repeat("b", 32)) {
		t.Fatal("wrong authentication result")
	}
	for _, v := range []string{"", "short", strings.Repeat("a", 32) + " ", "\n" + token} {
		if ValidToken(v) {
			t.Errorf("accepted invalid token")
		}
	}
}
