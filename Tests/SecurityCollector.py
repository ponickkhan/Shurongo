"""Exercise the fixed shell collector against private synthetic files, without SSH."""
from pathlib import Path
import subprocess
import tempfile

source = Path("Sources/SecuritySnapshot.swift").read_text()
probe = source.split('static let command = #"""', 1)[1].split('"""#', 1)[0]
# Supply the Linux commands that differ on macOS. Never consult the host journal.
assert "cd / ||" in probe and "PATH=/usr/bin:/bin" in probe
probe = (probe.replace("cd / ||", 'cd "$HOME" ||')
         .replace("PATH=/usr/bin:/bin", 'PATH="$HOME/bin:/usr/bin:/bin"')
         .replace("/etc/", "./etc/"))

with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    for folder in ["bin", ".ssh", "etc"]:
        (root / folder).mkdir()

    def stub(name, command):
        script = root / "bin" / name
        script.write_text("#!/bin/sh\n" + command + "\n")
        script.chmod(0o700)

    stub("uname", "echo Linux")
    stub("id", "echo 1000")
    stub("stat", 'case "$2" in %a) cat mode ;; %s) wc -c < "$3" ;; esac')
    stub("sha256sum", "shasum -a 256")
    stub("journalctl", 'cat journal 2>/dev/null')

    def sample():
        raw = subprocess.check_output(["/bin/sh", "-c", probe], cwd=directory,
                                      env={"HOME": directory}, text=True)
        fields = raw.strip().split()
        assert fields[0] == "S1" and len(fields) == 8
        assert all(secret not in raw for secret in ["fixture-user", "192.0.2.", "sample-key"])
        return fields[1:]

    accounts = root / "etc/passwd"
    accounts.write_text("root:x:0:0::/:/bin/sh\n")
    (root / "etc/shadow").touch()
    (root / "mode").write_text("640")
    original = sample()
    assert original[:5] == ["-", "-", "-", "0", "640"] and original[-1] == "absent"
    journal = root / "journal"
    journal.write_text("")
    assert sample()[:3] == ["-", "-", "-"]
    journal.write_text("Accepted publickey for fixture-user from 192.0.2.8\n")
    assert sample()[:3] == ["0", "0", "0"]
    journal.write_text("Failed password for fixture-user from 192.0.2.8\n" * 5 +
                       "Accepted publickey for root from 192.0.2.9\n")
    accounts.write_text(accounts.read_text() + "fixture-user:x:0:0::/:/bin/sh\n")
    (root / ".ssh/authorized_keys").write_text("sample-key")
    (root / "mode").write_text("644")
    changed = sample()
    assert changed[:5] == ["5", "1", "0", "1", "644"]
    assert changed[5] != original[5] and all(len(value) == 64 for value in changed[5:])
    stub("id", "echo 0")
    assert sample()[:3] == ["5", "-", "0"]
    journal.write_text("sample\n" * 501)
    assert sample()[:3] == ["0", "-", "1"]
    stub("journalctl", "cat journal; exit 1")
    assert sample()[:3] == ["-", "-", "-"]
print("PASS security collector counts, fingerprints, privacy, empty, denied and truncated journal")
