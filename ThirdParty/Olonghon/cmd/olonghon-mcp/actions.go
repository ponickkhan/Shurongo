// Shurongo extension. Only the desktop supplies resource bindings, over the
// private host channel. No address, credentials or shell program enters MCP.
package main

import (
	"context"
	"encoding/json"
	"regexp"
	"slices"
	"sort"
	"strings"
	"sync"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	flow "github.com/ponickkhan/olonghon/internal/mcpworkflow"
)

type exchange func(context.Context, flow.Event) (bool, string)

var targetPattern = regexp.MustCompile("^(development|staging|production|local)_[0-9a-f]{10}$")
var servicePattern = regexp.MustCompile("^[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}$")

func actionRule(input []byte, rules map[string]flow.Rule) (flow.Event, bool) {
	var args map[string]string
	if len(input) > 512 || json.Unmarshal(input, &args) != nil {
		return flow.Event{}, false
	}
	action, target := args["action"], args["target"]
	if !targetPattern.MatchString(target) {
		return flow.Event{}, false
	}
	switch action {
	case "uptime", "disk", "database_activity":
		if len(args) != 2 {
			return flow.Event{}, false
		}
	case "service_status", "error_count", "restart_failed":
		if len(args) != 3 || !servicePattern.MatchString(args["service"]) {
			return flow.Event{}, false
		}
	default:
		return flow.Event{}, false
	}
	key := "shurongo." + target + "." + action
	rule, ok := rules[key]
	if !ok || (rule.Mode != "Allow" && rule.Mode != "Ask") || rule.Digest == "" {
		return flow.Event{}, false
	}
	normalized, _ := json.Marshal(args)
	return flow.Event{Phase: "request", Name: key, Digest: rule.Digest, Mode: rule.Mode, Arguments: string(normalized)}, true
}

func addActions(server *mcp.Server, rules map[string]flow.Rule, send exchange) error {
	if len(rules) == 0 {
		return nil
	}
	if send == nil || len(rules) > 384 {
		return invalid
	}
	var targets, actions, available []string
	for key, rule := range rules {
		parts := strings.Split(key, ".")
		if len(parts) != 3 || parts[0] != "shurongo" || !targetPattern.MatchString(parts[1]) ||
			rule.Mode != "Allow" && rule.Mode != "Ask" {
			return invalid
		}
		targets = append(targets, parts[1])
		actions = append(actions, parts[2])
		available = append(available, parts[1]+"/"+parts[2])
	}
	sort.Strings(targets)
	sort.Strings(actions)
	sort.Strings(available)
	// Serialize calls across both the upstream catalog and the native adapter.
	var mu sync.Mutex
	server.AddReceivingMiddleware(func(next mcp.MethodHandler) mcp.MethodHandler {
		return func(ctx context.Context, method string, req mcp.Request) (mcp.Result, error) {
			if method == "tools/call" {
				mu.Lock()
				defer mu.Unlock()
			}
			return next(ctx, method, req)
		}
	})
	schema := map[string]any{"type": "object", "additionalProperties": false, "required": []string{"action", "target"},
		"properties": map[string]any{
			"target":  map[string]any{"type": "string", "enum": slices.Compact(targets)},
			"action":  map[string]any{"type": "string", "enum": slices.Compact(actions)},
			"service": map[string]any{"type": "string", "pattern": servicePattern.String(), "description": "Bare systemd service name without .service, only for service_status, error_count and restart_failed."},
		}}
	desc := "Run exactly one authorized action on a saved host. Use the exact target alias. Disk reports root usage, error_count covers 15 minutes, database_activity counts active PostgreSQL sessions. Restart only on explicit request. Available target/action pairs: " + strings.Join(available, ", ")
	server.AddTool(&mcp.Tool{Name: "project_action", Description: desc, InputSchema: schema}, func(ctx context.Context, req *mcp.CallToolRequest) (*mcp.CallToolResult, error) {
		denied := func() (*mcp.CallToolResult, error) {
			return &mcp.CallToolResult{IsError: true, Content: []mcp.Content{&mcp.TextContent{Text: "Action unavailable or outcome uncertain. Do not retry."}}}, nil
		}
		e, ok := actionRule(req.Params.Arguments, rules)
		if !ok || req.Params.RequestState != "" || len(req.Params.InputResponses) != 0 || ctx.Err() != nil {
			send(ctx, flow.Event{Name: "project_action", Phase: "rejected"})
			return denied()
		}
		if allowed, _ := send(ctx, e); !allowed {
			return denied()
		}
		e.Phase = "dispatch"
		ok, text := send(ctx, e)
		if !ok || len(text) == 0 || len(text) > 1024 || ctx.Err() != nil {
			return denied()
		}
		e.Phase = "result"
		e.Bytes = len(text)
		if allowed, _ := send(ctx, e); !allowed {
			return denied()
		}
		return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: text}}}, nil
	})
	return nil
}
