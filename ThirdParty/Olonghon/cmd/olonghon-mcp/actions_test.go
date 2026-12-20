package main

import (
	"context"
	"github.com/modelcontextprotocol/go-sdk/mcp"
	flow "github.com/ponickkhan/olonghon/internal/mcpworkflow"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestEnvironmentDispatch(t *testing.T) {
	ctx := context.Background()
	rules := map[string]flow.Rule{
		"shurongo.production_0123456789.server_metrics":    {Mode: "Ask", Digest: "prod"},
		"shurongo.development_0123456789.docker_stop":      {Mode: "Ask", Digest: "dev"},
		"shurongo.production_0123456789.docker_containers": {Mode: "Allow", Digest: "prod"},
		"shurongo.development_0123456789.restart_failed":   {Mode: "Ask", Digest: "dev"},
		"shurongo.development_0123456789.terminal":         {Mode: "Allow", Digest: "dev"},
		"shurongo.development_0123456789.sql":              {Mode: "Ask", Digest: "dev"},
		"shurongo.production_0123456789.horizon_status":    {Mode: "Ask", Digest: "prod"},
		"shurongo.production_0123456789.uptime":            {Mode: "Allow", Digest: "prod"},
	}
	server := mcp.NewServer(&mcp.Implementation{Name: "fixture", Version: "1"}, nil)
	events := make(chan string, 20)
	approve := make(chan bool, 2)
	if err := addActions(server, rules, func(_ context.Context, e flow.Event) (bool, string) {
		events <- e.Phase
		if strings.HasSuffix(e.Name, ".terminal") {
			switch {
			case e.Phase == "request" && strings.Contains(e.Arguments, "df -h"):
				return false, "policy"
			case e.Phase == "request" && strings.Contains(e.Arguments, "unsupported"):
				return false, "unsupported"
			case e.Phase == "dispatch" && strings.Contains(e.Arguments, "uname"):
				return false, ""
			}
		}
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
	call := func(args map[string]string, reject bool, expected ...string) string {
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
		return result.Content[0].(*mcp.TextContent).Text
	}
	// An Allow rule on the envelope cannot override a native rejection.
	for command, prefix := range map[string]string{
		"df -h | head -n 1": "Blocked by an environment rule",
		"unsupported":       "Unsupported request syntax",
		"uname":             "Outcome uncertain",
	} {
		expected := []string{"request"}
		if command == "uname" {
			expected = append(expected, "dispatch")
		}
		reply := call(map[string]string{"target": "development_0123456789", "action": "terminal", "command": command}, true, expected...)
		if !strings.HasPrefix(reply, prefix) {
			t.Fatalf("unexpected response %q", reply)
		}
	}
	metrics := map[string]string{"action": "server_metrics", "target": "production_0123456789"}
	approve <- false
	call(metrics, true, "request")
	approve <- true
	call(metrics, false, "request", "dispatch", "result")
	metrics["command"] = "ps"
	call(metrics, true, "rejected")
	delete(metrics, "command")
	metrics["target"] = "development_0123456789"
	call(metrics, true, "rejected")
	horizon := map[string]string{"action": "horizon_status", "target": "production_0123456789"}
	approve <- false
	call(horizon, true, "request")
	approve <- true
	call(horizon, false, "request", "dispatch", "result")
	for _, extra := range []string{"service", "command", "environment"} {
		horizon[extra] = "restart"
		call(horizon, true, "rejected")
		delete(horizon, extra)
	}
	horizon["target"] = "development_0123456789"
	call(horizon, true, "rejected")
	sql := map[string]string{"target": "development_0123456789", "action": "sql", "query": "select count(*) from jobs"}
	approve <- false
	call(sql, true, "request")
	approve <- true
	call(sql, false, "request", "dispatch", "result")
	// A production listing plus a development change does not allow a production change.
	docker := map[string]string{"action": "docker_stop", "container": "web", "ref": "123456abcdef", "target": "production_0123456789"}
	call(docker, true, "rejected")
	docker["target"] = "development_0123456789"
	approve <- false
	call(docker, true, "request")
	approve <- true
	call(docker, false, "request", "dispatch", "result")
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

func TestDockerEnvelopes(t *testing.T) {
	rules := map[string]flow.Rule{}
	for _, verb := range []string{"start", "restart", "stop"} {
		rules["shurongo.development_0123456789.docker_"+verb] = flow.Rule{Mode: "Ask", Digest: "dev"}
		valid := `{"target":"development_0123456789","action":"docker_` + verb + `","container":"web-1","ref":"abc123456789"}`
		if e, ok := actionRule([]byte(valid), rules); !ok || e.Mode != "Ask" {
			t.Fatal("lost approval")
		}
		for _, pair := range [][2]string{
			{"development", "production"}, {"web-1", "--help"}, {"web-1", "a;b"}, {"abc123456789", "abc"},
			{"ref", "id"}, {"container", "service"}, {"}", `,"command":"docker stop other"}`},
		} {
			if _, ok := actionRule([]byte(strings.Replace(valid, pair[0], pair[1], 1)), rules); ok {
				t.Fatalf("accepted %v", pair)
			}
		}
	}
}

func TestDockerDiagnosticEnvelopes(t *testing.T) {
	rules := map[string]flow.Rule{
		"shurongo.development_0123456789.docker_logs": {Mode: "Allow", Digest: "logs"},
		"shurongo.development_0123456789.docker_exec": {Mode: "Ask", Digest: "exec"},
		"shurongo.production_0123456789.docker_exec":  {Mode: "Block", Digest: "prod"},
	}
	for _, test := range []struct{ extra, mode string }{
		{`"action":"docker_logs"`, "Allow"},
		{`"action":"docker_logs","tail":"50"`, "Allow"},
		{`"action":"docker_logs","tail":"01"`, ""},
		{`"action":"docker_logs","tail":"51"`, ""},
		{`"action":"docker_logs","tail":"-1"`, ""},
		{`"action":"docker_logs","command":"id"`, ""},
		{`"action":"docker_logs","follow":"true"`, ""},
		{`"action":"docker_exec","command":"id -u"`, "Ask"},
		{`"action":"docker_exec","command":"id","user":"root"`, ""},
		{`"action":"docker_exec","command":"id","tail":"2"`, ""},
		{`"action":"docker_exec","command":" "`, ""},
		{`"action":"docker_exec"`, ""},
	} {
		input := `{"target":"development_0123456789","container":"web","ref":"abc123456789",` + test.extra + "}"
		event, ok := actionRule([]byte(input), rules)
		if ok != (test.mode != "") || event.Mode != test.mode {
			t.Fatal(test.extra)
		}
		for _, pair := range [][2]string{{"development", "production"}, {"abc123456789", "bad"}, {"web", "--flag"}} {
			if _, ok = actionRule([]byte(strings.Replace(input, pair[0], pair[1], 1)), rules); ok {
				t.Fatal(pair)
			}
		}
	}
}

func TestReadEnvelopes(t *testing.T) {
	rules := map[string]flow.Rule{
		"shurongo.development_0123456789.postgres_catalog":  {Mode: "Allow", Digest: "dev"},
		"shurongo.development_0123456789.linux_services":    {Mode: "Allow", Digest: "dev"},
		"shurongo.development_0123456789.docker_containers": {Mode: "Allow", Digest: "dev"},
		"shurongo.development_0123456789.sql":               {Mode: "Ask", Digest: "dev"},
		"shurongo.development_0123456789.terminal":          {Mode: "Allow", Digest: "dev"},
		"shurongo.production_0123456789.sql":                {Mode: "Block", Digest: "prod"},
	}
	for _, test := range []struct {
		input   string
		allowed bool
	}{
		{`{"target":"development_0123456789","action":"postgres_catalog"}`, true},
		{`{"target":"development_0123456789","action":"linux_services","offset":"24"}`, true},
		{`{"target":"development_0123456789","action":"docker_containers"}`, true},
		{`{"target":"development_0123456789","action":"docker_containers","command":"docker ps"}`, false},
		{`{"target":"development_0123456789","action":"postgres_catalog","schema":"other"}`, false},
		{`{"target":"development_0123456789","action":"linux_services","offset":"-1"}`, false},
		{`{"target":"development_0123456789","action":"sql","query":"select count(*) from jobs"}`, true},
		{`{"target":"development_0123456789","action":"terminal","command":"free -m"}`, true},
		{`{"target":"production_0123456789","action":"sql","query":"select * from jobs"}`, false},
		{`{"target":"development_0123456789","action":"sql","query":"select * from jobs","database":"extra"}`, false},
		{`{"target":"development_0123456789","action":"terminal","query":"uname"}`, false},
		{`{"target":"production_0123456789","action":"terminal","command":"uname","environment":"development"}`, false},
		{`{"target":"development_0123456789","action":"sql","query":"  "}`, false},
	} {
		if _, ok := actionRule([]byte(test.input), rules); ok != test.allowed {
			t.Fatalf("bad envelope decision %q", test.input)
		}
	}
}

func TestHostLimit(t *testing.T) {
	if d, err := hostLimit(nil); err != nil || d != 5*time.Minute {
		t.Fatal("missing limit must keep the previous default")
	}
	for _, n := range []int{1, 5, 10, 15} {
		if d, err := hostLimit(&n); err != nil || d != time.Duration(n)*time.Minute {
			t.Fatalf("wrong host deadline for %d", n)
		}
	}
	for _, n := range []int{-1, 0, 2, 16, 999999} {
		if _, err := hostLimit(&n); err == nil {
			t.Fatalf("unexpected limit accepted: %d", n)
		}
	}
}
