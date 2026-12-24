// Package localconfig keeps the development transport on the loopback interface.
package localconfig

import (
	"crypto/subtle"
	"errors"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
)

func ValidToken(value string) bool {
	return len(value) >= 32 && len(value) <= 256 && strings.IndexFunc(value, func(r rune) bool {
		return r < 33 || r > 126
	}) == -1
}

func Authorized(r *http.Request, token string) bool {
	return ValidToken(token) && subtle.ConstantTimeCompare(
		[]byte(r.Header.Get("Authorization")), []byte("Bearer "+token)) == 1
}

func loopbackAddress(address string) bool {
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return false
	}
	ip := net.ParseIP(host)
	n, err := strconv.Atoi(port)
	return ip != nil && ip.IsLoopback() && err == nil && n > 0 && n <= 65535
}

func ListenAddress(value string) (string, error) {
	if value == "" {
		value = "127.0.0.1:8080"
	}
	if !loopbackAddress(value) {
		return "", errors.New("listen address must be a literal loopback address with a valid port")
	}
	return value, nil
}

func AgentURL(value string) (*url.URL, error) {
	if value == "" {
		value = "ws://127.0.0.1:8080/ws"
	}
	u, err := url.Parse(value)
	if err != nil || u.Scheme != "ws" || u.User != nil || u.Path != "/ws" ||
		u.RawQuery != "" || u.Fragment != "" || !loopbackAddress(u.Host) {
		return nil, errors.New("agent URL must be a loopback ws:// address ending in /ws")
	}
	return u, nil
}
