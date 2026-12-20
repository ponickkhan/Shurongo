"""Run the production awk sampler against two synthetic Linux snapshots."""
from pathlib import Path
import subprocess
import tempfile

source = Path("Sources/ServerMetrics.swift").read_text()
command = source.split('static let command = #"""', 1)[1].split('"""#', 1)[0]
sampler = command.split(' -v disk="$space" \'', 1)[1].split("' /proc/[0-9]*/stat", 1)[0]
# Redirect every read into the fixture directory. Advance the clock and
# process table together between samples, without sleeping or running SSH.
sampler = sampler.replace('"/proc/', '"./')
sampler = sampler.replace('system("sleep 1")', 'system("cp next/* .")')
with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    later = root / 'next'
    later.mkdir()
    (root / 'net').mkdir()
    (root / 'net/dev').write_text('')
    (root / 'meminfo').write_text('MemTotal: 8192 kB\nMemAvailable: 4096 kB\n')
    for n in (1, 5, 6, 8, 12, 14, 50):
        for direction in (-1, 1):
            names = [f'pid-{pid}' for pid in range(1, n + 1)]
            for tick, directory in enumerate((root, later)):
                (directory / 'uptime').write_text(f'{tick + 1}.00 0\n')
                (directory / 'stat').write_text(f'cpu {tick * 2000} 0 0 0 0 0 0 0\n')
                for pid, name in enumerate(names, 1):
                    # Fields 14, 22 and 24 are CPU ticks, start time and RSS.
                    fields = [str(pid), '(app)', 'S'] + ['0'] * 21
                    fields[13] = str(tick * pid)
                    fields[21] = '1'
                    fields[23] = str(100 + direction * pid)
                    (directory / name).write_text(' '.join(fields) + '\n')
            output = subprocess.check_output(
                ['/usr/bin/awk', '-v', 'hz=100', '-v', 'pg=4096', '-v', 'disk=100 40 60', sampler, *names],
                cwd=root, text=True, timeout=5)
            header, *rows = output.splitlines()
            assert header.startswith('V1 100.00 ')
            ids = {int(row.split()[0]) for row in rows}
            assert len(ids) == len(rows) == min(12, n)
            assert set(range(max(1, n - 5), n + 1)) <= ids
            if direction == -1:
                assert set(range(1, min(7, n + 1))) <= ids
print('PASS independent CPU and resident memory leaders, overlapping lists and 12-row limit')
