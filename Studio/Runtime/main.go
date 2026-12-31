// Studio's private process boundary. Only named operations are accepted.
package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

type Row = map[string]any
type Files = map[string]string

var bin = filepath.Dir(must(os.Executable()))
var contents = filepath.Dir(bin)
var resources = filepath.Join(contents, "Resources")
var helpers = filepath.Join(contents, "Helpers")
var wd = must(os.Getwd())

type issue string

func require(ok bool, msg string) {
	if !ok {
		panic(issue(msg))
	}
}
func check(err error) {
	if err != nil {
		panic(err)
	}
}
func must[T any](v T, err error) T { check(err); return v }
func load[T any](p string) T       { var v T; check(json.Unmarshal(must(os.ReadFile(p)), &v)); return v }
func encode(v any) []byte          { return must(json.Marshal(v)) }
func emit(v any)                   { check(json.NewEncoder(os.Stdout).Encode(v)) }
func stamp(data []byte) string     { return fmt.Sprintf("%x", sha256.Sum256(data)) }
func id(n int) string {
	b := make([]byte, n)
	_, err := rand.Read(b)
	check(err)
	return hex.EncodeToString(b)
}
func uuid() string {
	v := id(16)
	return v[:8] + "-" + v[8:12] + "-4" + v[13:16] + "-a" + v[17:20] + "-" + v[20:]
}
func match(pattern, s string) bool { return regexp.MustCompile(pattern).MatchString(s) }
func valid(p string, hidden bool) bool {
	if !filepath.IsLocal(p) || filepath.Clean(p) != p || !utf8.ValidString(p) || strings.IndexFunc(p, func(r rune) bool { return !unicode.IsPrint(r) }) >= 0 {
		return false
	}
	for _, s := range strings.Split(p, "/") {
		if s == "." || strings.EqualFold(s, ".git") || (!hidden && strings.HasPrefix(s, ".")) {
			return false
		}
	}
	return true
}
func keys[V any](m map[string]V) []string {
	a := []string{}
	for k := range m {
		a = append(a, k)
	}
	slices.Sort(a)
	return a
}
func short(s string, n int) string { r := []rune(s); return string(r[:min(len(r), n)]) }
func cleanEnv() []string {
	return []string{"PATH=" + helpers + ":/usr/bin:/bin", "HOME=/var/empty", "GIT_CONFIG_GLOBAL=/dev/null", "GIT_CONFIG_NOSYSTEM=1", "GIT_TERMINAL_PROMPT=0", "GIT_OPTIONAL_LOCKS=0", "GIT_EDITOR=true", "GIT_EXEC_PATH=" + helpers, "LC_ALL=C"}
}

type result struct {
	data, stderr []byte
	code         int
}

func (r result) ok() []byte {
	require(r.code == 0, "Operation failed. Check the project and try again.")
	return r.data
}
func execute(dir string, env []string, seconds int, input []byte, exe string, args ...string) result {
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(seconds)*time.Second)
	defer cancel()
	c := exec.CommandContext(ctx, exe, args...)
	c.Dir = dir
	c.Env = env
	c.Stdin = bytes.NewReader(input)
	c.WaitDelay = time.Second
	var out, diag bytes.Buffer
	c.Stdout = &out
	c.Stderr = &diag
	err := c.Run()
	if err != nil && (!errors.As(err, new(*exec.ExitError)) || ctx.Err() != nil) {
		panic(err)
	}
	return result{out.Bytes(), diag.Bytes(), c.ProcessState.ExitCode()}
}

type repo string

func (r repo) call(input []byte, args ...string) result {
	flags := []string{"-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "init.templateDir=", "-c", "user.name=Shurongo Studio", "-c", "user.email=studio@example.invalid", "-c", "credential.helper=", "-c", "credential.interactive=false", "-c", "protocol.ext.allow=never", "-c", "submodule.recurse=false", "-c", "http.followRedirects=false"}
	return execute(string(r), cleanEnv(), 40, input, filepath.Join(helpers, "git"), append(flags, args...)...)
}
func (r repo) raw(args ...string) []byte {
	res := r.call(nil, args...)
	require(res.code == 0, short(string(res.stderr), 380))
	return res.data
}
func (r repo) git(args ...string) string { return strings.TrimSpace(string(r.raw(args...))) }
func put(base string, data Files) {
	for p, text := range data {
		require(valid(p, true), "Invalid project path.")
		name := filepath.Join(base, p)
		check(os.MkdirAll(filepath.Dir(name), 0700))
		check(os.WriteFile(name, []byte(text), 0600))
	}
}
func temp() string { return must(os.MkdirTemp("", "shurongo-studio-")) }
func main() {
	a := os.Args[1:]
	if len(a) == 0 {
		os.Exit(2)
	}
	defer func() {
		if e := recover(); e != nil {
			msg := "Studio couldn’t finish this operation. Check the project and available storage."
			if reason, ok := e.(issue); ok && len(reason) > 0 {
				msg = string(reason)
			}
			if a[0] == "projects" || a[0] == "source_control" || a[0] == "provider" || a[0] == "integration" {
				emit(Row{"error": msg})
				return
			}
			fmt.Fprintln(os.Stderr, msg)
			os.Exit(1)
		}
	}()
	switch a[0] {
	case "projects":
		emit(projects(a[1:]))
	case "fixture":
		emit(fixture(a[1:]))
	case "source_control":
		emit(gitOperation(load[request](a[1])))
	case "indexer":
		emit(index(load[indexJob](a[1])))
	case "integration":
		emit(integrate(load[plan](a[1])))
	case "runner":
		if a[1] == "rehearse" {
			emit(rehearse())
		} else {
			require(a[1] == "managed", "Unknown check")
			v := load[struct {
				Files   Files
				Command string
			}](a[2])
			emit(tests(v.Files, v.Command))
		}
	case "provider":
		provider(a[1:])
	case "practice":
		practice(a[1:])
	case "task-status":
		claims(a[1:])
	case "sample-turn":
		t := string(must(io.ReadAll(os.Stdin)))
		s := "First answer"
		if strings.Contains(t, "First answer") {
			s = "Follow-up verified"
		}
		if len(a) == 2 {
			check(os.WriteFile(a[1], []byte(s), 0600))
		} else {
			fmt.Println(s)
		}
	default:
		os.Exit(2)
	}
}
