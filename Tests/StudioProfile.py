"""Exercise Studio's real editor in an isolated zsh. No personal history or server."""
import fcntl
import os
import pty
import select
import struct
import sys
import tempfile
import termios
import time
from pathlib import Path

profile = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as directory:
    home = Path(directory)
    (home / "artisan").write_text("<?php touch('unexpected');")
    (home / "package.json").write_text('{"scripts":{"test:unit":"touch unexpected","bad;name":"touch unexpected"}}')
    (home / ".zshrc").write_text("touch unexpected")
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(home)
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 32, 120, 0, 0))
        os.execve("/bin/zsh", ["zsh", "-i"], dict(HOME=directory, PATH="/usr/bin:/bin",
                  ZDOTDIR=str(profile), TERM="xterm-256color", LANG="en_US.UTF-8"))

    def send(keys, marker):
        os.write(fd, keys.encode())
        result = bytearray()
        deadline = time.monotonic() + 6
        while marker not in result:
            if time.monotonic() >= deadline or len(result) > 262144:
                raise AssertionError((keys, result[-240:]))
            if select.select([fd], [], [], .1)[0]:
                result.extend(os.read(fd, 4096))
        return result

    def draft(keys, expected):
        # Inspect ZLE's actual buffer, without submitting the completion.
        send(keys + "\x1d", b"STUDIO_BUFFER")
        assert (home / "draft").read_text().strip() == expected, keys

    try:
        prompt = b"\x1b]133;B\x07"
        send("", prompt)
        send("probe() { print -r -- \"$BUFFER\" > draft; BUFFER=''; zle -M STUDIO_BUFFER; }; "
             "zle -N probe; bindkey '^]' probe\r", prompt)
        draft("git statu\t", "git status")
        draft("npm run tes\t", "npm run test:unit")
        draft("docker compose lo\t", "docker compose logs")
        draft("kubectl get pod\t", "kubectl get pods")
        draft("php artisan route\t", "php artisan route:list")
        assert not (home / "unexpected").exists()
        (home / "package.json").rename(home / "other")
        (home / "package.json").symlink_to(home / "other")
        draft("npm run tes\t", "npm run tes")
        send("print -r -- project-worker\r", prompt)
        send("print -r -- project-water\r", prompt)
        send(" print -r -- project-winter\r", prompt)
        draft("PR wkr\x18\x12", "print -r -- project-worker")
        draft("prw\x18\x12\t\r", "print -r -- project-worker")
        draft("prw\x18\x12\x07", "prw")
        draft("no-matches\x18\x12", "no-matches")
        assert b"exit 1" in send("false\r", prompt)
        assert not (home / ".zsh_history").exists()
        print("PASS Studio tool completions, literal fuzzy history, cancel, exclusions and exit status")
    finally:
        os.close(fd)
        os.waitpid(pid, 0)
