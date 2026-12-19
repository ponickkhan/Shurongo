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
		var stop context.CancelFunc
		if args[0] == "chat" {
			ctx, stop = context.WithCancel(ctx)
		} else {
			ctx, stop = context.WithTimeout(ctx, 5*time.Minute)
		}
		defer stop()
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
		if dec.Decode(&p) != nil {
			return invalid
		}
		enc := json.NewEncoder(conn)
		var seq int
		check = func(call context.Context, e flow.Event) bool {
			seq++
			if call.Err() != nil || ctx.Err() != nil {
				return false
			}
			if conn.SetDeadline(time.Now().Add(50*time.Second)) != nil || enc.Encode(struct {
				ID int
				flow.Event
			}{seq, e}) != nil {
				stop()
				return false
			}
			var reply struct {
				ID       int
				Approved bool
			}
			if dec.Decode(&reply) != nil || reply.ID != seq {
				stop()
				return false
			}
			return reply.Approved && call.Err() == nil && ctx.Err() == nil
		}
		return serve(ctx, p, check, true)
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
		return serve(ctx, p, check, false)
	}
	return invalid
}
func serve(ctx context.Context, p flow.Policy, check flow.Check, managed bool) error {
	b, err := flow.Open(ctx, p.Provider)
	if err != nil {
		return err
	}
	defer b.Close()
	if managed {
		// The desktop advertised a particular selection. New tools wait for a refresh.
		expected := len(p.Rules)
		if expected == 0 {
			return invalid
		}
		current := map[string]bool{}
		for _, e := range b.Entries() {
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
		if len(current) == 0 || len(current) != expected {
			return invalid
		}
	}
	return b.Server(p.Rules, check).Run(ctx, &mcp.StdioTransport{MaxLineLength: 32 << 10})
}
