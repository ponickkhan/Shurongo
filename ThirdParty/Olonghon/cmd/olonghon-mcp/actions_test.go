package main

import (
	"context"
	"github.com/modelcontextprotocol/go-sdk/mcp"
	flow "github.com/ponickkhan/olonghon/internal/mcpworkflow"
	"slices"
	"testing"
)

func TestEnvironmentDispatch(t *testing.T) {
	ctx := context.Background()
	rules := map[string]flow.Rule{
		"shurongo.development_0123456789.restart_failed": {Mode: "Ask", Digest: "dev"},
		"shurongo.production_0123456789.uptime":          {Mode: "Allow", Digest: "prod"},
	}
	server := mcp.NewServer(&mcp.Implementation{Name: "fixture", Version: "1"}, nil)
	events := make(chan string, 20)
	approve := make(chan bool, 2)
	if err := addActions(server, rules, func(_ context.Context, e flow.Event) (bool, string) {
		events <- e.Phase
		if e.Phase == "request" && e.Mode == "Ask" {
			return <-approve, ""
		}
		return true, "verified"
	}); err != nil {
		t.Fatal(err)
	}
	a, b := mcp.NewInMemoryTransports()
	ss, err := server.Connect(ctx, a, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ss.Close()
	client, err := mcp.NewClient(&mcp.Implementation{Name: "check", Version: "1"}, nil).Connect(ctx, b, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	call := func(args map[string]string, reject bool, expected ...string) {
		t.Helper()
		result, err := client.CallTool(ctx, &mcp.CallToolParams{Name: "project_action", Arguments: args})
		if err != nil || result.IsError != reject {
			t.Fatalf("%v %v", result, err)
		}
		var got []string
		for len(events) > 0 {
			got = append(got, <-events)
		}
		if !slices.Equal(got, expected) {
			t.Fatalf("got %v want %v", got, expected)
		}
	}
	// Both values exist in the schema, but this pair must never dispatch.
	args := map[string]string{"action": "restart_failed", "target": "production_0123456789", "service": "sync"}
	call(args, true, "rejected")
	args["target"] = "development_0123456789"
	args["environment"] = "development"
	call(args, true, "rejected")
	delete(args, "environment")
	args["service"] = "bad unit"
	call(args, true, "rejected")
	args["service"] = "sync"
	approve <- false
	call(args, true, "request")
	approve <- true
	call(args, false, "request", "dispatch", "result")
	call(map[string]string{"action": "uptime", "target": "production_0123456789"}, false, "request", "dispatch", "result")
}
