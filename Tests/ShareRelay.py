"""Exercise the bundled helper against a loopback-only relay with disposable data."""
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time

helper = Path('build/Shurongo.app/Contents/Helpers/croc').resolve(strict=True)
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    dest = root / 'incoming'
    dest.mkdir()
    env = dict(PATH='/usr/bin:/bin', HOME=tmp, LANG='en_US.UTF-8')
    ports = []
    for _ in range(2):
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', 0))
            ports.append(str(sock.getsockname()[1]))
    relay = '127.0.0.1:' + ports[0]
    children = []

    def start(where, args, settings):
        child = subprocess.Popen([helper, *args], cwd=where, env=settings, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        children.append(child)
        return child

    try:
        server = start(root, ['relay', '--host', '127.0.0.1', '--ports', ','.join(ports)], env)
        time.sleep(1)
        assert server.poll() is None, 'Loopback relay failed to start'
        opts = ['--relay', relay, '--relay6=', '--disable-clipboard', '--ignore-stdin', '--yes']
        pairs = []
        for i in range(2):
            session = dict(env, CROC_SECRET=str(4321+i)+'-'+secrets.token_hex(12))
            source = root / f"file {i}.bin"
            source.write_bytes(os.urandom(131072))
            target = dest / str(i)
            target.mkdir()
            sender = start(root, opts + ['send', '--no-local', '--transfers=1', '--', './'+source.name], session)
            pairs.append((session, source, target, sender))
        time.sleep(1)
        receivers = [start(target, opts + ['--rename'], session) for session, _, target, _ in pairs]
        for receiver, (_, source, target, sender) in zip(receivers, pairs):
            assert receiver.wait(timeout=30) == 0, 'Receive failed'
            assert sender.wait(timeout=10) == 0, 'Send failed'
            assert (target / source.name).read_bytes() == source.read_bytes()
        print('PASS two concurrent transfers on the bundled loopback relay')
    finally:
        for child in reversed(children):
            if child.poll() is None:
                child.kill()
            child.wait()
