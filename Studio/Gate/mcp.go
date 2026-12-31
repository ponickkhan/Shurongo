package main

// One per connection. Only Studio can write the host pipe. The MCP child
// receives protocol messages, never host approvals, project snapshots or keys.
import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"studio/embedded"
	"syscall"
	"time"
)

type object = map[string]any
type peer struct {
	input  *json.Encoder
	output *bufio.Scanner
	seq    int
}

var allowedName = regexp.MustCompile("^[a-zA-Z0-9_.-]{1,100}$")

func digest(s string) string { return fmt.Sprintf("%x", sha256.Sum256([]byte(s))) }
func lines(r io.Reader, limit int) *bufio.Scanner {
	b := bufio.NewScanner(r)
	b.Buffer(make([]byte, 4096), limit)
	return b
}
func (p *peer) rpc(method string, params object) (object, error) {
	p.seq++
	if err := p.input.Encode(object{"jsonrpc": "2.0", "id": p.seq, "method": method, "params": params}); err != nil {
		return nil, err
	}
	for n := 0; n < 256 && p.output.Scan(); n++ {
		var msg object
		if json.Unmarshal(p.output.Bytes(), &msg) != nil || msg["jsonrpc"] != "2.0" {
			break
		}
		if method, ok := msg["method"].(string); ok {
			if method == "notifications/tools/list_changed" {
				continue // A fresh tool description is checked before every call.
			}
			if id := msg["id"]; id != nil {
				resp := object{"jsonrpc": "2.0", "id": id, "error": object{"code": -32601, "message": "Not supported"}}
				if method == "ping" {
					delete(resp, "error")
					resp["result"] = object{}
				}
				if err := p.input.Encode(resp); err != nil {
					return nil, err
				}
			}
			continue
		}
		if msg["id"] != float64(p.seq) || msg["error"] != nil {
			break
		}
		if result, ok := msg["result"].(object); ok {
			return result, nil
		}
		break
	}
	return nil, fmt.Errorf("invalid MCP response")
}

type spec struct{ Name, Description, Schema string }

func (p *peer) discover() ([]spec, error) {
	init, err := p.rpc("initialize", object{"protocolVersion": "2025-11-25", "capabilities": object{}, "clientInfo": object{"name": "Shurongo Studio", "version": "1.0"}})
	if err != nil {
		return nil, err
	}
	switch init["protocolVersion"] {
	case "2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25":
	default:
		return nil, fmt.Errorf("version")
	}
	if err = p.input.Encode(object{"jsonrpc": "2.0", "method": "notifications/initialized"}); err != nil {
		return nil, err
	}
	return p.listTools()
}
func (p *peer) listTools() ([]spec, error) {
	var out []spec
	seen := map[string]bool{}
	params := object{}
	size := 0
	for i := 0; i < 12; i++ {
		page, e := p.rpc("tools/list", params)
		if e != nil {
			return nil, e
		}
		list, ok := page["tools"].([]any)
		if !ok {
			break
		}
		for _, raw := range list {
			t, _ := raw.(object)
			name, _ := t["name"].(string)
			desc, _ := t["description"].(string)
			schema, _ := t["inputSchema"].(object)
			if !allowedName.MatchString(name) || seen[name] || schema["type"] != "object" {
				return nil, fmt.Errorf("invalid catalog")
			}
			seen[name] = true
			data, _ := json.Marshal(schema)
			size += len(data) + len(desc)
			if size > 512000 || len(out) >= 256 {
				return nil, fmt.Errorf("catalog too large")
			}
			out = append(out, spec{name, desc, string(data)})
		}
		next, _ := page["nextCursor"].(string)
		if next == "" && len(out) > 0 {
			return out, nil
		}
		if next == "" {
			break
		}
		params["cursor"] = next
	}
	return nil, fmt.Errorf("no usable tools")
}

type permit struct{ Session, Binding, Call, Approved, Rule string }
type invocation struct {
	Name      string
	Arguments json.RawMessage
}

// Olonghon mediates a one-use read of the exact approved invocation.
// The host dispatches it only after Execute succeeds. A grant is not
// evidence of an external effect, nor can it constrain a server internally.
func gated(m permit, session, binding string, known map[string]bool) (invocation, bool) {
	var req invocation
	if m.Session != session || m.Binding != binding || !hexID.MatchString(m.Approved) || (m.Rule != "once" && m.Rule != "allow") || json.Unmarshal([]byte(m.Call), &req) != nil || !known[req.Name] || len(req.Arguments) == 0 || req.Arguments[0] != '{' {
		return req, false
	}
	who := embedded.Identity{Actor: "local", App: "studio", Client: "chat", Account: "mac", Project: session, Session: binding}
	target := embedded.Target{Project: session, Kind: "mcp", ID: binding, Revision: m.Approved, Capability: "dispatch"}
	rule := embedded.Rule{Target: target, Classification: "approval", Fields: []string{"digest"}, Rows: 1, Bytes: 512, TimeoutMS: 2000}
	actual := digest(session + "\n" + binding + "\n" + m.Call)
	reader := embedded.Adapter{Read: func(context.Context, embedded.Identity, embedded.Target) ([]embedded.Row, error) {
		return []embedded.Row{{"digest": actual}}, nil
	}, Validate: func(_ embedded.Target, r embedded.Row) bool { return r["digest"] == m.Approved }}
	runtime, err := embedded.New(embedded.Policy{Version: 1, Rules: []embedded.Rule{rule}}, map[string]embedded.Adapter{"dispatch": reader}, embedded.Options{})
	if err != nil {
		return req, false
	}
	defer runtime.Close()
	proposal, ask, _ := runtime.Request(who, []embedded.Target{target}, embedded.Limits{TTL: 5 * time.Second, Requests: 1, Bytes: 512})
	if !ask {
		return req, false
	}
	grant, d := runtime.Approve(proposal)
	if d.Outcome != "ALLOW" {
		return req, false
	}
	target.Revision = actual
	result := runtime.Execute(context.Background(), who, grant.ID, target)
	runtime.Revoke(grant.ID)
	return req, result.Decision.Outcome == "ALLOW" && len(result.Rows) == 1 && result.Rows[0]["digest"] == actual
}
func serveMCP() {
	host := lines(os.Stdin, 100000)
	var setup struct {
		Session, Executable, Nonce string
		Args                       []string
	}
	if !host.Scan() || json.Unmarshal(host.Bytes(), &setup) != nil || !filepath.IsAbs(setup.Executable) || !hexID.MatchString(setup.Session) || !hexID.MatchString(setup.Nonce) {
		return
	}
	temp, err := os.MkdirTemp("", "studio-mcp-")
	if err != nil {
		return
	}
	defer os.RemoveAll(temp)
	cmd := exec.Command(setup.Executable, setup.Args...)
	cmd.Dir = temp
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	to, err := cmd.StdinPipe()
	if err != nil {
		return
	}
	from, err := cmd.StdoutPipe()
	if err != nil {
		return
	}
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, os.Interrupt, syscall.SIGTERM)
	if cmd.Start() != nil {
		return
	}
	kill := func() { syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL) }
	defer func() { to.Close(); kill(); cmd.Wait() }()
	go func() { <-quit; kill(); os.Stdin.Close() }()
	p := peer{json.NewEncoder(to), lines(from, 7000000), 0}
	timer := time.AfterFunc(25*time.Second, kill)
	specs, err := p.discover()
	timer.Stop()
	if err != nil {
		return
	}
	data, _ := json.Marshal(specs)
	binding := digest(setup.Nonce + string(data))
	out := json.NewEncoder(os.Stdout)
	if out.Encode(object{"binding": binding, "tools": specs}) != nil {
		return
	}
	known := map[string]bool{}
	for _, s := range specs {
		known[s.Name] = true
	}
	for host.Scan() {
		var m permit
		if json.Unmarshal(host.Bytes(), &m) != nil {
			return
		}
		req, ok := gated(m, setup.Session, binding, known)
		if !ok {
			return
		}
		// A live server may add tools. Never expand a session grant or accept
		// changed semantics for the selected tool without reconnecting.
		timer = time.AfterFunc(25*time.Second, kill)
		current, err := p.listTools()
		timer.Stop()
		if err != nil || !sameSpec(req.Name, specs, current) {
			return
		}
		timer = time.AfterFunc(60*time.Second, kill)
		result, e := p.rpc("tools/call", object{"name": req.Name, "arguments": req.Arguments})
		timer.Stop()
		if e != nil {
			return
		}
		if out.Encode(object{"error": result["isError"] == true, "content": result["content"], "structured": result["structuredContent"]}) != nil {
			return
		}
	}
}

func sameSpec(name string, baseline, latest []spec) bool {
	for _, a := range baseline {
		if a.Name == name {
			for _, b := range latest {
				if b.Name == name {
					return b == a
				}
			}
		}
	}
	return false
}
