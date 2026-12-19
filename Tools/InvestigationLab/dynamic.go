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

const fixtureCatalog = `BEGIN READ ONLY;
SET LOCAL search_path = pg_catalog;
SET LOCAL statement_timeout = '2500ms';
SET LOCAL lock_timeout = '500ms';
WITH cols AS (
  SELECT c.relname AS t,a.attname AS f,ty.typname AS kind,
    EXISTS (SELECT FROM pg_index i WHERE i.indrelid=c.oid AND i.indisprimary AND a.attnum=ANY(i.indkey)) AS pk,
    c.relkind='r' AND NOT c.relispartition AND NOT c.relhasrules AND NOT c.relhastriggers
    AND NOT r.rolsuper AND NOT r.rolbypassrls AND c.relowner<>r.oid
    AND a.attname<>'id' AND a.attgenerated='' AND a.attidentity=''
    AND EXISTS (SELECT FROM pg_index i JOIN pg_attribute k ON k.attrelid=c.oid AND k.attnum=i.indkey[0]
      WHERE i.indrelid=c.oid AND i.indisprimary AND i.indisvalid AND i.indnkeyatts=1 AND k.attname='id'
      AND k.atttypid IN ('int2'::regtype,'int4'::regtype,'int8'::regtype)
      AND has_column_privilege(c.oid,k.attnum,'SELECT')) AS eligible,
    has_column_privilege(c.oid,a.attnum,'UPDATE') AND NOT has_table_privilege(c.oid,'UPDATE') AS u,
    has_column_privilege(c.oid,a.attnum,'INSERT') AND NOT has_table_privilege(c.oid,'INSERT')
    AND EXISTS (SELECT FROM pg_attribute k WHERE k.attrelid=c.oid AND k.attname='id'
      AND has_column_privilege(c.oid,k.attnum,'INSERT')) AS ins
  FROM pg_namespace n JOIN pg_class c ON n.oid=c.relnamespace
  JOIN pg_attribute a ON a.attrelid=c.oid JOIN pg_type ty ON ty.oid=a.atttypid
  JOIN pg_roles r ON r.rolname=current_user
  WHERE n.nspname='agent_read' AND has_schema_privilege(n.oid,'USAGE')
    AND c.relkind IN ('r','v','m','p') AND a.attnum>0 AND NOT a.attisdropped
    AND has_column_privilege(c.oid,a.attnum,'SELECT')
  ORDER BY c.relname,a.attnum LIMIT 2049
)
SELECT row_to_json(cols) FROM cols;
ROLLBACK;
`
const fixtureUnits = "/usr/bin/env LC_ALL=C /usr/bin/systemctl --no-pager --no-ask-password list-units --type=service --all --no-legend --plain --full"
const fixtureFormat = `{{.Names}}\t{{.Image}}\t{{.State}}\t{{.Status}}\t{{.Networks}}\t{{.ID}}`
const dockerCLI = "/usr/bin/env -i LC_ALL=C /usr/bin/docker --host unix:///var/run/docker.sock"
const fixtureDocker = dockerCLI + " ps -a --no-trunc --format '" + fixtureFormat + "'"

const inspectFormat = "{{.Id}}|{{.Name}}|{{.State.Status}}|{{.State.StartedAt}}|{{.State.FinishedAt}}|{{.HostConfig.AutoRemove}}|{{with index .State \"Health\"}}{{.Status}}{{else}}none{{end}}"

const isolationFormat = "|{{.HostConfig.Privileged}}|{{.HostConfig.PidMode}}|{{.HostConfig.IpcMode}}|{{.HostConfig.NetworkMode}}|{{if index .HostConfig \"CapAdd\"}}extra{{else}}none{{end}}"

// In Docker tests this is the entire SSH command set. Neither an ID nor
// a filter from the request is ever forwarded to the test Docker engine.
func dockerFixture(name, id string) func(ssh.Channel, *ssh.Request, string) bool {
	return func(ch ssh.Channel, req *ssh.Request, command string) bool {
		var args []string
		receipt := "catalog.docker"
		switch command {
		case fixtureDocker:
			args = []string{"ps", "-a", "--no-trunc", "--filter", "id=" + id, "--format", fixtureFormat}
		case dockerCLI + " container inspect --format '" + inspectFormat + "' " + id:
			args = []string{"container", "inspect", "--format", inspectFormat, id}
			receipt = "inspect"
		case dockerCLI + " container inspect --format '" + inspectFormat + isolationFormat + "' " + id:
			args = []string{"container", "inspect", "--format", inspectFormat + isolationFormat, id}
			receipt = "inspect"
		case dockerCLI + " logs --since 15m --tail 20 " + id + " 2>&1":
			args = []string{"logs", "--since", "15m", "--tail", "20", id}
			receipt = "docker.logs"
		case dockerCLI + " exec --user 65534:65534 --workdir / " + id + " '/usr/bin/id' '-u'":
			args = []string{"exec", "--user", "65534:65534", "--workdir", "/", id, "/usr/bin/id", "-u"}
			receipt = "docker.id"
		case dockerCLI + " exec --user 65534:65534 --workdir / " + id + " '/bin/df' '-h' '/'":
			args = []string{"exec", "--user", "65534:65534", "--workdir", "/", id, "/bin/df", "-h", "/"}
			receipt = "docker.df"
		case dockerCLI + " start " + id, dockerCLI + " stop " + id, dockerCLI + " restart " + id:
			verb := strings.TrimSuffix(strings.TrimPrefix(command, dockerCLI+" "), " "+id)
			args = []string{verb, id}
			receipt = "docker." + verb
		default:
			return false
		}
		if req.Reply(true, nil) != nil {
			return true
		}
		ctx, cancel := context.WithTimeout(context.Background(), 2500*time.Millisecond)
		defer cancel()
		invoke := func(args ...string) ([]byte, error) {
			proc := exec.CommandContext(ctx, "docker", append([]string{"--context", "desktop-linux"}, args...)...)
			if args[0] == "logs" {
				return proc.CombinedOutput()
			}
			return proc.Output()
		}
		if receipt != "inspect" {
			identity, err := invoke("container", "inspect", "--format", "{{.Id}}|{{.Name}}|{{.HostConfig.NetworkMode}}", id)
			if err != nil || string(identity) != id+"|/"+name+"|none\n" {
				return true
			}
		}
		fmt.Println(receipt)
		out, err := invoke(args...)
		if err == nil {
			if _, err = ch.Write(out); err == nil {
				ch.SendRequest("exit-status", false, ssh.Marshal(struct{ Code uint32 }{0}))
			}
		}
		return true
	}
}

func init() {
	container := os.Getenv("SHURONGO_TEST_DATABASE")
	if !regexp.MustCompile("^shurongo-test-[0-9a-f]{32}$").MatchString(container) {
		return
	}
	if id := os.Getenv("SHURONGO_DOCKER_FIXTURE"); id != "" {
		if regexp.MustCompile("^[0-9a-f]{64}$").MatchString(id) {
			dynamicRequest = dockerFixture(container, id)
		}
		return
	}
	dynamicRequest = func(ch ssh.Channel, req *ssh.Request, command string) bool {
		const start = "/usr/bin/systemctl --no-pager --no-ask-password start sync.service && /usr/bin/systemctl --no-pager --no-ask-password is-active --quiet sync.service && /usr/bin/printf 1"
		if command != fixtureUnits && command != fixtureDocker && command != start && command != fixtureWriteCommand && command != fixturePSQL && command != `/bin/bash -o pipefail -c '/usr/bin/uname '\''-s'\'' | /usr/bin/wc '\''-l'\'''` {
			return false
		}
		if req.Reply(true, nil) != nil {
			return true
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		args := []string{"--context", "desktop-linux", "exec", "-i", "-u", "postgres", container}
		if command == fixtureUnits {
			// This appliance has a real test worker but no systemd PID 1.
			fmt.Println("catalog.units")
			rows := "sync.service loaded failed failed private description\nworker-" + container[len(container)-8:] + ".service loaded active running private description\n"
			if _, err := ch.Write([]byte(rows)); err == nil {
				ch.SendRequest("exit-status", false, ssh.Marshal(struct{ Code uint32 }{0}))
			}
			return true
		}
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
		if command == fixtureDocker {
			fmt.Println("catalog.docker")
			args = []string{"--context", "desktop-linux", "ps", "-a", "--no-trunc", "--filter", "name=^/" + container + "$", "--format", fixtureFormat}
		} else if command == fixtureWriteCommand {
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
			role := "reader"
			if err == nil && string(data) == fixtureCatalog {
				input = fixtureCatalog
				role = "editor"
				fmt.Println("catalog.postgres")
			} else if err != nil || string(data) != fixtureSQL {
				fmt.Println("invalid.sql")
				return true
			}
			args = append(args, "psql", "-X", "-w", "-qAt", "-v", "ON_ERROR_STOP=1", "-U", role, "-d", "postgres")
			if role == "reader" {
				fmt.Println("sql.read")
			}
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
