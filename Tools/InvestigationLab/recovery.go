package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"sync"
	"time"
)

// The lab worker is this same executable in a child process. Its only workload
// is a bounded synthetic sync probe. Closing the parent pipe stops the child.
func workerMain() int {
	input := bufio.NewScanner(os.Stdin)
	for n := 1; input.Scan(); n++ {
		if input.Text() != "sync-probe" {
			return 1
		}
		fmt.Printf("processed %d\n", n)
	}
	return 0
}

type recoveryLab struct {
	sync.Mutex
	cmd             *exec.Cmd
	writer          io.WriteCloser
	reader          *bufio.Reader
	key             string
	checked, closed bool
	count           int
}

var operationKey = regexp.MustCompile("^[a-f0-9]{64}$")
var errRecovery = errors.New("recovery unavailable")

func failedWorker() error {
	child := exec.Command(os.Args[0], "--sync-worker")
	child.Stdin = strings.NewReader("fail\n")
	err := child.Run()
	if err == nil || child.ProcessState == nil || child.ProcessState.ExitCode() != 1 {
		return errRecovery
	}
	return nil
}

func (r *recoveryLab) close() {
	r.Lock()
	defer r.Unlock()
	r.closed = true
	if r.cmd != nil {
		r.writer.Close()
		_ = r.cmd.Process.Kill()
		_ = r.cmd.Wait()
	}
}

func (r *recoveryLab) execute(command string) ([]byte, error) {
	r.Lock()
	defer r.Unlock()
	if r.closed {
		return nil, errRecovery
	}
	switch {
	case command == "worker.preflight" && !r.checked && r.key == "":
		r.checked = true
		return []byte(`[{"worker":"offline","starts":"0"}]`), nil
	case strings.HasPrefix(command, "worker.restart ") && r.checked && r.key == "":
		key := strings.TrimPrefix(command, "worker.restart ")
		if !operationKey.MatchString(key) {
			return nil, errRecovery
		}
		r.key = key // consume the only start, even if its outcome becomes unknown
		cmd := exec.Command(os.Args[0], "--sync-worker")
		in, err := cmd.StdinPipe()
		if err != nil {
			return nil, err
		}
		out, err := cmd.StdoutPipe()
		if err != nil {
			in.Close()
			return nil, err
		}
		if err = cmd.Start(); err != nil {
			in.Close()
			out.Close()
			return nil, err
		}
		r.cmd, r.writer, r.reader = cmd, in, bufio.NewReader(out)
		fmt.Println("worker.started")
		return []byte(`[{"dispatch":"accepted"}]`), nil
	case command == "worker.verify" && r.cmd != nil:
		// Two separate work requests must be acknowledged by the running
		// replacement. A successful start alone never proves recovery.
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		defer cancel()
		stop := context.AfterFunc(ctx, func() { _ = r.cmd.Process.Kill() })
		defer stop()
		for i := 0; i < 2; i++ {
			if _, err := io.WriteString(r.writer, "sync-probe\n"); err != nil {
				return nil, err
			}
			line, err := r.reader.ReadString('\n')
			r.count++
			if err != nil || ctx.Err() != nil || line != fmt.Sprintf("processed %d\n", r.count) {
				return nil, errRecovery
			}
		}
		return json.Marshal([]map[string]string{{"worker": "online", "starts": "1", "key": r.key, "probes": "2"}})
	}
	return nil, errRecovery
}
