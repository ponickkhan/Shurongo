package main

import (
	"encoding/json"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
)

type entry struct {
	Kind    string   `json:"kind"`
	Digest  string   `json:"digest"`
	Symbols []string `json:"symbols"`
	Imports []string `json:"imports"`
	Errors  []string `json:"errors"`
	Deps    []string `json:"deps"`
}
type indexJob struct {
	Source   Files
	Previous map[string]entry
	Goal     string
	Paths    []string
}

var web = suffixes(".php .phtml .html .htm .css .js .mjs .cjs .jsx")

func suffixes(v string) func(string) bool {
	list := strings.Fields(v)
	return func(p string) bool { return slices.Contains(list, strings.ToLower(filepath.Ext(p))) }
}
func parse(src Files) map[string]entry {
	out := map[string]entry{}
	if len(src) == 0 {
		return out
	}
	res := execute("/", cleanEnv(), 18, encode(src), filepath.Join(bin, "studio-index"))
	check(json.Unmarshal(res.ok(), &out))
	require(slices.Equal(keys(out), keys(src)), "Incomplete syntax index.")
	return out
}

var declaration = regexp.MustCompile("^\\s*(?:(?:public|private|static|abstract|export|final|default|async|open|internal|pub)\\s+)*(?:class|interface|func|function|struct|type|enum|trait|protocol|fn|const|def|let)\\s+")
var reference = regexp.MustCompile("(?:from\\s+|import\\s+|require\\(\\s*|#include\\s*)['\"]([^'\"]+)['\"]")
var words = regexp.MustCompile("[a-z0-9_]{3,}")

func index(q indexJob) Row {
	out := map[string]entry{}
	fresh := Files{}
	for p, t := range q.Source {
		d := stamp([]byte(t))
		old := q.Previous[p]
		if old.Digest == d && old.Errors != nil {
			out[p] = old
			continue
		}
		if web(p) || strings.HasSuffix(p, ".py") {
			fresh[p] = t
			continue
		}
		v := entry{Kind: "symbols", Digest: d, Symbols: []string{}, Imports: []string{}, Errors: []string{}}
		for i, line := range strings.Split(t, "\n") {
			if declaration.MatchString(line) {
				v.Symbols = append(v.Symbols, strconv.Itoa(i+1)+" "+short(strings.TrimSpace(line), 136))
			}
			for _, x := range reference.FindAllStringSubmatch(line, -1) {
				v.Imports = append(v.Imports, x[1])
			}
		}
		out[p] = v
	}
	for p, v := range parse(fresh) {
		v.Digest = stamp([]byte(fresh[p]))
		out[p] = v
	}
	classes := Files{}
	for _, p := range keys(out) {
		v := out[p]
		if v.Kind == "PHP AST" {
			for _, sym := range v.Symbols {
				f := strings.SplitN(sym, " ", 3)
				if len(f) == 3 && slices.Contains([]string{"class", "trait", "interface", "enum"}, f[1]) {
					classes[strings.ToLower(strings.ReplaceAll(f[2], "\\", "/"))] = p
				}
			}
		}
	}
	tokens := map[string]bool{}
	for _, w := range words.FindAllString(strings.ToLower(q.Goal), -1) {
		tokens[w] = true
	}
	scores := map[string]int{}
	rules := Files{}
	for _, p := range keys(out) {
		v := out[p]
		deps := map[string]bool{}
	refs:
		for _, imp := range v.Imports {
			if imp == "" {
				continue
			}
			if target := classes[strings.ToLower(strings.Trim(imp, "/"))]; v.Kind == "PHP AST" && target != "" {
				deps[target] = true
				continue
			}
			roots := []string{filepath.Dir(p), "", "src"}
			if strings.HasPrefix(imp, "/") {
				roots = []string{""}
			}
			for _, root := range roots {
				key := filepath.Join(root, strings.TrimLeft(imp, "/"))
				for _, ext := range []string{"", ".py", "/__init__.py", ".ts", ".js", ".tsx", ".jsx", ".mjs", ".cjs", ".php", ".css", ".html", "/index.ts", "/index.js", "/index.mjs"} {
					if _, ok := q.Source[key+ext]; ok {
						deps[key+ext] = true
						continue refs
					}
				}
			}
		}
		delete(deps, p)
		v.Deps = keys(deps)
		v.Imports = v.Imports[:min(120, len(v.Imports))]
		v.Symbols = v.Symbols[:min(100, len(v.Symbols))]
		out[p] = v
		seen := map[string]bool{}
		for _, w := range words.FindAllString(strings.ToLower(p+" "+strings.Join(v.Symbols, " ")), -1) {
			if tokens[w] && !seen[w] {
				scores[p]++
				seen[w] = true
			}
		}
		if len(rules) < 8 && slices.Contains(strings.Fields("agents.md claude.md package.json pyproject.toml go.mod composer.json cargo.toml package.swift tsconfig.json"), strings.ToLower(filepath.Base(p))) {
			rules[p] = short(q.Source[p], 2500)
		}
	}
	paths := keys(out)
	sort.SliceStable(paths, func(i, j int) bool { return scores[paths[i]] > scores[paths[j]] })
	context := Files{}
	budget := 88000
	add := func(p string) {
		t, exists := q.Source[p]
		_, dup := context[p]
		if exists && !dup && len(t) <= budget {
			context[p] = t
			budget -= len(t)
		}
	}
	for _, p := range q.Paths {
		add(p)
	}
	for _, p := range q.Paths {
		for _, d := range out[p].Deps {
			add(d)
		}
	}
	var buf strings.Builder
	for _, p := range paths {
		v := out[p]
		for _, d := range v.Deps {
			if slices.Contains(q.Paths, d) {
				add(p)
				break
			}
		}
		line := p + " [" + v.Kind + "] " + strings.Join(v.Errors[:min(1, len(v.Errors))], " ") + " " + strings.Join(v.Symbols[:min(9, len(v.Symbols))], ", ") + " -> " + strings.Join(v.Deps[:min(8, len(v.Deps))], ", ")
		if buf.Len()+len(line) < 47000 {
			buf.WriteString(line + "\n")
		}
	}
	return Row{"entries": out, "rules": rules, "context": context, "overview": buf.String()}
}
