package main

import (
	"bufio"
	"context"
	"encoding/base64"
	"encoding/json"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

var claude = []string{"-p", "--tools", "", "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands", "--settings", "{\"disableAllHooks\":true}", "--permission-mode", "dontAsk", "--output-format", "stream-json", "--input-format", "stream-json", "--verbose"}

func child(r Row, k string) Row  { v, _ := r[k].(Row); return v }
func str(r Row, k string) string { v, _ := r[k].(string); return v }
func list(r Row, k string) []any { v, _ := r[k].([]any); return v }
func safe(v string) string {
	require(match("^[A-Za-z0-9_.:/][A-Za-z0-9_.:/-]{0,119}$", v), "Invalid selection.")
	return v
}
func choices(exe string, codex bool, dir string) {
	rows := []Row{{"id": "", "label": "Default", "levels": []string{}}}
	if codex {
		data := load[Row](filepath.Join(os.Getenv("HOME"), ".codex", "models_cache.json"))
		for _, item := range list(data, "models") {
			m := item.(Row)
			if m["visibility"] != "list" {
				continue
			}
			levels := []string{}
			for _, e := range list(m, "supported_reasoning_levels") {
				levels = append(levels, safe(str(e.(Row), "effort")))
			}
			rows = append(rows, Row{"id": safe(str(m, "slug")), "label": str(m, "display_name"), "levels": levels})
		}
	} else {
		req := append(encode(Row{"type": "control_request", "request_id": "models", "request": Row{"subtype": "initialize"}}), 10)
		out := execute(dir, os.Environ(), 22, req, exe, append(claude, "--no-session-persistence")...)
		for _, line := range strings.Split(string(out.data), "\n") {
			var d Row
			if json.Unmarshal([]byte(line), &d) != nil || d["type"] != "control_response" {
				continue
			}
			for _, item := range list(child(child(d, "response"), "response"), "models") {
				m := item.(Row)
				if m["value"] == "default" {
					continue
				}
				levels := []string{}
				for _, e := range list(m, "supportedEffortLevels") {
					levels = append(levels, safe(e.(string)))
				}
				rows = append(rows, Row{"id": safe(str(m, "value")), "label": str(m, "displayName"), "levels": levels})
			}
		}
	}
	emit(rows)
}
func provider(a []string) {
	dir := temp()
	defer os.RemoveAll(dir)
	exe, codex := a[1], a[2] == "Codex"
	if a[0] == "models" {
		choices(exe, codex, dir)
		return
	}
	require(a[0] == "turn" && filepath.IsAbs(exe), "Invalid provider.")
	var req struct {
		Thread, Prompt, Model, Effort string
		Images                        []struct{ Mime, Data string }
	}
	check(json.NewDecoder(os.Stdin).Decode(&req))
	session := func(v string) string {
		require(match("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", v), "Invalid session.")
		return strings.ToLower(v)
	}
	if req.Thread != "" {
		req.Thread = session(req.Thread)
	}
	var opts, args []string
	if req.Model != "" {
		opts = append(opts, "--model", safe(req.Model))
	}
	if req.Effort != "" {
		opts = append(opts, "--effort", safe(req.Effort))
	}
	body := req.Prompt
	if codex {
		args = []string{"exec", "--json", "--ignore-user-config", "--skip-git-repo-check", "--sandbox", "read-only", "--web-search", "disabled", "--disable", "shell_tool", "--disable", "plugins", "-c", "approval_policy=\"never\""}
		if req.Thread == "" {
			args = append(args, "--no-subagents")
		}
		args = append(args, opts...)
		if req.Thread != "" {
			args = append(args, "resume", req.Thread)
		}
		for i, img := range req.Images {
			ext := ".jpg"
			if img.Mime == "image/png" {
				ext = ".png"
			}
			name := filepath.Join(dir, "image-"+strconv.Itoa(i)+ext)
			check(os.WriteFile(name, must(base64.StdEncoding.DecodeString(img.Data)), 0600))
			args = append(args, "--image", name)
		}
		args = append(args, "-")
	} else {
		args = append(append(claude, "--include-partial-messages"), opts...)
		if req.Thread != "" {
			args = append(args, "--resume", req.Thread)
		}
		blocks := []Row{{"type": "text", "text": body}}
		for _, img := range req.Images {
			blocks = append(blocks, Row{"type": "image", "source": Row{"type": "base64", "media_type": img.Mime, "data": img.Data}})
		}
		body = string(encode(Row{"type": "user", "message": Row{"role": "user", "content": blocks}})) + "\n"
	}
	parent, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	ctx, cancel := context.WithTimeout(parent, 560*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, exe, args...)
	cmd.Dir = dir
	cmd.Stdin = strings.NewReader(body)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error { return syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL) }
	pipe := must(cmd.StdoutPipe())
	check(cmd.Start())
	defer func() {
		if cmd.ProcessState == nil {
			cancel()
			pipe.Close()
			cmd.Wait()
		}
	}()
	lines := bufio.NewScanner(pipe)
	lines.Buffer(make([]byte, 65536), 8<<20)
	failed := false
	reply, thread := "", ""
	update := func(v string) {
		v = session(v)
		require((req.Thread == "" || v == req.Thread) && (thread == "" || v == thread), "Unexpected session.")
		thread = v
		emit(Row{"thread": v})
	}
	show := func() bool {
		t := strings.TrimSpace(reply)
		return !strings.HasPrefix(t, "{") && !strings.HasPrefix(t, "\x60")
	}
	for lines.Scan() {
		var d Row
		if json.Unmarshal(lines.Bytes(), &d) != nil {
			continue
		}
		t := str(d, "type")
		if t == "thread.started" {
			update(str(d, "thread_id"))
		} else if t == "system" && d["subtype"] == "init" {
			update(str(d, "session_id"))
		}
		switch t {
		case "thread.started", "turn.started", "system", "assistant", "turn.completed":
			info := d
			if t == "assistant" {
				info = child(d, "message")
			}
			for _, k := range []string{"model", "reasoning_effort", "effort"} {
				if v := str(info, k); match("^[A-Za-z0-9_.:/-]{1,120}$", v) {
					emit(Row{strings.TrimPrefix(k, "reasoning_"): v})
				}
			}
		case "item.completed":
			item := child(d, "item")
			if item["type"] == "agent_message" {
				reply = str(item, "text")
				if show() {
					emit(Row{"partial": short(reply, 65536)})
				}
			}
		case "stream_event":
			delta := child(child(d, "event"), "delta")
			if delta["type"] == "text_delta" && len(reply) < 262144 {
				v := str(delta, "text")
				reply += v
				if show() {
					emit(Row{"delta": v})
				}
			}
		case "turn.failed":
			failed = true
		case "result":
			failed = failed || d["is_error"] == true
			reply = str(d, "result")
			if v := str(d, "session_id"); v != "" {
				update(v)
			}
		}
	}
	check(lines.Err())
	err := cmd.Wait()
	require(err == nil && !failed && thread != "" && reply != "" && len(reply) <= 524288, "Provider did not finish this turn. Check sign-in, limits and the selected model.")
	emit(Row{"thread": thread, "reply": reply})
}
