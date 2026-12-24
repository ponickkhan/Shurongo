"""Compare Studio startup with and without the bundled system completion index.
Run from the repository root. Timings end at the pseudo-terminal, before drawing.
"""
import os, pty, select, shutil, signal, statistics, subprocess, tempfile, time
from pathlib import Path

def trial(profile):
    start = time.monotonic()
    pid, fd = pty.fork()
    if not pid:
        os.chdir(profile)
        os.execve("/bin/zsh", ["zsh", "-i"], dict(HOME=str(profile), ZDOTDIR=str(profile),
            PATH="/bin:/usr/bin", TERM="xterm-256color", LANG="en_US.UTF-8"))
    def run(command, expected):
        os.write(fd, command + b"\r")
        output = b""
        while expected not in output:
            if not select.select([fd], [], [], 3)[0] or len(output)>65536:
                raise RuntimeError("missing expected output",output[-240:])
            output += os.read(fd,4096)
        return time.monotonic()
    try:
        ready = run(b"print -r -- START''READY", b"STARTREADY\r\n")
        completed = run(b"print -r -- completion-ex\t", b"completion-example.txt")
        return (ready-start)*1000, (completed-ready)*1000
    finally:
        os.close(fd)
        try: os.kill(pid, signal.SIGKILL)
        except ProcessLookupError: pass
        os.waitpid(pid,0)

with tempfile.TemporaryDirectory() as tmp:
    results = {}
    for name in ("system-scan", "bundled-index"):
        path = Path(tmp, name)
        shutil.copytree("Terminal/Studio",path)
        (path/"completion-example.txt").touch()
        if name == "bundled-index":
            subprocess.run(["bash","scripts/studio-index.sh",str(path)],check=True)
        results[path]=[]
    for _ in range(20):
        for path in results: results[path].append(trial(path))
    for path,values in results.items():
        for metric,series in zip(("first output","first Tab"),zip(*values)):
            print(f"{path.name} {metric} n={len(series)} median={statistics.median(series):.1f}ms p95={sorted(series)[18]:.1f}ms")
