"""Private Shurongo pilot counter. No public report route, request logs or external dependencies."""
import argparse
import contextlib
import datetime
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import time
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer

FIELDS = ('connected', 'triedAgents', 'agentResult', 'day7', 'day30', 'week7', 'week30')
AGE = {'day7': 7, 'day30': 30, 'week7': 7, 'week30': 30}
MAX_LENGTH = 1024


def today():
    return int(time.time() // 86400)


def validate(raw, now):
    if not 0 < len(raw) <= MAX_LENGTH:
        raise ValueError
    pairs = json.loads(raw, object_pairs_hook=lambda entries: entries)
    if not isinstance(pairs, list) or not all(isinstance(x, tuple) for x in pairs):
        raise ValueError
    row = dict(pairs)
    if len(pairs) != len(row) or set(row) != {'version', 'joined', 'receipt', *FIELDS}:
        raise ValueError
    if type(row['version']) is not int or row['version'] != 1 or type(row['joined']) is not int:
        raise ValueError
    if type(row['receipt']) is not str or not 0 <= row['joined'] <= now:
        raise ValueError
    receipt = uuid.UUID(row['receipt'])
    if receipt.version != 4 or str(receipt).upper() != row['receipt']:
        raise ValueError
    for key in FIELDS:
        if type(row[key]) is not bool or (row[key] and now - row['joined'] < AGE.get(key, 0)):
            raise ValueError
    for child, parent in [('agentResult', 'triedAgents'), ('day7', 'week7'), ('day30', 'week30')]:
        if row[child] and not row[parent]:
            raise ValueError
    return (hashlib.sha256(receipt.bytes).digest(), row['joined'], *(int(row[f]) for f in FIELDS))


def setup(db):
    db.execute('CREATE TABLE IF NOT EXISTS participants (receipt BLOB PRIMARY KEY, joined INTEGER, ' +
               ', '.join(f+' INTEGER NOT NULL' for f in FIELDS) + ')')


def accept(db, raw, now):
    values = validate(raw, now)
    # A stale export or retry can never undo a more recent milestone.
    with db:
        result = db.execute('INSERT INTO participants VALUES (' + ','.join('?' for _ in values) +
                            ') ON CONFLICT(receipt) DO UPDATE SET ' +
                            ','.join(f'{f}=max({f},excluded.{f})' for f in FIELDS) +
                            ' WHERE joined=excluded.joined', values)
        if result.rowcount != 1:
            raise ValueError


def metrics(db, now):
    def count(where):
        return db.execute('SELECT count(*) FROM participants WHERE '+where).fetchone()[0]
    total = count('1')
    yield 'Opted in', total, total
    for title, field in [('Connected via SSH', 'connected'), ('Tried Agents', 'triedAgents'),
                         ('Completed a tool request', 'agentResult'), ('Connected and tried Agents', 'connected AND triedAgents')]:
        yield title, count(field), total
    for key, label, end in [('day7', 'Day 7', 7), ('week7', 'Days 7–13', 13),
                            ('day30', 'Day 30', 30), ('week30', 'Days 30–36', 36)]:
        eligible = f'joined < {int(now)-end}'
        yield label, count(eligible+' AND '+key), count(eligible)


class Receiver(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def setup(self):
        super().setup()
        self.connection.settimeout(5)

    def do_POST(self):
        if self.path != '/v1/usage':
            return self.send_error(404)
        if self.headers.get_content_type() != 'application/json':
            return self.send_error(415)
        try:
            size = int(self.headers.get('Content-Length', '0'))
            if not 0 < size <= MAX_LENGTH or self.headers.get('Transfer-Encoding'):
                return self.send_error(413)
            raw = self.rfile.read(size)
            if len(raw) != size:
                raise ValueError
            accept(self.server.db, raw, today())
        except (ValueError, TypeError, RecursionError):
            return self.send_error(400)
        except sqlite3.Error:
            return self.send_error(503)
        self.send_response(204)
        self.end_headers()


def demo(db, now):
    for i in range(50):
        age = 40 if i < 20 else 15 if i < 35 else 3
        report = dict(version=1, receipt=str(uuid.uuid4()).upper(), joined=now-age,
                      connected=i%10 < 7, triedAgents=i%10 < 5, agentResult=i%10 < 4,
                      day7=i<35 and i%10<3, week7=i<35 and i%10<5,
                      day30=i<20 and i%10<2, week30=i<20 and i%10<3)
        accept(db,json.dumps(report).encode(),now)


def dashboard(rows, simulated, now):
    date = datetime.date(1970,1,1) + datetime.timedelta(days=now)
    label = 'Sample data · 50 simulated participants' if simulated else 'Opted-in reports'
    cards = []
    for i,(name,n,base) in enumerate(rows):
        percent = round(n*100/base,1) if base else 0
        ratio = f'{percent:g}%' if base else 'Pending'
        detail = f'{n} of {base} eligible' if i >= 5 else f'{n} of {base} reports'
        cards.append(f'<div><span>{name}</span><b>{detail}</b><strong>{ratio}</strong></div>'
                     f'<meter min="0" max="100" value="{percent}" aria-label="{name}"></meter>')
    return f"""<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Shurongo usage · {date}</title>
<style>
:root{{color-scheme:light dark;font:16px/1.5 -apple-system,system-ui,sans-serif}}
body{{max-width:760px;margin:auto;padding:5vw;color:light-dark(#172333,#edf2fa);background:light-dark(#f5f7fa,#10141c)}}
h1{{letter-spacing:-.045em;font-size:36px;margin:.2em 0}}h2{{margin-top:32px;font-size:20px}}
small,strong{{color:light-dark(#175aaa,#9bcaff);font-weight:550}}div{{display:flex;align-items:center;gap:12px;flex-wrap:wrap}}
span{{margin-right:auto;font-weight:550}}b,p{{font-weight:400;color:light-dark(#45576d,#becbdb)}}strong{{min-width:68px;text-align:right}}
meter{{width:100%;height:12px;margin:4px 0 15px}}meter::-webkit-meter-optimum-value{{background:#337cda}}
@media(max-width:520px){{span{{width:100%}}b{{margin-right:auto}}}}
</style><main><small>Shurongo · {label} · {date} UTC</small><h1>Activation and return visits</h1>
<p>Each opt-in counts once. Someone who joins again or uses two Macs can count twice.</p>
<h2>First actions</h2>{''.join(cards[:5])}
<h2>Returned to the app</h2><p>Only participants whose full observation period has ended count toward each rate.</p>
{''.join(cards[5:])}<p>Day 0 is the UTC date of opt-in. A return is a foreground visit. Unsent or missing follow-ups can understate retention.</p></main></html>"""


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['serve','import','report','demo'])
    parser.add_argument('files', nargs='*', type=Path)
    parser.add_argument('--db', type=Path, default=Path('build/usage.sqlite'))
    parser.add_argument('--html', type=Path)
    parser.add_argument('--port', type=int, default=8765)
    args = parser.parse_args()
    simulated = args.action == 'demo'
    if not simulated:
        args.db.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with contextlib.closing(sqlite3.connect(':memory:' if simulated else args.db)) as db:
        setup(db)
        now = today()
        if simulated:
            demo(db,now)
        elif args.action == 'serve':
            with HTTPServer(('127.0.0.1',args.port),Receiver) as server:
                server.db = db
                print(f'Listening on 127.0.0.1:{args.port}',flush=True)
                server.serve_forever()
        elif args.action == 'import':
            if not args.files:
                parser.error('Choose one or more report files.')
            for i,path in enumerate(args.files,1):
                try:
                    with path.open('rb') as f:
                        accept(db,f.read(MAX_LENGTH+1),now)
                except (ValueError,TypeError,OSError,RecursionError):
                    parser.error(f'Invalid report number {i}. Earlier imports are safe to repeat.')
        rows = list(metrics(db,now))
        for title,n,base in rows:
            print(f'{title:32} {n:5} / {base:<5}',f'{100*n/base:.1f}%' if base else 'pending')
        if args.html:
            if args.html.suffix.lower() != '.html' or args.html.resolve() == args.db.resolve():
                parser.error('Choose a separate .html output file.')
            args.html.write_text(dashboard(rows,simulated,now),encoding='utf-8')


if __name__ == '__main__':
    main()
