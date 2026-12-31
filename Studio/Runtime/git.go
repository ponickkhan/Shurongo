package main

import (
	"bytes"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

type request struct {
	Local                                    bool
	Action, Path, Value, Stamp, Tree, Commit string
	Staged                                   bool
	Hunk                                     *int
}

func gitState(r repo) Row {
	changes := Files{}
	for _, e := range strings.Split(string(r.raw("status", "--porcelain=v1", "-z", "--no-renames", "-uall")), "\x00") {
		if len(e) > 3 {
			changes[e[3:]] = e[:2]
		}
	}
	op := ""
	for _, p := range []string{"MERGE_HEAD", "CHERRY_PICK_HEAD", "rebase-merge", "rebase-apply"} {
		path := r.git("rev-parse", "--git-path", p)
		if _, err := os.Stat(path); err == nil {
			op = map[string]string{"MERGE_HEAD": "merge", "CHERRY_PICK_HEAD": "cherry-pick", "rebase-merge": "rebase", "rebase-apply": "rebase"}[p]
		}
	}
	lines := func(args ...string) []string {
		v := r.git(args...)
		if v == "" {
			return []string{}
		}
		return strings.Split(v, "\n")
	}
	head := strings.TrimSpace(string(r.call(nil, "rev-parse", "--verify", "HEAD").data))
	history := []string{}
	if head != "" {
		history = lines("log", "-35", "--format=%H %s")
	}
	return Row{"changes": changes, "branch": r.git("branch", "--show-current"), "head": head, "branches": lines("branch", "--format=%(refname:short)"), "history": history, "stashes": lines("stash", "list", "--format=%gd %s"), "operation": op, "remote": slices.Contains(lines("remote"), "origin")}
}
func details(r repo, a request) Row {
	flags := []string{"--no-ext-diff", "--no-textconv", "--no-color", "--no-renames", "--full-index"}
	var raw []byte
	switch {
	case a.Commit != "":
		require(match("^[a-f0-9]{40}$", a.Commit), "Invalid commit.")
		raw = r.raw("show", "--no-ext-diff", "--no-textconv", "--format=medium", a.Commit)
	case a.Path != "":
		require(valid(a.Path, true), "Choose a Git file.")
		rel := ":(literal)" + a.Path
		args := []string{"diff"}
		if a.Staged {
			args = append(args, "--cached")
		}
		raw = r.raw(append(append(args, flags...), "--", rel)...)
		if len(raw) == 0 && !a.Staged && len(r.raw("ls-files", "-o", "--exclude-standard", "--", rel)) > 0 {
			require(must(os.Lstat(a.Path)).Mode().IsRegular() && must(filepath.EvalSymlinks(a.Path)) == a.Path, "Links cannot be previewed.")
			x := r.call(nil, append(append([]string{"diff", "--no-index"}, flags...), "--", "/dev/null", a.Path)...)
			require(x.code == 0 || x.code == 1, "Cannot preview file.")
			raw = x.data
		}
	default:
		raw = r.raw("diff", "--cached", "--stat", "--no-ext-diff", "--no-textconv")
	}
	hunks := []string{}
	text := string(raw)
	if len(raw) > 524288 {
		text = "Diff exceeds 512 KB. Inspect in the terminal."
	} else {
		offsets := regexp.MustCompile("(?m)^@@ ").FindAllStringIndex(text, -1)
		for i, pos := range offsets {
			end := len(text)
			if i+1 < len(offsets) {
				end = offsets[i+1][0]
			}
			hunks = append(hunks, text[pos[0]:end])
		}
	}
	return Row{"diff": text, "stamp": stamp(raw), "hunks": hunks}
}
func gitOperation(a request) Row {
	r := repo(wd)
	p, v := a.Path, a.Value
	meta := must(os.Lstat(".git"))
	require((!a.Local && meta.Mode().IsRegular() || a.Local && meta.IsDir()) && must(filepath.EvalSymlinks(r.git("rev-parse", "--show-toplevel"))) == must(filepath.EvalSymlinks(wd)), "Use a Studio task worktree.")
	file := ":(literal)" + p
	switch a.Action {
	case "status":
	case "headFile":
		require(valid(p, false), "Invalid project path.")
		rev := r.git("rev-parse", "HEAD")
		row := string(r.raw("ls-tree", "-l", "-z", rev, "--", file))
		result := Row{"commitBase": rev}
		if row != "" {
			header, path, _ := strings.Cut(row, "\t")
			f := strings.Fields(header)
			require(path == p+"\x00" && len(f) == 4 && (f[0] == "100644" || f[0] == "100755") && f[1] == "blob" && must(strconv.Atoi(f[3])) <= 65536, "Choose a text file under 64 KB.")
			data := r.raw("cat-file", "blob", f[2])
			require(!bytes.Contains(data, []byte{0}) && utf8.Valid(data), "Binary file.")
			result["headText"] = string(data)
		}
		return result
	case "diff":
		return details(r, a)
	case "test":
		tree := r.git("write-tree")
		dir := temp()
		defer os.RemoveAll(dir)
		r.git("checkout-index", "-a", "--prefix="+dir+"/")
		check := tests(snapshotFiles(dir, true), "")
		require(r.git("write-tree") == tree, "Index changed during checks.")
		return Row{"tested": tree, "passed": check["ok"], "report": check["log"], "scope": check["scope"]}
	case "stage", "unstage", "discard":
		require(valid(p, true) && a.Commit == "", "Select a file.")
		d := details(r, a)
		require(d["stamp"] == a.Stamp, "The diff changed. Refresh before continuing.")
		if a.Hunk != nil && *a.Hunk >= 0 {
			hunks := d["hunks"].([]string)
			require(*a.Hunk < len(hunks), "Select a current change.")
			text := d["diff"].(string)
			header, _, _ := strings.Cut(text, "\n@@ ")
			require(utf8.ValidString(text) && !match("(?m)^(new file mode|deleted file mode|old mode|new mode)", header), "Use the whole file action.")
			patch := []byte(header + "\n" + hunks[*a.Hunk])
			args := []string{"apply"}
			if a.Action != "discard" {
				args = append(args, "--cached")
			}
			if a.Action != "stage" {
				args = append(args, "-R")
			}
			r.call(patch, append(args, "--check", "-")...).ok()
			r.call(patch, append(args, "-")...).ok()
		} else {
			switch a.Action {
			case "stage":
				r.git("add", "--", file)
			case "unstage":
				if r.call(nil, "rev-parse", "--verify", "HEAD").code == 0 {
					r.git("restore", "--staged", "--", file)
				} else {
					r.git("rm", "--cached", "--", file)
				}
			case "discard":
				r.git("restore", "--worktree", "--", file)
			}
		}
	case "commit":
		require(strings.TrimSpace(v) != "" && len(v) < 2048 && r.git("write-tree") == a.Tree, "Check the staged changes and enter a message.")
		r.git("commit", "-m", v)
	case "branch", "switch", "merge", "rebase":
		require(!strings.HasPrefix(v, "-") && r.git("check-ref-format", "--branch", v) == v, "Invalid branch.")
		st := gitState(r)
		require(len(st["changes"].(Files)) == 0, "Commit or stash your changes first.")
		if a.Action == "branch" {
			r.git("switch", "-c", v)
		} else {
			require(slices.Contains(st["branches"].([]string), v), "Choose a local branch.")
			r.git(a.Action, v)
		}
	case "cherry-pick":
		require(match("^[a-f0-9]{40}$", v) && len(gitState(r)["changes"].(Files)) == 0, "Pick a commit with a clean working tree.")
		r.git(a.Action, v)
	case "continue", "abort":
		op := gitState(r)["operation"].(string)
		require(op != "", "Nothing to continue or abort.")
		r.git(op, "--"+a.Action)
	case "stash":
		if v == "" {
			v = "Studio checkpoint"
		}
		r.git("stash", "push", "-u", "-m", v)
	case "apply":
		require(match("^stash@[{][0-9]+[}]$", v) && len(gitState(r)["changes"].(Files)) == 0, "Apply a stash to a clean working tree.")
		r.git("stash", "apply", v)
	case "ours", "theirs":
		require(valid(p, true) && gitState(r)["changes"].(Files)[p] != "", "Select a conflict.")
		r.git("restore", "--"+a.Action, "--worktree", "--", file)
	case "push":
		st := gitState(r)
		require(st["remote"] == true && st["branch"] == v && v != "" && !slices.Contains([]string{"main", "master", "production"}, v) && st["head"] == a.Commit, "Check branch, revision and origin.")
		args := []string{"push"}
		if filepath.IsAbs(r.git("remote", "get-url", "--push", "origin")) {
			args = append(args, "--receive-pack=git receive-pack")
		}
		r.git(append(args, "origin", a.Commit+":refs/heads/"+v)...)
	default:
		panic(issue("Unsupported Git action."))
	}
	st := gitState(r)
	st["tree"] = strings.TrimSpace(string(r.call(nil, "write-tree").data))
	st["summary"] = r.git("diff", "--cached", "--stat", "--no-renames")
	return st
}
