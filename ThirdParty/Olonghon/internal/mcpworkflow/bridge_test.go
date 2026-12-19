package mcpworkflow

import (
	"context"
	"encoding/json"
	"github.com/modelcontextprotocol/go-sdk/mcp"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

// A real child speaking stdio. Input options and the tool name originate
// outside the bridge. The test counts calls using the provider's own file.
func TestProvider(t *testing.T) {
	if len(os.Args) < 5 || os.Args[3] != "--provider" {
		return
	}
	path := os.Args[4]
	server := mcp.NewServer(&mcp.Implementation{Name: "fixture", Version: "1"}, nil)
	for _, name := range []string{"deploy_count", "receipt_age", "hidden"} {
		if _, err := os.Stat(path + ".removed"); err == nil && name == "receipt_age" {
			continue
		}
		choices := []string{"api", "jobs"}
		if _, err := os.Stat(path + ".changed"); err == nil && name == "deploy_count" {
			choices = append(choices, "new")
		}
		server.AddTool(&mcp.Tool{Name: name, InputSchema: map[string]any{"type": "object", "required": []string{"target"}, "properties": map[string]any{"target": map[string]any{"type": "string", "enum": choices}}, "additionalProperties": false}},
			func(ctx context.Context, r *mcp.CallToolRequest) (*mcp.CallToolResult, error) {
				f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0600)
				if err != nil {
					return nil, err
				}
				f.WriteString(name + "\n")
				f.Close()
				return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: "31"}}}, nil
			})
	}
	server.Run(context.Background(), &mcp.StdioTransport{})
	os.Exit(0)
}
func TestWorkflow(t *testing.T) {
	ctx, stop := context.WithTimeout(t.Context(), 20*time.Second)
	defer stop()
	path := filepath.Join(t.TempDir(), "events")
	exe, _ := os.Executable()
	p := Provider{Command: exe}
	// Use a separator so Go's testing flags do not consume fixture arguments.
	p.Args = append([]string{"-test.run=TestProvider", "--", "--provider"}, path)
	open := func() *Bridge {
		b, err := Open(ctx, p)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(b.Close)
		return b
	}
	b := open()
	rules := map[string]Rule{}
	for _, e := range b.Entries() {
		if e.Name == "deploy_count" {
			rules[e.Name] = Rule{e.Digest, "Allow", map[string]string{"target": "api"}}
		}
		if e.Name == "hidden" {
			rules[e.Name] = Rule{e.Digest, "Block", nil}
		}
	}
	if len(rules) != 2 {
		t.Fatal("discovery")
	}
	events := make(chan string, 32)
	server := b.Server(rules, func(ctx context.Context, e Event) bool {
		events <- e.Mode + "." + e.Phase
		return e.Mode == "Allow"
	})
	a, c := mcp.NewInMemoryTransports()
	ss, err := server.Connect(ctx, a, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ss.Close()
	client := mcp.NewClient(&mcp.Implementation{Name: "test", Version: "1"}, nil)
	cs, err := client.Connect(ctx, c, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	tools, err := cs.ListTools(ctx, nil)
	if err != nil || len(tools.Tools) != 2 || slices.ContainsFunc(tools.Tools, func(v *mcp.Tool) bool { return v.Name == "hidden" }) {
		t.Fatal("blocked entry visible")
	}
	call := func(name, raw string, allowed bool) {
		t.Helper()
		r, err := cs.CallTool(ctx, &mcp.CallToolParams{Name: name, Arguments: json.RawMessage(raw)})
		if (err == nil && !r.IsError) != allowed {
			t.Fatal(name, err)
		}
	}
	call("deploy_count", `{"target":"api"}`, true)
	call("hidden", `{"target":"api"}`, false)
	call("receipt_age", `{"target":"api"}`, false)
	call("deploy_count", `{"target":"jobs"}`, false)
	call("deploy_count", `{"target":"api","extra":1}`, false)
	call("deploy_count", `{}`, false)
	data, _ := os.ReadFile(path)
	if string(data) != "deploy_count\n" {
		t.Fatal("unexpected dispatch")
	}
	for _, phase := range []string{"Allow.request", "Allow.dispatch", "Allow.result", "Ask.request", "Ask.withheld"} {
		if <-events != phase {
			t.Fatal("unexpected control flow", phase)
		}
	}
	for _, suffix := range []string{".removed", ".changed"} {
		if err := os.WriteFile(path+suffix, nil, 0600); err != nil {
			t.Fatal(err)
		}
	}
	updated := open().Entries()
	if len(updated) != 2 || updated[0].Name != "deploy_count" || rules["deploy_count"].mode(updated[0]) != "Ask" {
		t.Fatal("changed contract retained access")
	}
	p.Checksum = "wrong"
	if _, err := Open(ctx, p); err == nil {
		t.Fatal("executable replacement")
	}
}
