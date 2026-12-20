// A stdio policy bridge. Only the parent can select a provider or answer
// approvals, on a channel separate from all model-controlled MCP traffic.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	flow "github.com/ponickkhan/olonghon/internal/mcpworkflow"
)

func main() {
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	if run(ctx, os.Args[1:]) != nil {
		os.Exit(1)
	}
}

var invalid = errors.New("invalid session")

// Only the local parent supplies this value, never a tool argument.
// Older hosts omit the field and retain their five-minute cap.
func hostLimit(minutes *int) (time.Duration, error) {
	if minutes == nil {
		return 5 * time.Minute, nil
	}
	switch *minutes {
	case 1, 5, 10, 15:
		return time.Duration(*minutes) * time.Minute, nil
	default:
		return 0, invalid
	}
}

func run(ctx context.Context, args []string) error {
	if len(args) < 1 {
		return invalid
	}
	if args[0] == "list" && len(args) == 3 {
		b, err := flow.Open(ctx, flow.Provider{Command: args[1], Checksum: args[2]})
		if err != nil {
			return err
		}
		defer b.Close()
		return json.NewEncoder(os.Stdout).Encode(b.Entries())
	}
	var p flow.Policy
	var check flow.Check
	switch args[0] {
	case "empty":
		// Unlinked folders never start a provider.
		server := mcp.NewServer(&mcp.Implementation{Name: "shurongo", Version: "1"}, nil)
		return server.Run(ctx, &mcp.StdioTransport{MaxLineLength: 32 << 10})
	case "host", "chat":
		// A chat may remain idle for hours. Its signed host checks current
		// permission before every request, dispatch and result.
		started := time.Now()
		f := os.NewFile(3, "parent")
		if f == nil {
			return invalid
		}
		conn, err := net.FileConn(f)
		f.Close()
		if err != nil {
			return err
		}
		defer conn.Close()
		dec := json.NewDecoder(conn)
		dec.DisallowUnknownFields()
		conn.SetDeadline(time.Now().Add(8 * time.Second))
		var config struct {
			flow.Policy
			Native        map[string]flow.Rule
			AccessMinutes *int
		}
		if dec.Decode(&config) != nil {
			return invalid
		}
		var stop context.CancelFunc
		if args[0] == "chat" {
			if config.AccessMinutes != nil {
				return invalid
			}
			ctx, stop = context.WithCancel(ctx)
		} else {
			limit, err := hostLimit(config.AccessMinutes)
			if err != nil {
				return err
			}
			ctx, stop = context.WithDeadline(ctx, started.Add(limit))
		}
		defer stop()
		p = config.Policy
		enc := json.NewEncoder(conn)
		var seq int
		send := func(call context.Context, e flow.Event) (bool, string) {
			seq++
			if call.Err() != nil || ctx.Err() != nil {
				return false, ""
			}
			if conn.SetDeadline(time.Now().Add(50*time.Second)) != nil || enc.Encode(struct {
				ID int
				flow.Event
			}{seq, e}) != nil {
				stop()
				return false, ""
			}
			var reply struct {
				ID       int
				Approved bool
				Value    string
			}
			if dec.Decode(&reply) != nil || reply.ID != seq {
				stop()
				return false, ""
			}
			return reply.Approved && call.Err() == nil && ctx.Err() == nil, reply.Value
		}
		check = func(call context.Context, e flow.Event) bool { ok, _ := send(call, e); return ok }
		if p.Provider.Command == "" {
			if len(config.Native) == 0 || len(p.Rules) != 0 {
				return invalid
			}
			server := mcp.NewServer(&mcp.Implementation{Name: "shurongo", Version: "1"}, nil)
			if err := addActions(server, config.Native, send); err != nil {
				return err
			}
			return server.Run(ctx, &mcp.StdioTransport{MaxLineLength: 32 << 10})
		}
		return serve(ctx, p, check, true, config.Native, send)
	case "serve":
		if len(args) != 2 {
			return invalid
		}
		file, err := os.Open(args[1])
		if err != nil {
			return err
		}
		defer file.Close()
		dec := json.NewDecoder(io.LimitReader(file, 1<<20))
		dec.DisallowUnknownFields()
		if dec.Decode(&p) != nil || dec.Decode(new(any)) != io.EOF {
			return invalid
		}
		enc := json.NewEncoder(os.Stderr)
		check = func(ctx context.Context, e flow.Event) bool {
			e.Arguments = ""
			return enc.Encode(e) == nil && e.Mode == "Allow" && ctx.Err() == nil
		}
		return serve(ctx, p, check, false, nil, nil)
	}
	return invalid
}
func serve(ctx context.Context, p flow.Policy, check flow.Check, managed bool, native map[string]flow.Rule, send exchange) error {
	b, err := flow.Open(ctx, p.Provider)
	if err != nil {
		return err
	}
	defer b.Close()
	if managed {
		// The desktop advertised a particular selection. New tools wait for a refresh.
		expected := len(p.Rules)
		if expected == 0 && len(native) == 0 {
			return invalid
		}
		current := map[string]bool{}
		for _, e := range b.Entries() {
			if len(native) > 0 && e.Name == "project_action" {
				return invalid
			}
			r, ok := p.Rules[e.Name]
			if !ok {
				p.Rules[e.Name] = flow.Rule{Mode: "Block"}
				continue
			}
			if r.Digest != e.Digest {
				return invalid
			}
			current[e.Name] = true
		}
		if len(current) != expected {
			return invalid
		}
	}
	server := b.Server(p.Rules, check)
	if err := addActions(server, native, send); err != nil {
		return err
	}
	return server.Run(ctx, &mcp.StdioTransport{MaxLineLength: 32 << 10})
}
