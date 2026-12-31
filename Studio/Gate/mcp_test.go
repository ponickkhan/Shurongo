package main

import (
	"strings"
	"testing"
)

func TestMCPScope(t *testing.T) {
	s, b := strings.Repeat("a", 64), strings.Repeat("b", 64)
	catalog := map[string]bool{"sample": true}
	m := permit{Session: s, Binding: b, Call: `{"name":"sample","arguments":{"id":5}}`, Rule: "once"}
	m.Approved = digest(s + "\n" + b + "\n" + m.Call)
	if _, ok := gated(m, s, b, catalog); !ok {
		t.Fatal("missing dispatch")
	}
	for i := 0; i < 6; i++ {
		next := m
		switch i {
		case 0:
			next.Rule = "block"
		case 1:
			next.Call = strings.Replace(next.Call, "5", "7", 1)
		case 2:
			next.Session = b
		case 3:
			next.Binding = s
		case 4:
			next.Rule = ""
		case 5:
			next.Call = `{"name":"another","arguments":{}}`
			next.Approved = digest(s + "\n" + b + "\n" + next.Call)
		}
		if _, ok := gated(next, s, b, catalog); ok {
			t.Fatalf("accepted altered authority %d", i)
		}
	}
}

func TestRefreshBoundaries(t *testing.T) {
	original := []spec{{"read", "Read", "{}"}}
	extra := []spec{{"write", "Write", "{}"}, {"read", "Read", "{}"}}
	if !sameSpec("read", original, extra) || sameSpec("write", original, extra) {
		t.Fatal("catalog expanded")
	}
	extra[1].Schema = "changed"
	if sameSpec("read", original, extra) || sameSpec("read", original, nil) {
		t.Fatal("stale tool")
	}
}
