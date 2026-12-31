package main

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestProjectPath(t *testing.T) {
	for _, path := range []string{"app/file.go", "sub folder/নতুন.txt", "-notes.md", "a..b.js"} {
		if !valid(path, false) {
			t.Errorf("rejected %q", path)
		}
	}
	for _, path := range []string{"", ".", "..", "/tmp/path", "src/../../outside", "a//b", "src/.GiT/config", ".git", "scripts/./build", "bad\npath", string([]byte{0xff})} {
		if valid(path, true) {
			t.Errorf("accepted %q", path)
		}
	}
	if !valid(".github/workflows/check.yml", true) || valid("src/.env", false) {
		t.Fatal("hidden-file policy changed")
	}
}

func TestPrivateGitEnvironment(t *testing.T) {
	t.Setenv("GIT_DIR", "/unrelated/repository")
	t.Setenv("GIT_CONFIG_GLOBAL", "/some/config")
	t.Setenv("GIT_EXEC_PATH", "/usr/bin")
	env := cleanEnv()
	for _, want := range []string{"GIT_EXEC_PATH=" + helpers, "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null", "GIT_TERMINAL_PROMPT=0", "PATH=" + helpers + ":/usr/bin:/bin"} {
		if !slices.Contains(env, want) {
			t.Errorf("missing %s", want)
		}
	}
	for _, pair := range env {
		if strings.HasPrefix(pair, "GIT_DIR=") || pair == "GIT_CONFIG_GLOBAL=/some/config" || pair == "GIT_EXEC_PATH=/usr/bin" {
			t.Fatal("inherited host Git configuration")
		}
	}
}

func TestVerificationSnapshot(t *testing.T) {
	dir := t.TempDir()
	put(dir, Files{"src/main.py": "print(1)", "docs/notes.txt": "omit", "app.js": "run()"})
	if err := os.Symlink(filepath.Join(dir, "docs/notes.txt"), filepath.Join(dir, "alias.js")); err != nil {
		t.Fatal(err)
	}
	got := snapshotFiles(dir, true)
	if len(got) != 2 || got["src/main.py"] != "print(1)" || got["app.js"] != "run()" {
		t.Fatal("unexpected verification files", keys(got))
	}
}
