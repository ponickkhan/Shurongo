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
	recovery := len(os.Args) == 3 && os.Args[2] == "--recovery"
	if (!recovery && len(os.Args) != 2) || run(os.Args[1], recovery) != nil {
		os.Exit(1)
	}
}

func run(folder string, recovery bool) error {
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
			data, err := read(arg.Command)
			if err != nil || len(data) > 4096 || !json.Valid(data) {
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
