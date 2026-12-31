package main

import (
	_ "embed"
	"encoding/json"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"unicode"
)

//go:embed parcel.json
var sample []byte

func newTask(r repo, branch, title, sha string) Row {
	require(match("^[0-9a-f]{40}$", sha) && r.git("rev-parse", "HEAD") == sha, "The project revision changed. Import a fresh copy.")
	key := filepath.Base(branch)
	r.git("worktree", "add", "-q", "-b", branch, filepath.Join(filepath.Dir(string(r)), key), sha)
	return Row{"id": key, "title": title, "branch": branch, "origin": sha, "client": "Terminal"}
}
func fixture(a []string) any {
	root := a[0]
	r := repo(filepath.Join(root, "Parcel"))
	if len(a) > 1 {
		return newTask(r, "task/"+id(6), a[2], r.git("rev-parse", "main"))
	}
	check(os.MkdirAll(root, 0700))
	check(os.Mkdir(string(r), 0700))
	var spec struct {
		Base  Files
		Tasks []struct {
			ID, Title, Branch string
			Files             Files
		}
	}
	check(json.Unmarshal(sample, &spec))
	r.git("init", "-q", "-b", "main")
	spec.Base["task-status"] = "#!/bin/sh\nexec \"${SHURONGO_STUDIO_RUNTIME:?Run in the Studio terminal}\" task-status \"$@\"\n"
	for i, paths := range [][]string{{".gitignore", "AGENTS.md", "CLAUDE.md", "README.md", "task-status"}, {"src/checkout.py", "src/shipping.py", "src/__init__.py", "src/queue.py"}, {"tests/test_checkout.py"}} {
		for _, p := range paths {
			put(string(r), Files{p: spec.Base[p]})
		}
		if i == 0 {
			check(os.Chmod(filepath.Join(string(r), "task-status"), 0755))
		}
		r.git("add", "-A")
		r.git("commit", "-qm", []string{"Create Parcel service", "Calculate shipping and order totals", "Cover free shipping at checkout"}[i])
	}
	sha := r.git("rev-parse", "main")
	rows := []Row{}
	for _, t := range spec.Tasks {
		rows = append(rows, newTask(r, t.Branch, t.Title, sha))
		put(filepath.Join(root, t.ID), t.Files)
	}
	return rows
}
func projects(a []string) any {
	action, parent, source := a[0], a[1], a[2]
	if action == "new" {
		meta := load[struct{ SHA string }](filepath.Join(parent, "project.json"))
		return newTask(repo(filepath.Join(parent, "Repository")), "studio/"+id(6), source, meta.SHA)
	}
	require(action == "import", "Unknown project action.")
	local := filepath.IsAbs(source)
	var public *string
	var expected, name string
	protocol := "https"
	if local {
		source = must(filepath.EvalSymlinks(source))
		stat, e := os.Lstat(filepath.Join(source, ".git"))
		require(e == nil && stat.IsDir(), "Choose a Git repository with a commit, or open a folder for local editing.")
		protocol = "file"
		name = filepath.Base(source)
		out := repo(source).call(nil, "rev-parse", "--verify", "HEAD")
		require(out.code == 0, "There are no commits to import. Open the folder directly or make a first commit.")
		expected = strings.TrimSpace(string(out.data))
	} else {
		require(match("^https://github[.]com/[A-Za-z0-9][A-Za-z0-9_.-]{0,99}/[A-Za-z0-9_][A-Za-z0-9_.-]{0,99}/?$", source), "Enter a public GitHub repository URL without credentials or parameters.")
		label := strings.TrimSuffix(strings.TrimSuffix(strings.TrimPrefix(source, "https://github.com/"), "/"), ".git")
		public = &label
		name = filepath.Base(label)
	}
	require(name != "" && len([]rune(name)) < 140 && strings.IndexFunc(name, func(r rune) bool { return !unicode.IsPrint(r) }) < 0, "Choose a readable project name.")
	check(os.MkdirAll(parent, 0700))
	key := uuid()
	dir := filepath.Join(parent, key)
	check(os.Mkdir(dir, 0700))
	done := false
	defer func() {
		if !done {
			os.RemoveAll(dir)
		}
	}()
	args := []string{"-c", "init.templateDir=", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "credential.helper=", "-c", "http.followRedirects=false", "clone", "-q", "--no-local", "--no-checkout", "--no-tags", "--single-branch", "--no-recurse-submodules"}
	if local {
		args = append(args, "--upload-pack=git upload-pack")
	}
	res := execute(dir, append(cleanEnv(), "GIT_ALLOW_PROTOCOL="+protocol), 150, nil, filepath.Join(helpers, "git"), append(args, "--", source, "Repository")...)
	require(res.code == 0, "Cannot import this repository. Check the path or public URL, access and free space.")
	r := repo(filepath.Join(dir, "Repository"))
	sha := r.git("rev-parse", "HEAD")
	require(!local || sha == expected, "The source changed during import. Try again.")
	branch := r.git("branch", "--show-current")
	if branch == "" {
		branch = "Detached"
	}
	r.git("remote", "remove", "origin")
	r.git("config", "core.hooksPath", "/dev/null")
	r.git("config", "core.fsmonitor", "false")
	paths := map[string]bool{}
	var total int64
	for _, row := range strings.Split(strings.TrimSuffix(string(r.raw("ls-tree", "-rlz", "HEAD")), "\x00"), "\x00") {
		if row == "" {
			continue
		}
		props, path, ok := strings.Cut(row, "\t")
		f := strings.Fields(props)
		require(ok && len(f) == 4 && (f[0] == "100644" || f[0] == "100755"), "Studio cannot import symbolic links or submodules.")
		size := must(strconv.ParseInt(f[3], 10, 64))
		total += size
		require(size <= 16<<20 && total <= 64<<20, "Choose a smaller project (16 MB per file, 64 MB total).")
		require(valid(path, true), "Unsupported project path.")
		for p := path; p != "."; p = filepath.Dir(p) {
			paths[p] = true
		}
		require(len(paths) <= 1500, "Choose a project with up to 1,500 files and folders.")
	}
	r.git("checkout", "-q", "--detach", sha)
	task := newTask(r, "studio/"+id(6), "Workspace", sha)
	item := Row{"id": key, "name": name, "branch": branch, "sha": sha, "publicName": public, "initial": task}
	check(os.WriteFile(filepath.Join(dir, "project.tmp"), encode(item), 0600))
	check(os.Rename(filepath.Join(dir, "project.tmp"), filepath.Join(dir, "project.json")))
	done = true
	return item
}
