package main

import (
	"encoding/json"
	"maps"
	"os"
	"strings"
	"testing"
)

// Exercise the same child entry point as the shipped appliance.
func TestMain(m *testing.M) {
	if len(os.Args) == 2 && os.Args[1] == "--sync-worker" {
		os.Exit(workerMain())
	}
	os.Exit(m.Run())
}

func TestOnlyOneReplacement(t *testing.T) {
	if err := failedWorker(); err != nil {
		t.Fatal(err)
	}
	lab := new(recoveryLab)
	t.Cleanup(lab.close)
	if _, err := lab.execute("worker.preflight"); err != nil {
		t.Fatal(err)
	}
	keys := []string{strings.Repeat("a", 64), strings.Repeat("b", 64)}
	starts := make(chan string, 8)
	for i := range cap(starts) {
		go func(key string) {
			if _, err := lab.execute("worker.restart " + key); err != nil {
				starts <- ""
				return
			}
			starts <- key
		}(keys[i%2])
	}
	var winner string
	for range cap(starts) {
		if key := <-starts; key != "" {
			if winner != "" {
				t.Fatal("a second worker started")
			}
			winner = key
		}
	}
	if winner == "" {
		t.Fatal("no worker started")
	}
	data, err := lab.execute("worker.verify")
	var rows []map[string]string
	if err != nil || json.Unmarshal(data, &rows) != nil || len(rows) != 1 || !maps.Equal(rows[0], map[string]string{
		"worker": "online", "key": winner, "starts": "1", "probes": "2",
	}) {
		t.Fatal("wrong replacement evidence", err)
	}
}

func TestLostWorkerAfterDispatch(t *testing.T) {
	lab := new(recoveryLab)
	t.Cleanup(lab.close)
	if _, err := lab.execute("worker.preflight"); err != nil {
		t.Fatal(err)
	}
	restart := "worker.restart " + strings.Repeat("a", 64)
	if _, err := lab.execute(restart); err != nil {
		t.Fatal(err)
	}
	if err := lab.cmd.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	if _, err := lab.execute("worker.verify"); err == nil {
		t.Fatal("dead worker verified")
	}
	if _, err := lab.execute(restart); err == nil {
		t.Fatal("failure triggered a second start")
	}
}
