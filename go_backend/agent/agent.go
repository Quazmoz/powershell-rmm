// agent.go
package main

import (
	"context"
	"encoding/json"
	"errors"
	"github.com/Quazmoz/powershell-rmm/go_backend/internal/localconfig"
	"log"
	"net/http"
	"os"
	"os/exec"
	"runtime"
	"strconv"
	"strings"
	"time"

	"github.com/gorilla/websocket"
)

// AgentCommand defines the structure for commands received from the server.
type AgentCommand struct {
	RequestID string            `json:"requestID"`
	Action    string            `json:"action"`
	Params    map[string]string `json:"params,omitempty"`
}

// AgentResponse defines the structure for responses sent back to the server.
type AgentResponse struct {
	RequestID string      `json:"requestID"`
	Action    string      `json:"action"`
	Status    string      `json:"status"` // "success" or "error"
	Error     string      `json:"error,omitempty"`
	Data      interface{} `json:"data,omitempty"`
}

// DiskUsage holds disk space information in bytes.
type DiskUsage struct {
	Total uint64 `json:"total"`
	Used  uint64 `json:"used"`
	Free  uint64 `json:"free"`
}

// OSInfo holds OS type and version information.
type OSInfo struct {
	Type    string `json:"type"`
	Version string `json:"version"`
}

func getAgentID() string {
	hostname, err := os.Hostname()
	if err != nil {
		log.Println("Could not get hostname, using 'unknown-agent'")
		return "unknown-agent"
	}
	return hostname
}

func executeCommand(cmd AgentCommand, conn *websocket.Conn) {
	log.Printf("Executing command '%s' for RequestID: %s", cmd.Action, cmd.RequestID)

	response := AgentResponse{
		RequestID: cmd.RequestID,
		Action:    cmd.Action,
	}

	switch cmd.Action {
	case "reboot":
		response.Status = "error"
		response.Error = "Reboot is disabled in the read-only prototype."
	case "os_info":
		osType := runtime.GOOS
		osVersion := "unknown"
		if osType == "windows" {
			cmd := exec.Command("cmd", "/C", "ver")
			output, err := cmd.CombinedOutput()
			if err == nil {
				osVersion = strings.TrimSpace(string(output))
			}
		} else if osType == "darwin" {
			// macOS: get marketing name, version, and codename if available
			productNameCmd := exec.Command("/usr/bin/sw_vers", "-productName")
			productVersionCmd := exec.Command("/usr/bin/sw_vers", "-productVersion")
			productExtraCmd := exec.Command("/usr/bin/sw_vers", "-productVersionExtra")

			productName, _ := productNameCmd.CombinedOutput()
			productVersion, _ := productVersionCmd.CombinedOutput()
			productExtra, _ := productExtraCmd.CombinedOutput()

			name := strings.TrimSpace(string(productName))
			version := strings.TrimSpace(string(productVersion))
			extra := strings.TrimSpace(string(productExtra))
			if extra != "" {
				osVersion = name + " " + extra + " " + version
			} else {
				osVersion = name + " " + version
			}
		} else {
			ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			defer cancel()
			cmd := exec.CommandContext(ctx, "/usr/bin/uname", "-sr")
			output, err := cmd.CombinedOutput()
			if err == nil && ctx.Err() == nil {
				osVersion = strings.TrimSpace(string(output))
			} else if ctx.Err() == context.DeadlineExceeded {
				osVersion = "timeout"
			} else {
				osVersion = "unknown"
			}
		}
		response.Status = "success"
		response.Data = OSInfo{
			Type:    osType,
			Version: osVersion,
		}
		err := conn.WriteJSON(response)
		if err != nil {
			log.Printf("Failed to send os_info response: %v", err)
		}
		return

	case "diskSpace":
		var disk DiskUsage
		var err error
		if runtime.GOOS == "windows" {
			disk, err = getDiskUsageWindows()
		} else {
			disk, err = getDiskUsageUnix()
		}

		if err != nil {
			response.Status = "error"
			response.Error = err.Error()
		} else {
			response.Status = "success"
			response.Data = disk
		}

	default:
		log.Printf("Unknown command received: %s", cmd.Action)
		response.Status = "error"
		response.Error = "Unknown command: " + cmd.Action
	}

	log.Printf("Sending response for RequestID: %s", cmd.RequestID)
	if err := conn.WriteJSON(response); err != nil {
		log.Println("Error sending response JSON:", err)
	}
}

func getDiskUsageWindows() (DiskUsage, error) {
	var total, free uint64
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "wmic", "logicaldisk", "where", "drivetype=3", "get", "size,freespace")
	output, err := cmd.CombinedOutput()
	if err != nil {
		return DiskUsage{}, err
	}
	lines := strings.Split(string(output), "\n")
	for _, line := range lines {
		fields := strings.Fields(line)
		if len(fields) == 2 {
			freeSpace, errF := strconv.ParseUint(fields[0], 10, 64)
			totalSize, errS := strconv.ParseUint(fields[1], 10, 64)
			if errF == nil && errS == nil {
				total += totalSize
				free += freeSpace
			}
		}
	}
	if total == 0 || free > total {
		return DiskUsage{}, errors.New("invalid disk usage")
	}
	return DiskUsage{Total: total, Free: free, Used: total - free}, nil
}

func getDiskUsageUnix() (DiskUsage, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "df", "-k", "/")
	output, err := cmd.CombinedOutput()
	if err != nil {
		return DiskUsage{}, err
	}
	lines := strings.Split(string(output), "\n")
	if len(lines) < 2 {
		return DiskUsage{}, errors.New("invalid df output")
	}
	fields := strings.Fields(lines[1])
	if len(fields) < 4 {
		return DiskUsage{}, errors.New("invalid df fields")
	}
	total, err := strconv.ParseUint(fields[1], 10, 64)
	if err != nil {
		return DiskUsage{}, err
	}
	free, err := strconv.ParseUint(fields[3], 10, 64)
	if err != nil {
		return DiskUsage{}, err
	}
	if free > total {
		return DiskUsage{}, errors.New("invalid disk usage")
	}
	used := total - free
	return DiskUsage{
		Total: total * 1024,
		Used:  used * 1024,
		Free:  free * 1024,
	}, nil
}

func main() {
	agentID := getAgentID()
	log.Printf("Starting agent with ID: %s", agentID)

	token := os.Getenv("RMM_AGENT_TOKEN")
	if !localconfig.ValidToken(token) {
		log.Fatal("set RMM_AGENT_TOKEN to 32–256 non-whitespace ASCII characters")
	}
	u, err := localconfig.AgentURL(os.Getenv("RMM_AGENT_URL"))
	if err != nil {
		log.Fatal(err)
	}
	headers := http.Header{"Authorization": []string{"Bearer " + token}}
	q := u.Query()
	q.Set("id", agentID)
	u.RawQuery = q.Encode()

	for {
		log.Printf("Connecting to server at %s", u.String())
		c, _, err := websocket.DefaultDialer.Dial(u.String(), headers)
		if err != nil {
			log.Println("Dial error:", err)
			log.Println("Retrying in 15 seconds...")
			time.Sleep(15 * time.Second)
			continue
		}
		log.Println("Successfully connected to server.")

		func() {
			defer c.Close()
			c.SetReadLimit(64 * 1024)
			for {
				_, message, err := c.ReadMessage()
				if err != nil {
					log.Println("Read error:", err)
					return
				}

				var cmd AgentCommand
				if err := json.Unmarshal(message, &cmd); err != nil {
					log.Println("Error unmarshaling command:", err)
					continue
				}
				executeCommand(cmd, c)
			}
		}()

		log.Println("Disconnected from server. Retrying connection...")
		time.Sleep(5 * time.Second)
	}
}
