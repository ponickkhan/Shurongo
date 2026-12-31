package main

import (
	"bytes"
	"context"
	_ "embed"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

// This payload is sent to the disposable container. Never execute it locally.
//
//go:embed container.txt
var suite string
var dockerEnv = []string{"PATH=/usr/bin:/bin:/usr/local/bin", "HOME=/var/empty", "DOCKER_CONFIG=/var/empty"}

const docker = "/usr/local/bin/docker"

var endpoint = []string{"--host", "unix:///var/run/docker.sock"}

func dock(args ...string) result {
	return execute("/", dockerEnv, 12, nil, docker, append(endpoint, args...)...)
}

type container struct{ key, image, token string }

func (c container) gate(phase, target string) result {
	return execute("/", dockerEnv, 12, nil, filepath.Join(bin, "studio-gate"), c.key, c.image[7:], c.token, phase, target)
}
func (c container) verify(phase string) Files {
	var row Files
	check(json.Unmarshal(c.gate(phase, c.key).ok(), &row))
	return row
}
func (c container) remove() {
	dock("rm", "--force", c.key).ok()
	require(len(bytes.TrimSpace(dock("ps", "-aq", "--no-trunc", "--filter", "id="+c.key).ok())) == 0, "Disposable container cleanup incomplete.")
}
func isolated(mode string, fn func(container)) {
	tag := "python:3.12-slim"
	if mode == "web" {
		tag = "shurongo-studio-web:1"
	}
	c := container{image: strings.TrimSpace(string(dock("image", "inspect", "--format", "{{.Id}}", tag).ok())), token: id(32)}
	require(match("^sha256:[a-f0-9]{64}$", c.image), "Check image unavailable.")
	args := []string{"create", "--pull=never", "--name", "shurongo-check-" + c.token[:18], "--label", "shurongo.studio.run=" + c.token, "--network=none", "--read-only", "--cap-drop=ALL", "--security-opt=no-new-privileges", "--memory=256m", "--cpus=1", "--pids-limit=48", "--log-driver=none", "--tmpfs", "/work:rw,noexec,nosuid,nodev,size=32m,mode=1777", "--user=65534:65534", "--workdir=/work", "-i"}
	if mode == "web" {
		args = append(args, "--entrypoint=/usr/local/bin/node", c.image, "-e", string(must(os.ReadFile(filepath.Join(resources, "studio-check.cjs")))))
	} else {
		args = append(args, "--entrypoint=python", c.image, "-I", "-B")
		switch mode {
		case "service":
			args = append(args, "-m", "http.server", "8090", "--bind", "127.0.0.1")
		case "command":
			args = append(args, "-c", "import json,os,pathlib,sys\nr=json.load(sys.stdin)\nfor k,v in r['files'].items():\n p=pathlib.Path(k)\n if p.is_absolute() or '..' in p.parts:raise ValueError()\n p.parent.mkdir(parents=True,exist_ok=True)\n p.write_text(v)\nos.execl('/bin/sh','sh','-c',r['command'])\n")
		default:
			args = append(args, "-c", suite)
		}
	}
	c.key = strings.TrimSpace(string(dock(args...).ok()))
	require(match("^[0-9a-f]{64}$", c.key), "Missing container ID.")
	defer c.remove()
	c.verify("prepare")
	fn(c)
}

type tail []byte

func (t *tail) Write(p []byte) (int, error) {
	*t = append(*t, p...)
	if len(*t) > 65536 {
		*t = (*t)[len(*t)-65536:]
	}
	return len(p), nil
}
func (c container) run(payload any) (string, bool) {
	ctx, cancel := context.WithTimeout(context.Background(), 22*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, docker, append(endpoint, "start", "-ai", c.key)...)
	var buf tail
	cmd.Dir = "/"
	cmd.Env = dockerEnv
	cmd.Stdin = bytes.NewReader(encode(payload))
	cmd.Stdout = &buf
	cmd.Stderr = &buf
	cmd.WaitDelay = time.Second
	err := cmd.Run()
	state := c.verify("complete")
	return string(buf), err == nil && state["exit"] == "0"
}
func rehearse() Row {
	start := time.Now()
	var out Row
	isolated("service", func(c container) {
		require(c.gate("prepare", strings.Repeat("0", 64)).code == 4, "Different target allowed.")
		probe := func() string {
			state := c.verify("ready")
			for range 8 {
				res := dock("exec", c.key, "python", "-I", "-B", "-c", "import http.client as h;c=h.HTTPConnection('127.0.0.1',8090,timeout=1);c.request('GET','/');print(c.getresponse().status)")
				if strings.TrimSpace(string(res.data)) == "200" {
					return state["started"]
				}
				time.Sleep(150 * time.Millisecond)
			}
			panic(issue("Readiness check failed."))
		}
		dock("start", c.key).ok()
		before := probe()
		dock("restart", "--time=1", c.key).ok()
		after := probe()
		require(before != after, "Service did not restart.")
		out = Row{"ready": true, "elapsed": time.Since(start).Seconds(), "image": c.image[7:19], "container": c.key[:12], "before": before, "after": after}
	})
	return out
}
func testPath(p string) bool {
	name := filepath.Base(p)
	if match("(^|/)(tests?|test)/", p) {
		return true
	}
	if strings.HasSuffix(p, ".py") {
		return strings.HasPrefix(name, "test") || strings.HasSuffix(name, "_test.py")
	}
	return match("((^test|[.]test|[.]spec|_test)[.]([cm]?js|php)|Test[.]php)$", name)
}
func tests(src Files, command string) (out Row) {
	start := time.Now()
	scope := map[string]int{"staticFiles": 0, "webTestFiles": 0, "pythonTests": 0}
	out = Row{"ok": false, "log": "", "tests": 0, "scope": scope}
	defer func() {
		if recover() != nil {
			out["ok"] = false
			out["log"] = "Checks unavailable. Start Docker and check the local verification images. No code ran on the Mac."
		}
		out["elapsed"] = time.Since(start).Seconds()
		text := []rune(out["log"].(string))
		out["log"] = string(text[max(0, len(text)-8000):])
	}()
	run := func(mode string, payload any) bool {
		ok := false
		isolated(mode, func(c container) {
			text, passed := c.run(payload)
			ok = passed
			out["log"] = out["log"].(string) + "\n" + text
			out["image"] = c.image[7:19]
			out["container"] = c.key[:12]
		})
		return ok
	}
	if command != "" {
		out["ok"] = run("command", Row{"files": src, "command": command})
		return
	}
	w := Files{}
	entries := []string{}
	python, php := false, false
	for _, p := range keys(src) {
		if strings.HasSuffix(p, ".py") && testPath(p) {
			python = true
		}
		if !web(p) {
			continue
		}
		w[p] = src[p]
		f := filepath.Base(p)
		if suffixes(".php .phtml")(p) {
			php = true
		}
		if suffixes(".php .js .cjs .mjs")(p) && testPath(p) && (testPath(f) || strings.HasPrefix(f, "test_") || strings.HasPrefix(f, "test-") || slices.Contains(strings.Split(p, "/"), "test") && !strings.HasSuffix(p, ".php")) {
			entries = append(entries, p)
		}
	}
	if len(w) > 0 {
		parsed := parse(w)
		scope["staticFiles"] = len(w)
		problems := []string{}
		kinds := map[string]int{}
		for _, p := range keys(parsed) {
			v := parsed[p]
			kinds[v.Kind]++
			for _, e := range v.Errors {
				problems = append(problems, p+" · "+e)
			}
		}
		var log string
		for _, k := range keys(kinds) {
			log += k + " · " + strconv.Itoa(kinds[k]) + "\n"
		}
		out["log"] = log + strings.Join(problems, "\n")
		if len(problems) > 0 {
			return
		}
		if php || len(entries) > 0 {
			if !run("web", Row{"source": src, "tests": entries}) {
				return
			}
		}
		scope["webTestFiles"] = len(entries)
		if len(entries) == 0 {
			out["log"] = out["log"].(string) + "\nStatic web checks only. No standalone web tests found."
		} else {
			out["log"] = out["log"].(string) + "\nWeb test files passed: " + strconv.Itoa(len(entries))
		}
	}
	if len(w) == 0 || python {
		passed := run("python", src)
		matches := regexp.MustCompile("(?m)^Ran ([0-9]+) tests? in ").FindAllStringSubmatch(out["log"].(string), -1)
		if len(matches) == 0 {
			return
		}
		scope["pythonTests"] = must(strconv.Atoi(matches[len(matches)-1][1]))
		if scope["pythonTests"] == 0 || !passed {
			return
		}
	}
	out["tests"] = len(w) + len(entries) + scope["pythonTests"]
	out["ok"] = true
	return
}
