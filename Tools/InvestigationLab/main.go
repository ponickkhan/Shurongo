// Disposable loopback SSH appliance. No shell, arbitrary exec, forwarding,
// production account, agent access or persistent key. Stdin EOF ends it.
package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"golang.org/x/crypto/ssh"
)

func main() {
	if len(os.Args) == 2 && os.Args[1] == "--sync-worker" {
		os.Exit(workerMain())
	}
	resources := len(os.Args) == 3 && os.Args[2] == "--resources"
	recovery := len(os.Args) == 3 && os.Args[2] == "--recovery"
	if (!resources && !recovery && len(os.Args) != 2) || run(os.Args[1], recovery, resources) != nil {
		os.Exit(1)
	}
}

func run(folder string, recovery, resources bool) error {
	dir, err := os.Lstat(folder)
	if err != nil || !dir.IsDir() || dir.Mode().Perm() != 0700 {
		return errors.New("invalid directory")
	}
	// Clean only files this appliance creates, including when the parent disappears.
	// The parent may be killed before it can remove its empty working directory.
	for _, name := range []string{"identity", "known_hosts", "sync.json", "jobs.db"} {
		if _, err := os.Lstat(filepath.Join(folder, name)); !os.IsNotExist(err) {
			return errors.New("dirty directory")
		}
	}
	defer os.Remove(folder)
	for _, name := range []string{"identity", "known_hosts", "sync.json", "jobs.db"} {
		defer os.Remove(filepath.Join(folder, name))
	}
	server, err := keys(folder)
	if err != nil {
		return err
	}
	addr, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return err
	}
	defer addr.Close()
	port := addr.Addr().(*net.TCPAddr).Port
	if err = os.WriteFile(filepath.Join(folder, "known_hosts"), append([]byte(fmt.Sprintf("[127.0.0.1]:%d ", port)), ssh.MarshalAuthorizedKey(server.host.PublicKey())...), 0600); err != nil {
		return err
	}
	script := filepath.Join(filepath.Dir(os.Args[0]), "..", "Resources", "diagnostics.py")
	db := filepath.Join(folder, "jobs.db")
	if _, err = database(script, db, "seed"); err != nil {
		return err
	}
	// Exercise an actual process exit. The seeded failed job and event are synthetic.
	if failedWorker() != nil {
		return errors.New("expected stopped worker")
	}
	log := filepath.Join(folder, "sync.json")
	if err = os.WriteFile(log, []byte(`[{"job":"J42","error":"worker heartbeat lost","evidence":"L9","operator":"private-customer-701","debug":"token=fixture-secret"}]`), 0600); err != nil {
		return err
	}
	lab := new(recoveryLab)
	defer lab.close()
	read := func(command string) ([]byte, error) {
		if resources {
			const ctl = "/usr/bin/systemctl --no-pager --no-ask-password"
			switch command {
			case "/usr/bin/cut -d. -f1 /proc/uptime":
				fmt.Println("read.uptime")
				return []byte("731"), nil
			case `/usr/bin/env PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=2500' /usr/bin/psql -X -w -A -t -h /var/run/postgresql -d postgres -c "SELECT count(*) FROM pg_catalog.pg_stat_activity WHERE state = 'active' AND pid <> pg_catalog.pg_backend_pid()"`:
				fmt.Println("read.database")
				return []byte("3"), nil
			case ctl + " show -p ActiveState --value sync.service":
				lab.Lock()
				defer lab.Unlock()
				fmt.Println("read.status")
				if lab.cmd != nil {
					return []byte("active"), nil
				}
				return []byte("failed"), nil
			case ctl + " is-failed --quiet sync.service && " + ctl + " start sync.service && " + ctl + " is-active --quiet sync.service && /usr/bin/printf 1":
				fmt.Println("attempt.restart")
				if _, err := lab.execute("worker.preflight"); err != nil {
					return nil, err
				}
				if _, err := lab.execute("worker.restart " + strings.Repeat("a", 64)); err != nil {
					return nil, err
				}
				if _, err := lab.execute("worker.verify"); err != nil {
					return nil, err
				}
				fmt.Println("verified.restart")
				return []byte("1"), nil
			}
			fmt.Println("unexpected.command")
			return nil, errors.New("denied")
		}
		if recovery {
			return lab.execute(command)
		}
		switch command {
		case "server.health":
			return []byte(`[{"app":"healthy","worker":"offline","evidence":"H7"}]`), nil
		case "logs.search":
			return os.ReadFile(log)
		case "jobs.history":
			return database(script, db, "read")
		}
		return nil, errors.New("denied")
	}
	fmt.Println(port)
	go func() { io.Copy(io.Discard, os.Stdin); addr.Close() }()
	timer := time.AfterFunc(6*time.Minute, func() { addr.Close() })
	defer timer.Stop()
	for {
		c, err := addr.Accept()
		if errors.Is(err, net.ErrClosed) {
			return nil
		}
		if err != nil {
			return err
		}
		go serve(c, server.config, read)
	}
}

func database(script, path, mode string) ([]byte, error) {
	ctx, stop := context.WithTimeout(context.Background(), time.Second)
	defer stop()
	cmd := exec.CommandContext(ctx, "/usr/bin/python3", "-I", script, path, mode)
	cmd.Env = []string{"PATH=/usr/bin:/bin"}
	return cmd.Output()
}

type appliance struct {
	config *ssh.ServerConfig
	host   ssh.Signer
}

func keys(folder string) (appliance, error) {
	var out appliance
	_, host, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return out, err
	}
	out.host, err = ssh.NewSignerFromKey(host)
	if err != nil {
		return out, err
	}
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return out, err
	}
	trusted, err := ssh.NewPublicKey(pub)
	if err != nil {
		return out, err
	}
	key, err := ssh.MarshalPrivateKey(priv, "lab")
	if err != nil {
		return out, err
	}
	if err = os.WriteFile(filepath.Join(folder, "identity"), pem.EncodeToMemory(key), 0600); err != nil {
		return out, err
	}
	out.config = &ssh.ServerConfig{MaxAuthTries: 2, PublicKeyCallback: func(m ssh.ConnMetadata, k ssh.PublicKey) (*ssh.Permissions, error) {
		if m.User() == "investigator" && bytes.Equal(trusted.Marshal(), k.Marshal()) {
			return &ssh.Permissions{}, nil
		}
		return nil, errors.New("denied")
	}}
	out.config.AddHostKey(out.host)
	return out, nil
}

var dynamicRequest func(ssh.Channel, *ssh.Request, string) bool

func serve(c net.Conn, config *ssh.ServerConfig, read func(string) ([]byte, error)) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(3 * time.Second))
	conn, channels, requests, err := ssh.NewServerConn(c, config)
	if err != nil {
		return
	}
	defer conn.Close()
	go ssh.DiscardRequests(requests)
	for ch := range channels {
		if ch.ChannelType() != "session" {
			ch.Reject(ssh.Prohibited, "denied")
			continue
		}
		s, reqs, err := ch.Accept()
		if err != nil {
			return
		}
		defer s.Close()
		for req := range reqs {
			var arg struct{ Command string }
			if req.Type != "exec" || ssh.Unmarshal(req.Payload, &arg) != nil {
				req.Reply(false, nil)
				continue
			}
			if dynamicRequest != nil && dynamicRequest(s, req, arg.Command) {
				return
			}
			data, err := read(arg.Command)
			if err != nil || len(data) > 4096 || (!json.Valid(data) && string(data) != "active" && string(data) != "failed") {
				req.Reply(false, nil)
				return
			}
			req.Reply(true, nil)
			if _, err = s.Write(data); err != nil {
				return
			}
			name, _, _ := strings.Cut(arg.Command, " ")
			fmt.Println(name) // Only successful, fixed capability names.
			s.SendRequest("exit-status", false, ssh.Marshal(struct{ Code uint32 }{0}))
			return
		}
	}
}
