// Package mcpworkflow mediates tools discovered from an operator-selected
// stdio server. The model has no control channel or provider credentials.
package mcpworkflow

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"sync"
	"time"

	"github.com/google/jsonschema-go/jsonschema"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type Provider struct {
	Command  string
	Checksum string
	Args     []string
}
type Entry struct {
	Name, Digest, Description string
	ReadOnly                  bool
}
type Rule struct {
	Digest, Mode string
	// Optional exact top-level string constraints, checked even on Ask.
	Match map[string]string `json:",omitempty"`
}
type Policy struct {
	Provider Provider
	Rules    map[string]Rule
}
type Event struct {
	Phase, Name, Digest, Mode string
	Arguments                 string `json:",omitempty"`
	Bytes                     int    `json:",omitempty"`
}
type Check func(context.Context, Event) bool
type item struct {
	Entry
	tool   *mcp.Tool
	schema *jsonschema.Resolved
}
type Bridge struct {
	session    *mcp.ClientSession
	provider   Provider
	executable string
	items      []item
	mu         sync.Mutex
}

var invalid = errors.New("invalid or unavailable MCP provider")
var namePattern = regexp.MustCompile("^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,55}$")

func digest(v any) string {
	b, _ := json.Marshal(v)
	return fmt.Sprintf("%x", sha256.Sum256(b))
}
func (p Provider) fingerprint() (string, error) {
	if !filepath.IsAbs(p.Command) || filepath.Clean(p.Command) != p.Command {
		return "", invalid
	}
	f, err := os.Open(p.Command)
	if err != nil {
		return "", invalid
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0111 == 0 || info.Size() > 256<<20 {
		return "", invalid
	}
	h := sha256.New()
	if _, err = io.Copy(h, f); err != nil {
		return "", invalid
	}
	if p.Checksum != "" && fmt.Sprintf("%x", h.Sum(nil)) != p.Checksum {
		return "", invalid
	}
	return digest([]any{p, h.Sum(nil)}), nil
}
func Open(ctx context.Context, p Provider) (*Bridge, error) {
	hash, err := p.fingerprint()
	if err != nil {
		return nil, err
	}
	cmd := exec.CommandContext(ctx, p.Command, p.Args...)
	cmd.Dir = filepath.Dir(p.Command)
	cmd.Env = []string{"PATH=/usr/bin:/bin", "LANG=C"}
	boot, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	c := mcp.NewClient(&mcp.Implementation{Name: "olonghon", Version: "1"}, nil)
	sess, err := c.Connect(boot, &mcp.CommandTransport{Command: cmd, MaxLineLength: 512 << 10, TerminateDuration: time.Second}, nil)
	if err != nil {
		return nil, invalid
	}
	b := &Bridge{session: sess, provider: p, executable: hash}
	b.items, err = b.discover(boot)
	if err != nil {
		b.Close()
		return nil, err
	}
	return b, nil
}
func (b *Bridge) Close() { b.session.Close() }
func (b *Bridge) Entries() []Entry {
	out := []Entry{}
	for _, i := range b.items {
		out = append(out, i.Entry)
	}
	return out
}
func (b *Bridge) discover(ctx context.Context) ([]item, error) {
	var out []item
	seen := map[string]bool{}
	cursor := ""
	for page := 0; page < 16; page++ {
		list, err := b.session.ListTools(ctx, &mcp.ListToolsParams{Cursor: cursor})
		if err != nil {
			return nil, invalid
		}
		for _, t := range list.Tools {
			if t == nil || len(out) >= 64 || !namePattern.MatchString(t.Name) || seen[t.Name] || len(t.Description) > 2048 {
				return nil, invalid
			}
			seen[t.Name] = true
			raw, err := json.Marshal(t.InputSchema)
			var schema jsonschema.Schema
			if err != nil || len(raw) > 32768 || json.Unmarshal(raw, &schema) != nil || schema.Type != "object" {
				return nil, invalid
			}
			resolved, err := schema.Resolve(nil)
			if err != nil {
				return nil, invalid
			}
			entry := Entry{t.Name, digest([]any{b.executable, t}), t.Description, t.Annotations != nil && t.Annotations.ReadOnlyHint}
			out = append(out, item{entry, t, resolved})
		}
		cursor = list.NextCursor
		if cursor == "" {
			sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
			return out, nil
		}
	}
	return nil, invalid
}

func (r Rule) mode(i Entry) string {
	if r.Mode == "Block" {
		return "Block"
	}
	if r.Mode == "" || r.Digest != i.Digest {
		return "Ask"
	}
	if r.Mode == "Allow" || r.Mode == "Ask" {
		return r.Mode
	}
	return "Block"
}
func arguments(raw json.RawMessage, schema *jsonschema.Resolved, match map[string]string) (map[string]any, bool) {
	if len(raw) > 2048 {
		return nil, false
	}
	if len(raw) == 0 {
		raw = []byte("{}")
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	var args map[string]any
	if dec.Decode(&args) != nil || args == nil || dec.Decode(new(any)) != io.EOF || schema.Validate(args) != nil {
		return nil, false
	}
	// Only the normalized object shown to the operator is forwarded.
	for k, v := range match {
		if args[k] != v {
			return nil, false
		}
	}
	return args, true
}
func denied() (*mcp.CallToolResult, error) {
	return &mcp.CallToolResult{IsError: true, Content: []mcp.Content{&mcp.TextContent{Text: "Olonghon withheld this result. Do not retry."}}}, nil
}
func (b *Bridge) Server(rules map[string]Rule, check Check) *mcp.Server {
	server := mcp.NewServer(&mcp.Implementation{Name: "olonghon", Version: "1"}, nil)
	for _, i := range b.items {
		rule := rules[i.Name]
		mode := rule.mode(i.Entry)
		if mode == "Block" {
			continue
		}
		// Never expose upstream executable paths, auth metadata or control tools.
		public := &mcp.Tool{Name: i.Name, InputSchema: i.tool.InputSchema, Description: i.Description}
		if i.ReadOnly {
			public.Annotations = &mcp.ToolAnnotations{ReadOnlyHint: true}
		}
		server.AddTool(public, func(ctx context.Context, req *mcp.CallToolRequest) (*mcp.CallToolResult, error) {
			b.mu.Lock()
			defer b.mu.Unlock()
			event := Event{Phase: "request", Name: i.Name, Mode: mode, Digest: i.Digest}
			refuse := func() (*mcp.CallToolResult, error) {
				event.Phase = "withheld"
				event.Arguments = ""
				if check != nil {
					check(ctx, event)
				}
				return denied()
			}
			args, ok := arguments(req.Params.Arguments, i.schema, rule.Match)
			if !ok || check == nil || ctx.Err() != nil || req.Params.Name != i.Name || req.Params.RequestState != "" || len(req.Params.InputResponses) != 0 {
				return refuse()
			}
			encoded, _ := json.Marshal(args)
			event.Arguments = string(encoded)
			if !check(ctx, event) {
				return refuse()
			}
			event.Arguments = ""
			call, cancel := context.WithTimeout(ctx, 12*time.Second)
			defer cancel()
			// Refresh after approval. Never silently inherit an earlier grant on drift.
			current, err := b.discover(call)
			if err != nil || !slices.ContainsFunc(current, func(v item) bool { return v.Name == i.Name && v.Digest == i.Digest }) {
				return refuse()
			}
			event.Phase = "dispatch"
			if !check(call, event) || call.Err() != nil {
				return refuse()
			}
			result, err := b.session.CallTool(call, &mcp.CallToolParams{Name: i.Name, Arguments: args})
			if err != nil || result.IsError || call.Err() != nil {
				return refuse()
			}
			var text string
			if result.StructuredContent != nil {
				data, err := json.Marshal(result.StructuredContent)
				if err != nil {
					return refuse()
				}
				text = string(data)
			} else {
				for _, c := range result.Content {
					t, ok := c.(*mcp.TextContent)
					if !ok {
						return refuse()
					}
					text += t.Text + "\n"
				}
			}
			if len(text) == 0 || len(text) > 16384 {
				return refuse()
			}
			event.Phase = "result"
			event.Bytes = len(text)
			if !check(call, event) || call.Err() != nil {
				return denied()
			}
			return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: text}}}, nil
		})
	}
	return server
}
