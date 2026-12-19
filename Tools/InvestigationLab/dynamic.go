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

// The test host accepts only the four expected, literal test updates.
const fixtureWriteCommand = "/usr/bin/env -i LC_ALL=C PGCLIENTENCODING=UTF8 /usr/bin/psql -X -w -qAt -v ON_ERROR_STOP=1 -h /var/run/postgresql -d postgres"
const fixtureWrite = `BEGIN;
SET LOCAL search_path = pg_catalog;
SET LOCAL standard_conforming_strings = on;
SET LOCAL statement_timeout = '2500ms';
SET LOCAL lock_timeout = '500ms';
SELECT "id" FROM ONLY "agent_read"."jobs" LIMIT 0;
SELECT 1 / count(*) FROM pg_class c
JOIN pg_index i ON i.indrelid=c.oid AND i.indisprimary AND i.indisvalid AND i.indnkeyatts=1
JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum=i.indkey[0] AND a.attname='id'
WHERE c.oid='"agent_read"."jobs"'::regclass AND c.relkind='r' AND NOT c.relispartition
  AND NOT c.relhasrules AND NOT c.relhastriggers
  AND a.atttypid IN ('int2'::regtype,'int4'::regtype,'int8'::regtype)
  AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname=current_user AND NOT rolsuper AND NOT rolbypassrls AND oid<>c.relowner);
WITH changed AS (UPDATE ONLY "agent_read"."jobs" SET "state" = 'ready' WHERE "id" IN (%d) AND "state" IS NOT DISTINCT FROM 'held' RETURNING "id")
SELECT 1 / (count(*) = 1)::int FROM changed;
SELECT 1 / (count(*) = 1)::int FROM ONLY "agent_read"."jobs" WHERE "id" IN (%d) AND "state" IS NOT DISTINCT FROM 'ready';
COMMIT;
SELECT 'committed 1';
`

func init() {
	container := os.Getenv("SHURONGO_TEST_DATABASE")
	if !regexp.MustCompile("^shurongo-test-[0-9a-f]{32}$").MatchString(container) {
		return
	}
	dynamicRequest = func(ch ssh.Channel, req *ssh.Request, command string) bool {
		const start = "/usr/bin/systemctl --no-pager --no-ask-password start sync.service && /usr/bin/systemctl --no-pager --no-ask-password is-active --quiet sync.service && /usr/bin/printf 1"
		if command != start && command != fixtureWriteCommand && command != fixturePSQL && command != `/bin/bash -o pipefail -c '/usr/bin/uname '\''-s'\'' | /usr/bin/wc '\''-l'\'''` {
			return false
		}
		if req.Reply(true, nil) != nil {
			return true
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		args := []string{"--context", "desktop-linux", "exec", "-i", "-u", "postgres", container}
		if command == start {
			fmt.Println("start.request")
			var worker recoveryLab
			defer worker.close()
			for _, step := range []string{"worker.preflight", "worker.restart " + strings.Repeat("c", 64), "worker.verify"} {
				if _, err := worker.execute(step); err != nil {
					return true
				}
			}
			fmt.Println("start.verified")
			if _, err := ch.Write([]byte("1")); err == nil {
				ch.SendRequest("exit-status", false, ssh.Marshal(struct{ Code uint32 }{0}))
			}
			return true
		}
		var input string
		if command == fixtureWriteCommand {
			data, err := io.ReadAll(io.LimitReader(ch, 4096))
			for id := 1; id <= 4; id++ {
				expected := fmt.Sprintf(fixtureWrite, id, id)
				if err == nil && string(data) == expected {
					input = expected
					fmt.Printf("sql.update.%d\n", id)
					break
				}
			}
			if input == "" {
				fmt.Println("invalid.write")
				return true
			}
			args = append(args, "psql", "-X", "-w", "-qAt", "-v", "ON_ERROR_STOP=1", "-U", "editor", "-d", "postgres")
		} else if command == fixturePSQL {
			input = fixtureSQL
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
		if input != "" {
			cmd.Stdin = strings.NewReader(input)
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
