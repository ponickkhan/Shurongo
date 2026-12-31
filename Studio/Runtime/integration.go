package main

import (
	"io/fs"
	"maps"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"unicode/utf8"
)

type work struct {
	ID, After        string
	Files, Inherited Files
	Parents          []string
}
type plan struct {
	Base     Files
	Tasks    []work
	Assemble bool
}

func snapshotFiles(dir string, stage bool) Files {
	src := Files{}
	total := 0
	check(filepath.WalkDir(dir, func(p string, d fs.DirEntry, e error) error {
		if e != nil {
			return e
		}
		if d.IsDir() || !d.Type().IsRegular() {
			return nil
		}
		rel := must(filepath.Rel(dir, p))
		if stage && !web(rel) && !suffixes(".py .json")(rel) {
			return nil
		}
		require(valid(rel, true) && must(d.Info()).Size() <= 16<<20, "Unsupported file in snapshot.")
		data := must(os.ReadFile(p))
		total += len(data)
		require(total <= 64<<20 && utf8.Valid(data), "Invalid text in snapshot.")
		src[rel] = string(data)
		return nil
	}))
	return src
}
func integrate(q plan) Row {
	dir := temp()
	defer os.RemoveAll(dir)
	base := filepath.Join(dir, "check")
	check(os.Mkdir(base, 0700))
	r := repo(base)
	r.git("init", "-q", "-b", "main")
	snapshot := func(rev string) Files {
		dest := must(os.MkdirTemp(dir, "view-"))
		defer os.RemoveAll(dest)
		index := filepath.Join(dir, "index-"+id(6))
		defer os.Remove(index)
		for _, args := range [][]string{{"read-tree", rev}, {"checkout-index", "-a", "--prefix=" + dest + "/"}} {
			execute(base, append(cleanEnv(), "GIT_INDEX_FILE="+index), 15, nil, filepath.Join(helpers, "git"), args...).ok()
		}
		return snapshotFiles(dest, false)
	}
	revision := func(files Files, msg string) string {
		for name := range files {
			require(valid(name, false), "Invalid file in task.")
		}
		// Empty this temporary checkout only. Never modify an actual task or repository.
		for _, f := range must(os.ReadDir(base)) {
			if f.Name() != ".git" {
				check(os.RemoveAll(filepath.Join(base, f.Name())))
			}
		}
		put(base, files)
		r.git("add", "-A", "-f", "--", ".")
		r.git("commit", "--allow-empty", "-qm", msg)
		return r.git("rev-parse", "HEAD")
	}
	start := revision(q.Base, "Session base")
	merge := func(a, b, label string) (string, string) {
		res := r.call(nil, "merge-tree", "--write-tree", "--name-only", "--no-messages", a, b)
		rows := strings.Split(strings.TrimSpace(string(res.data)), "\n")
		if res.code != 0 {
			require(len(rows) > 1, "Couldn’t compare these changes.")
			return "", strings.Join(rows[1:], ", ")
		}
		return r.git("commit-tree", rows[0], "-p", a, "-p", b, "-m", label), ""
	}
	assembled := Files{}
	checks := map[string]Row{}
	order := []string{}
	combine := func(ids []string) (string, string) {
		v := start
		for _, k := range ids {
			next, c := merge(v, assembled[k], k)
			if c != "" {
				return "", c
			}
			v = next
		}
		return v, ""
	}
	seen := map[string]bool{}
	for _, t := range q.Tasks {
		require(!seen[t.ID] && t.ID != "", "Duplicate or empty task.")
		seen[t.ID] = true
	}
	pending := q.Tasks
	for wave := 1; len(pending) > 0; wave++ {
		ready, later := []work{}, []work{}
		for _, t := range pending {
			if t.Parents == nil && t.After != "" {
				t.Parents = []string{t.After}
			}
			ok := true
			for _, k := range t.Parents {
				if checks[k] == nil {
					ok = false
				}
			}
			if ok {
				ready = append(ready, t)
			} else {
				later = append(later, t)
			}
		}
		require(len(ready) > 0, "Unknown or cyclic task dependency.")
		pending = later
		var jobs []string
		for _, t := range ready {
			k := t.ID
			fail := func(log string) { checks[k] = Row{"ok": false, "wave": wave, "log": log} }
			failed := []string{}
			for _, parent := range t.Parents {
				if checks[parent]["ok"] != true {
					failed = append(failed, parent)
				}
			}
			if len(failed) > 0 {
				fail("Blocked by " + strings.Join(failed, ", "))
				continue
			}
			prev, c := combine(t.Parents)
			if c != "" {
				fail("Conflicts with parents in " + c)
				continue
			}
			from := start
			if t.Inherited != nil {
				if !maps.Equal(t.Inherited, snapshot(prev)) {
					fail("Upstream changed. Rebuild this step.")
					continue
				}
				from = prev
			}
			r.git("checkout", "-q", "--detach", from)
			rev := revision(t.Files, k)
			if t.Inherited == nil && len(t.Parents) > 0 {
				rev, c = merge(prev, rev, k)
				if c != "" {
					fail("Conflicts with parents in " + c)
					continue
				}
			}
			assembled[k] = rev
			order = append(order, k)
			if q.Assemble {
				checks[k] = Row{"ok": true, "wave": wave, "log": ""}
			} else {
				jobs = append(jobs, k)
			}
		}
		// Each worker sees a private snapshot. Only the coordinator mutates the DAG.
		var wg sync.WaitGroup
		lim := make(chan struct{}, 3)
		done := make(chan struct {
			k      string
			result Row
		}, len(jobs))
		for _, k := range jobs {
			files := snapshot(assembled[k])
			lim <- struct{}{}
			wg.Add(1)
			go func() {
				defer wg.Done()
				defer func() { <-lim }()
				res := tests(files, "")
				res["wave"] = wave
				done <- struct {
					k      string
					result Row
				}{k, res}
			}()
		}
		wg.Wait()
		close(done)
		for v := range done {
			checks[v.k] = v.result
		}
	}
	out := Row{"ok": false, "checks": checks, "log": "", "pair": []string{}}
	for _, k := range keys(checks) {
		if checks[k]["ok"] != true {
			if q.Assemble {
				return Row{"error": checks[k]["log"]}
			}
			out["log"] = "Combined check paused. Resolve failed or blocked tasks first."
			return out
		}
	}
	merged, c := combine(order)
	if c != "" {
		if q.Assemble {
			return Row{"error": "Overlapping edits in " + c}
		}
		out["log"] = "Merge conflict in " + c
		return out
	}
	files := snapshot(merged)
	if q.Assemble {
		return Row{"files": files}
	}
	maps.Copy(out, tests(files, ""))
	if out["ok"] != true {
		for i, k := range order {
			for _, j := range order[:i] {
				pair, c := merge(assembled[j], assembled[k], j+" + "+k)
				if c == "" && tests(snapshot(pair), "")["ok"] != true {
					out["pair"] = []string{j, k}
					return out
				}
			}
		}
		return out
	}
	regression := Files{}
	for k, v := range q.Base {
		if testPath(k) {
			regression[k] = v
		}
	}
	for k, v := range files {
		if !testPath(k) {
			regression[k] = v
		}
	}
	old := tests(regression, "")
	out["regression"] = old
	out["ok"] = old["ok"]
	if old["ok"] != true {
		out["log"] = "Original regression suite failed.\n" + old["log"].(string)
	}
	return out
}
