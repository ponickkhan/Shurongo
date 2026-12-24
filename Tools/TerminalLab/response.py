"""Synthetic PTY -> terminal -> PTY round trips. Run only in a disposable terminal."""
import json, os, re, select, statistics, sys, termios, time, tty

def query(data):
    start = time.perf_counter_ns()
    os.write(1, data + b'\x1b[6n')
    buf = b''
    while not buf.endswith(b'R') and len(buf) < 40:
        if not select.select([0], [], [], 2)[0]:
            raise TimeoutError('cursor query timed out')
        buf += os.read(0, 32)
    elapsed = (time.perf_counter_ns() - start) / 1e6
    if not re.fullmatch(rb'\x1b\[\d+;\d+R', buf):
        raise RuntimeError('invalid cursor position')
    return elapsed

def run():
    line = b'\x1b[36m12:00:00\x1b[0m GET /checkout   \x1b[32m200\x1b[0m   12ms\r\n'
    results = {}
    for key, text, n in [('echo', b'a\r', 200), ('logs', line * 30, 120), ('burst', line * 1024, 32)]:
        for _ in range(10):
            query(text)
        times = sorted(query(text) for _ in range(n))
        results[key] = [round(statistics.median(times), 3), round(times[int(n * .95)-1], 3)]
    return results

if __name__ == '__main__':
    assert os.isatty(0) and os.isatty(1)
    saved = termios.tcgetattr(0)
    try:
        tty.setraw(0)
        result = run()
    finally:
        termios.tcsetattr(0, termios.TCSANOW, saved)
    with open(sys.argv[1], 'x') as output:
        json.dump(result, output)
