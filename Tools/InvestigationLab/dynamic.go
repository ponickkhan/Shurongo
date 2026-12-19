//go:build shurongo_test

// The test bundle accepts only the exact compiled fixture requests. No
// user-supplied program or query is passed to the test container.
package main

import (
	"context"
	"fmt"
	"golang.org/x/crypto/ssh"
	"io"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"time"
)

const fixtureSQL = `BEGIN READ ONLY;
SET LOCAL search_path = pg_catalog;
SET LOCAL standard_conforming_strings = on;
SET LOCAL statement_timeout = '2500ms';
SET LOCAL lock_timeout = '500ms';
SELECT pg_catalog.left(COALESCE(pg_catalog.json_agg(q)::text, '[]'),4097) FROM (SELECT "state", pg_catalog.count(*) AS "total" FROM "agent_read"."jobs" GROUP BY "state" ORDER BY "state" LIMIT 25) AS q;
ROLLBACK;
`

const fixturePSQL = "/usr/bin/env -i LC_ALL=C PGCLIENTENCODING=UTF8 PGOPTIONS='-c default_transaction_read_only=on' /usr/bin/psql -X -w -qAt -v ON_ERROR_STOP=1 -h /var/run/postgresql -d postgres"

func init() {
	container := os.Getenv("SHURONGO_TEST_DATABASE")
	if !regexp.MustCompile("^shurongo-test-[0-9a-f]{32}$").MatchString(container) {
		return
	}
	dynamicRequest = func(ch ssh.Channel, req *ssh.Request, command string) bool {
		if command != fixturePSQL && command != `/bin/bash -o pipefail -c '/usr/bin/uname '\''-s'\'' | /usr/bin/wc '\''-l'\'''` {
			return false
		}
		if req.Reply(true, nil) != nil {
			return true
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		args := []string{"--context", "desktop-linux", "exec", "-i", "-u", "postgres", container}
		if command == fixturePSQL {
			data, err := io.ReadAll(io.LimitReader(ch, 4096))
			if err != nil || string(data) != fixtureSQL {
				fmt.Println("invalid.sql")
				return true
			}
			args = append(args, "psql", "-X", "-w", "-qAt", "-v", "ON_ERROR_STOP=1", "-U", "reader", "-d", "postgres")
			fmt.Println("sql.read")
		} else {
			args = append(args, "sh", "-c", "uname -s | wc -l")
			fmt.Println("terminal.read")
		}
		cmd := exec.CommandContext(ctx, "docker", args...)
		if command == fixturePSQL {
			cmd.Stdin = strings.NewReader(fixtureSQL)
		}
		data, err := cmd.Output()
		if err != nil || len(data) > 4096 {
			fmt.Println("fixture.failed")
			return true
		}
		if _, err = ch.Write(data); err == nil {
			ch.SendRequest("exit-status", false, ssh.Marshal(struct{ Code uint32 }{0}))
		}
		return true
	}
}
