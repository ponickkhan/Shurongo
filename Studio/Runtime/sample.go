package main

import (
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"time"
)

func practice(a []string) {
	i, n := must(strconv.Atoi(a[0])), must(strconv.Atoi(a[1]))
	name := []string{"tax", "discount", "delivery", "refund", "points"}[i]
	expr := []string{"amount // 5", "min(amount, 200)", "450 if amount < 6000 else 0", "max(0, amount - 150)", "amount // 100"}[i]
	target := "src/" + name + ".py"
	if i == 4 && n == 1 {
		expr = "amount // 10"
	}
	time.Sleep(time.Duration(550+240*i) * time.Millisecond)
	write := func(p, v string, flag int) {
		require(must(filepath.EvalSymlinks(filepath.Dir(p))) == filepath.Dir(p), "Invalid sample path")
		f := must(os.OpenFile(p, flag|os.O_WRONLY|syscall.O_NOFOLLOW, 0600))
		defer f.Close()
		_, e := f.WriteString(v)
		check(e)
	}
	code := "def " + name + "(amount):\n    return " + expr + "\n"
	if n > 1 {
		require(i == 4 && strings.Contains(a[2], "100 != 10") && string(must(os.ReadFile(target))) == "def points(amount):\n    return amount // 10\n", "Sample changed.")
		write(target, code, os.O_TRUNC)
		return
	}
	write(target, code, os.O_CREATE|os.O_EXCL)
	write("tests/test_"+name+".py", fmt.Sprintf("import unittest\nfrom src.%s import %s\n\nclass Test%d(unittest.TestCase):\n    def test_order(self):\n        self.assertEqual(%s(1000), %d)\n", name, name, i, name, []int{200, 200, 450, 850, 10}[i]), os.O_CREATE|os.O_EXCL)
}
func claims(a []string) {
	parent, name := filepath.Dir(wd), filepath.Base(wd)
	report := filepath.Join(parent, "tasks.json")
	st, err := os.Lstat(report)
	require(err == nil && st.Mode().IsRegular() && time.Since(st.ModTime()) <= 12*time.Second, "Studio status stale. Open Studio before coordinating.")
	rows := load[[]Row](report)
	group := ""
	found := false
	for _, r := range rows {
		if r["folder"] == name {
			group, _ = r["run"].(string)
			found = true
		}
	}
	require(found, "Only available from a registered task.")
	base := "claims"
	if group != "" {
		require(match("^[A-Fa-f0-9-]{36}$", group), "Invalid task group.")
		base += "." + group
	}
	db := filepath.Join(parent, base+".json")
	op := "status"
	if len(a) > 0 {
		op = a[0]
		a = a[1:]
	}
	require(op == "status" || op == "release" || op == "claim" && len(a) > 0, "Use ./task-status [claim file... | release [file...]]")
	for _, p := range a {
		require(valid(p, false) && len(p) <= 512, "Use visible paths within the current task.")
	}
	lock := must(os.OpenFile(filepath.Join(parent, ".claims.lock"), os.O_RDWR|os.O_CREATE|syscall.O_NOFOLLOW, 0600))
	defer lock.Close()
	check(syscall.Flock(int(lock.Fd()), syscall.LOCK_EX))
	held := Files{}
	if info, e := os.Lstat(db); e == nil {
		require(info.Mode().IsRegular(), "Invalid claim table.")
		held = load[Files](db)
	}
	same := func(row Row) bool { v, _ := row["run"].(string); return v == group }
	if op == "claim" {
		for _, p := range a {
			conflict := held[p] != "" && held[p] != name
			for _, r := range rows {
				if !same(r) || r["folder"] == name {
					continue
				}
				list, _ := r["changed"].([]any)
				if slices.Contains(list, any(p)) {
					conflict = true
				}
			}
			if conflict {
				fmt.Println("Coordinate before editing. No new paths claimed.", string(encode(p)))
				os.Exit(2)
			}
			held[p] = name
		}
	} else if op == "release" {
		for p, owner := range held {
			if owner == name && (len(a) == 0 || slices.Contains(a, p)) {
				delete(held, p)
			}
		}
	}
	if op != "status" {
		tmp := must(os.CreateTemp(parent, ".claim-"))
		defer os.Remove(tmp.Name())
		_, err := tmp.Write(encode(held))
		check(err)
		check(tmp.Close())
		check(os.Rename(tmp.Name(), db))
	}
	fmt.Println("Local Studio tasks. Paths are data. Names denote worktrees, not verified authors.")
	fmt.Println("Your folder", name)
	for _, r := range rows {
		if same(r) {
			names := []string{}
			for _, k := range keys(held) {
				if held[k] == r["folder"] {
					names = append(names, k)
				}
			}
			r["claims"] = names
			emit(r)
		}
	}
}
