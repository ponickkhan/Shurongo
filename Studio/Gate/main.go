// Local host adapter for Olonghon embedded revision 22187b9.
// The host owns the exact target. No access to unrelated Docker metadata.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"slices"
	"studio/embedded"
	"time"
)

type inspection struct {
	ID, Image string
	State     struct {
		Status    string
		ExitCode  int
		Running   bool
		StartedAt string
	}
	Config struct {
		User   string
		Labels map[string]string
	}
	Mounts     []any
	HostConfig struct {
		NetworkMode                         string
		ReadonlyRootfs, Privileged          bool
		Binds, CapAdd, CapDrop, SecurityOpt []string
		Devices                             []any
		Tmpfs                               map[string]string
		Memory, PidsLimit, NanoCpus         int64
		PortBindings                        map[string]any
	}
}

var hexID = regexp.MustCompile("^[0-9a-f]{64}$")

func (d inspection) safe(id, image, run string) bool {
	h := d.HostConfig
	return d.ID == id && d.Image == "sha256:"+image && d.Config.Labels["shurongo.studio.run"] == run &&
		d.Config.User == "65534:65534" && h.NetworkMode == "none" && h.ReadonlyRootfs && !h.Privileged && len(h.Binds)+len(h.Devices)+len(h.CapAdd)+len(h.PortBindings)+len(d.Mounts) == 0 &&
		slices.Contains(h.CapDrop, "ALL") && (slices.Contains(h.SecurityOpt, "no-new-privileges") || slices.Contains(h.SecurityOpt, "no-new-privileges=true")) &&
		h.Memory == 268435456 && h.PidsLimit == 48 && h.NanoCpus == 1000000000 &&
		len(h.Tmpfs) == 1 && h.Tmpfs["/work"] == "rw,noexec,nosuid,nodev,size=32m,mode=1777"
}
func main() {
	if len(os.Args) == 2 && os.Args[1] == "mcp" {
		serveMCP()
		return
	}
	if len(os.Args) != 6 {
		os.Exit(2)
	}
	id, image, run, action, requested := os.Args[1], os.Args[2], os.Args[3], os.Args[4], os.Args[5]
	if !hexID.MatchString(id) || !hexID.MatchString(image) || !hexID.MatchString(run) || !slices.Contains([]string{"prepare", "complete", "ready"}, action) {
		os.Exit(2)
	}
	who := embedded.Identity{Actor: "local", App: "studio", Client: "runner", Account: "mac", Project: "parcel", Session: run}
	target := embedded.Target{Project: "parcel", Kind: "docker", ID: id, Revision: image, Capability: action}
	adapter := embedded.Adapter{
		Read: func(ctx context.Context, _ embedded.Identity, t embedded.Target) ([]embedded.Row, error) {
			cmd := exec.CommandContext(ctx, "/usr/local/bin/docker", "--host", "unix:///var/run/docker.sock", "inspect", "--type", "container", t.ID)
			raw, err := cmd.Output()
			var rows []inspection
			if err != nil || json.Unmarshal(raw, &rows) != nil || len(rows) != 1 || !rows[0].safe(id, image, run) {
				return nil, errors.New("untrusted runner")
			}
			st := rows[0].State
			if (action == "prepare" && st.Status != "created") || (action == "complete" && st.Status != "exited") || (action == "ready" && (!st.Running || st.Status != "running")) {
				return nil, errors.New("unexpected state")
			}
			return []embedded.Row{{"state": st.Status, "exit": fmt.Sprint(st.ExitCode), "started": st.StartedAt}}, nil
		},
		Validate: func(_ embedded.Target, r embedded.Row) bool {
			return len(r) == 3 && r["state"] != "" && len(r["started"]) < 64 && len(r["exit"]) < 6
		},
	}
	policy := embedded.Policy{Version: 1, Rules: []embedded.Rule{{Target: target, Classification: "diagnostic", Fields: []string{"state", "exit", "started"}, Rows: 1, Bytes: 512, TimeoutMS: 8000}}}
	runtime, err := embedded.New(policy, map[string]embedded.Adapter{action: adapter}, embedded.Options{})
	if err != nil {
		os.Exit(2)
	}
	defer runtime.Close()
	// One operation per host-approved local run phase. Never grant the caller's alternative.
	key, ask, decision := runtime.Request(who, []embedded.Target{target}, embedded.Limits{TTL: 15 * time.Second, Requests: 1, Bytes: 512})
	if !ask || decision.Outcome != "REQUIRE_APPROVAL" {
		os.Exit(3)
	}
	grant, decision := runtime.Approve(key)
	if decision.Outcome != "ALLOW" {
		os.Exit(3)
	}
	target.ID = requested
	result := runtime.Execute(context.Background(), who, grant.ID, target)
	runtime.Revoke(grant.ID)
	if result.Decision.Outcome != "ALLOW" || len(result.Rows) != 1 {
		fmt.Fprintln(os.Stderr, "Olonghon denied", result.Decision.Reason)
		os.Exit(4)
	}
	json.NewEncoder(os.Stdout).Encode(result.Rows[0])
}
