"""Shurongo's per-account Linux watch. No inbound listener or elevated privileges."""
import datetime
import fcntl
import http.client
import json
import errno
import ipaddress
import socket
import os
from pathlib import Path
import pwd
import re
import signal
import ssl
import stat
import subprocess
import sys
import tempfile
import time
import urllib.parse
import uuid

# The Mac embeds its fixed collectors here before installing the same program.
COLLECTORS = {}
METRICS = {"cpu": "CPU", "memory": "RAM", "disk": "Root disk", "network": "Network"}
LABELS = {"keys": "SSH key changes", "accounts": "Local account changes",
          "failedSSH": "Failed SSH sign-ins", "rootSSH": "Root SSH sign-ins",
          "privilegedAccount": "Additional administrator accounts (UID 0)",
          "passwordFile": "Password file permissions", **METRICS}
DELAY = (60, 120, 300, 900, 3600, 10800)
ENV = {"PATH": "/usr/bin:/bin", "LC_ALL": "C"}


class Problem(Exception):
    pass


def require(condition, reason="storage"):
    if not condition:
        raise Problem(reason)


def write(path, content):
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".next-")
    try:
        with os.fdopen(fd, "wb") as fp:
            fp.write(content)
            fp.flush()
            os.fsync(fp.fileno())
        os.replace(tmp, path)
        parent = os.open(path.parent, os.O_DIRECTORY)
        try:
            os.fsync(parent)
        finally:
            os.close(parent)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def read(path):
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid() and
            info.st_mode & 0o077 == 0 and info.st_nlink == 1 and info.st_size < 2**21)
    return path.read_bytes()


def collect(kind, home):
    try:
        return subprocess.run(["/bin/sh", "-c", COLLECTORS[kind]], timeout=10,
                              env=dict(ENV, HOME=str(home)), cwd="/", check=True,
                              stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              stdout=subprocess.PIPE).stdout.decode("ascii").splitlines()[0].split()
    except (OSError, subprocess.SubprocessError, UnicodeError, IndexError):
        return []


def security(fields, config):
    if len(fields) != 8 or fields[0] != "S1":
        return {"security": None}
    _, failed, root, capped, extra, mode, accounts, keys = fields
    result = {"security": False}
    for key, n, limit in (("failedSSH", failed, config["failures"]), ("rootSSH", root, 1),
                          ("privilegedAccount", extra, 1)):
        risk = int(n) >= limit if n.isdigit() else None
        if key != "privilegedAccount" and capped == "1" and not risk:
            risk = None
        result[key] = risk
    result["passwordFile"] = bool(int(mode, 8) & 0o027) if re.fullmatch("[0-7]{1,4}", mode) else None
    for key, value in (("accounts", accounts), ("keys", keys)):
        known = re.fullmatch("[0-9a-f]{64}", value) or (key == "keys" and value == "absent")
        result[key] = value != config["refs"][key] if known else None
    return result


def metrics(fields):
    try:
        if len(fields) == 9 and fields[0] == "V1":
            cpu, ram, used, disk, occupied, free, rx, tx = map(float, fields[1:])
            if 0 <= cpu <= 100 and 0 <= used <= ram and 0 <= occupied <= disk and min(rx, tx, free) >= 0:
                return dict(cpu=cpu, memory=100*used/ram, disk=100*occupied/disk, network=(rx+tx)/1048576)
    except (ValueError, ZeroDivisionError):
        pass
    return {}


def evaluate(state, checks, values, now):
    config = state["config"]
    active, missing, since = (state[k] for k in ("active", "missing", "since"))
    events = []
    if not 0 < now-state["last"] <= config["interval"]*1.5+3:
        since.clear()
    state["last"] = now
    for key, risk in checks.items():
        if risk is None:
            if key not in missing:
                missing.append(key)
                events.append(["coverage", LABELS.get(key, "Security check")+" unavailable"])
            continue
        if key in missing:
            missing.remove(key)
        if risk and key not in active:
            active.append(key)
            events.append([key, LABELS[key]])
        if not risk and key in active:
            active.remove(key)
    for key, limit in config["limits"].items():
        if key not in values:
            since.pop(key, None)
            if key not in missing:
                missing.append(key)
                events.append(["coverage", METRICS[key]+" unavailable"])
            continue
        if key in missing:
            missing.remove(key)
        if values[key] < limit:
            since.pop(key, None)
            if key in active:
                active.remove(key)
                events.append([key, METRICS[key]+" back below threshold"])
        elif now-since.setdefault(key, now) >= config["minutes"]*60 and key not in active:
            active.append(key)
            unit = " MiB/s" if key == "network" else "%"
            events.append([key, "{} at or above {}{} for {} min".format(METRICS[key],limit,unit,config["minutes"])])
    return events


class Deadline(Exception):
    pass


def web_address(endpoint):
    url = endpoint.get("url")
    expected = endpoint.get("expected")
    require(isinstance(url, str) and len(url) <= 2048 and re.fullmatch(r"[!-~]+", url)
            and not any(c in url for c in ("?", "#", "\\")), "web")
    try:
        parts = urllib.parse.urlsplit(url)
        require(parts.scheme in ("http", "https") and parts.hostname and
                re.fullmatch(r"[a-zA-Z0-9.:-]{1,253}", parts.hostname) and
                not parts.netloc.endswith(":") and parts.port != 0 and parts.username is None and
                not parts.path.startswith("//") and not re.search("%(?![0-9a-fA-F]{2})", parts.path), "web")
    except ValueError:
        raise Problem("web")
    require(type(expected) is int and (expected == 0 or 200 <= expected <= 299), "web")
    return parts


def remote_addresses(host, port):
    for family, kind, proto, _, addr in socket.getaddrinfo(host, port, type=socket.SOCK_STREAM):
        ip = ipaddress.ip_address(addr[0])
        ip = getattr(ip, "ipv4_mapped", None) or ip
        if ip.is_loopback or ip.is_unspecified or ip.is_multicast or ip.is_link_local:
            continue
        # A bind to an ephemeral local port detects aliases of the observer itself.
        with socket.socket(family, socket.SOCK_DGRAM) as local:
            try:
                local.bind((addr[0], 0))
                continue
            except OSError as error:
                if error.errno != errno.EADDRNOTAVAIL:
                    continue
        yield family, kind, proto, addr


def web_status(conn, parts, port):
    # Use the already checked socket. No second DNS lookup, redirect, automatic
    # authentication, cookies, proxy or response body is needed.
    client = http.client.HTTPConnection(parts.hostname, port, timeout=4)
    client.default_port = 443 if parts.scheme == "https" else 80
    try:
        client.sock = (ssl.create_default_context().wrap_socket(conn, server_hostname=parts.hostname)
                       if parts.scheme == "https" else conn)
        client.request("GET", parts.path or "/", headers={
            "User-Agent": "Shurongo-Availability/1", "Connection": "close", "Cache-Control": "no-cache"})
        with client.getresponse() as response:
            return response.status
    finally:
        client.close()


def reading(endpoint):
    """Return only success and a bounded outcome. Never retain headers or page content."""
    web = web_address(endpoint) if "url" in endpoint else None
    host = web.hostname if web else endpoint["host"]
    port = (web.port or (443 if web.scheme == "https" else 80)) if web else endpoint["port"]

    def expired(*_):
        raise Deadline()
    started = time.monotonic()
    previous = signal.signal(signal.SIGALRM, expired)
    remaining = signal.alarm(10)
    detail = "Address unavailable"
    try:
        for family, kind, proto, addr in remote_addresses(host, port):
            try:
                with socket.socket(family, kind, proto) as conn:
                    conn.settimeout(4 if web else 3)
                    conn.connect(addr)
                    if web:
                        status = web_status(conn, web, port)
                        expected = endpoint["expected"]
                        ok = status == expected if expected else 200 <= status < 300
                        return ok, "HTTP "+str(status)
                    data = b""
                    while len(data) < 1024:
                        chunk = conn.recv(1024-len(data))
                        if not chunk:
                            break
                        data += chunk
                        if any(line.startswith((b"SSH-2.0-", b"SSH-1.99-")) for line in data.split(b"\n")[:-1]):
                            return True, "SSH reachable"
                    detail = "No SSH greeting"
            except ssl.SSLCertVerificationError:
                return False, "Certificate verification failed"
            except ssl.SSLError:
                return False, "TLS connection failed"
            except (http.client.HTTPException, ValueError):
                return False, "Invalid HTTP response"
            except socket.timeout:
                detail = "Timed out"
            except ConnectionRefusedError:
                detail = "Connection refused"
            except OSError:
                detail = "Connection failed"
    except Deadline:
        return False, "Timed out"
    except socket.gaierror:
        return False, "DNS lookup failed"
    except (OSError, UnicodeError):
        return False, "Address unavailable"
    finally:
        signal.alarm(0)
        signal.signal(signal.SIGALRM, previous)
        if remaining:
            signal.alarm(max(1, remaining-int(time.monotonic()-started)))
    return False, detail


def probe(endpoint):
    return reading(endpoint)[0]


def sample_due(config, last, now):
    if not last or now < last:
        return True
    if "endpoint" in config:
        # Cron may start several seconds late under load. Count scheduled
        # minutes so that the next on-time tick doesn't skip a whole check.
        return now//60 - last//60 >= config["interval"]//60
    return now-last >= config["interval"]-3


def availability(state, reachable, now, detail=None):
    cfg = state["config"]
    limit = cfg["failures"]
    web = "url" in cfg["endpoint"]
    if web:
        state["result"] = detail
    if not 0 < now-state["last"] <= cfg["interval"]*1.5+3:
        state["misses"] = 0
    state["last"] = now
    if reachable:
        state["lastOK"] = now
        state["misses"] = 0
        if state.get("downSince"):
            minutes = max(1, (now-state["downSince"])//60)
            state["downSince"] = 0
            if web:
                return [["available", "Web check recovered · {} · {} min since first failure".format(detail, minutes)]]
            return [["available", "SSH reachable again after {} min".format(minutes)]]
    else:
        if not state.get("misses"):
            state["firstMiss"] = now
        state["misses"] = state.get("misses", 0)+1
        if state["misses"] >= limit and not state.get("downSince"):
            state["downSince"] = state["firstMiss"]
            if web:
                return [["unreachable", "Web check failed · {} · {} failed check{}".format(
                    detail, limit, "" if limit == 1 else "s")]]
            return [["unreachable", "SSH unreachable from observer after {} failed check{}".format(
                limit, "" if limit == 1 else "s")]]
    return []


def notify(route, item):
    kind = route["kind"]
    external = route["filters"] == ["unreachable", "available"]
    title = ("Shurongo Availability" if external else "Shurongo Security") + (" · "+route["label"] if route["label"] else "")
    text = "\n".join(pair[1] for pair in item["events"]) or "Test notification from the server."
    if external and item["events"]:
        stamp = datetime.datetime.fromtimestamp(item["created"], datetime.timezone.utc)
        text += " · "+stamp.strftime("%Y-%m-%d %H:%M UTC")
    headers = {"Content-Type": "application/json"}
    if kind == "Telegram":
        url = "https://api.telegram.org/bot"+route["token"]+"/sendMessage"
        body = dict(chat_id=route["recipient"], text=title+"\n"+text, link_preview_options={"is_disabled": True})
    else:
        url = route["endpoint"]
        if route["token"]:
            headers["Authorization"] = "Bearer "+route["token"]
        if kind == "ntfy":
            body = dict(topic=route["recipient"], title=title, message=text)
        else:
            headers["Idempotency-Key"] = item["id"]
            body = dict(title=title, message=text, time=datetime.datetime.fromtimestamp(
                item["created"], datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                type=("availability" if external else "security")+(".alert" if item["events"] else ".test"), alerts=[pair[0] for pair in item["events"]])
    parts = urllib.parse.urlsplit(url)
    require(parts.scheme == "https" and parts.hostname and not parts.username and not parts.password and not parts.fragment)
    client = http.client.HTTPSConnection(parts.hostname, parts.port, timeout=6, context=ssl.create_default_context())
    try:
        try:
            client.connect()
        except ssl.SSLError:
            return "review", 0
        except OSError:
            return "retry", 0
        client.request("POST", (parts.path or "/")+("?"+parts.query if parts.query else ""),
                       json.dumps(body).encode(), headers)
        reply = client.getresponse()
        if reply.status in (429, 503):
            delay = reply.getheader("Retry-After", "0")
            return ("retry", int(delay)) if re.fullmatch("[0-9]{1,5}", delay) else ("review", 0)
        if 200 <= reply.status < 300:
            if kind == "Webhook":
                return "sent", 0
            result = json.loads(reply.read(65537))
            if kind == "Telegram" and result.get("ok") is True and isinstance(result["result"]["message_id"], int):
                return "sent", 0
            if kind == "ntfy" and result.get("id") and result.get("topic") == route["recipient"] and result.get("event") == "message":
                return "sent", 0
    except (OSError, ValueError, http.client.HTTPException, KeyError, AttributeError, TypeError):
        pass
    finally:
        client.close()
    return "review", 0


def enqueue(state, events, now):
    for kind, route in state["config"]["routes"].items():
        selected = [pair for pair in events if pair[0] in route["filters"]]
        if selected:
            if len(state["queue"]) >= 256:
                state["overflow"] = True
                continue
            state["queue"].append(dict(id=str(uuid.uuid4()), kind=kind, events=selected, created=now,
                                       due=now, attempts=0, review=False))


def deliver(state, save, now):
    attempted = set()
    for item in list(state["queue"]):
        kind = item["kind"]
        # Each availability channel is an ordered stream. A lost reply
        # needs human review before the recovery can follow on this route.
        if state["config"].get("endpoint") and (item["review"] or item["due"] > now):
            attempted.add(kind)
        if item["review"] or item["due"] > now or kind in attempted:
            continue
        attempted.add(kind)
        # Persist an uncertain outcome before the POST. A kill or lost reply must
        # never cause an automatic second send.
        item["review"] = True
        save()
        if now-item.get("retryAt", item["created"]) > 86400:
            continue
        status, delay = notify(state["config"]["routes"][kind], item)
        if status == "sent":
            state["queue"].remove(item)
            state["sent"] += 1
        elif status == "retry" and item["attempts"] < len(DELAY) and delay <= 86400:
            item["review"] = False
            item["due"] = now+max(delay, DELAY[item["attempts"]])
            item["attempts"] += 1
        save()


def schedule():
    result = subprocess.run(["crontab", "-l"], env=ENV, capture_output=True, timeout=5)
    if result.returncode == 1 and result.stderr.strip() == ("no crontab for "+pwd.getpwuid(os.getuid()).pw_name).encode():
        return b""
    require(result.returncode == 0 and not result.stderr and
            (not result.stdout or result.stdout.endswith(b"\n")), "scheduler")
    return result.stdout


def replace_schedule(old, new):
    require(schedule() == old, "conflict")
    if old != new:
        result = subprocess.run(["crontab", "-"], env=ENV, input=new, capture_output=True, timeout=5)
        require(result.returncode == 0 and schedule() == new, "scheduler")


def check_config(config):
    require(config["interval"] in (60, 300, 600) and 1 <= config["failures"] <= 500 and
            config["routes"], "config")
    if "endpoint" in config:
        endpoint = config["endpoint"]
        require(1 <= config["failures"] <= 5, "config")
        if "url" in endpoint:
            web_address(endpoint)
        else:
            require(1 <= endpoint["port"] <= 65535 and
                    re.fullmatch("[a-zA-Z0-9._:-]{1,253}", endpoint["host"]), "endpoint")
        for name, route in config["routes"].items():
            require(name == route["kind"] and name in ("Telegram", "ntfy", "Webhook") and
                    route["filters"] == ["unreachable", "available"] and 0 < len(route["label"]) <= 48 and
                    route["label"].isprintable(), "config")
        return
    require(1 <= config["minutes"] <= 60, "config")
    for key, value in config["limits"].items():
        require(key in METRICS and 1 <= value <= (100000 if key == "network" else 100), "config")
    for name, route in config["routes"].items():
        require(name == route["kind"] and name in ("Telegram", "ntfy", "Webhook") and
                route["filters"] and set(route["filters"]) <= set(LABELS) | {"coverage"}, "config")
    for name in ("accounts", "keys"):
        value = config["refs"].get(name, "")
        require(re.fullmatch("[0-9a-f]{64}", value) or (name == "keys" and value == "absent"), "reference")


def manage(request, program=None):
    os.umask(0o077)
    signal.alarm(46)
    uid = os.getuid()
    require(sys.platform.startswith("linux") and sys.version_info >= (3, 8), "platform")
    require(uid != 0, "account")
    home = Path(pwd.getpwuid(uid).pw_dir)
    safe_path = r"/[A-Za-z0-9._/-]+"
    require(re.fullmatch(safe_path, str(home)) and re.fullmatch(safe_path, sys.executable)
            and home.resolve() == home and home.stat().st_uid == uid and home.stat().st_mode & 0o022 == 0, "account")
    key, action = request["key"], request["action"]
    require(re.fullmatch("[a-f0-9]{32}", key))
    root = home/(".shurongo-watch-"+key)
    code, data = root/"watch.py", root/"state.json"
    marker = ("# shurongo-watch-"+key).encode()
    line = ("* * * * * "+sys.executable+" -I "+str(code)+" "+key+" >/dev/null 2>&1 ").encode()+marker+b"\n"
    # Serialize cron edits across projects for this account and prevent overlapping ticks.
    def locked(path):
        fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Problem("busy")
        return fd
    if action != "tick":
        account_lock = locked(home)
    if action != "tick":
        try:
            old = schedule()
        except (OSError, subprocess.TimeoutExpired):
            raise Problem("scheduler")
        ours = [row for row in old.splitlines(True) if marker in row]
        require(len(ours) <= 1 and (not ours or ours[0] == line), "conflict")
        rest = old.replace(line, b"")
    require(not root.is_symlink())
    exists = root.exists()
    if exists:
        job_lock = locked(root)
        info = root.stat()
        require(stat.S_ISDIR(info.st_mode) and info.st_uid == uid and info.st_mode & 0o077 == 0)
        require(all(p.name in ("watch.py", "state.json") or p.name.startswith(".next-") for p in root.iterdir()))
    if action == "remove":
        replace_schedule(old, rest)
        if exists:
            for path in root.iterdir():
                path.unlink()
            root.rmdir()
        return dict(installed=False)
    if not exists and action == "status":
        return dict(installed=bool(ours), broken=bool(ours))
    if exists:
        state = json.loads(read(data))
        require(state["key"] == key)
        previous = read(code)
    else:
        require(action == "apply" and not ours, "conflict")
    if action == "apply":
        config = request["config"]
        check_config(config)
        require(not exists or not state["queue"], "pending")
        if "endpoint" in config:
            healthy, detail = reading(config["endpoint"])
            require(healthy, "web/"+detail if "url" in config["endpoint"] else "endpoint")
        else:
            checks = security(collect("security", home), config)
            require(checks.get("accounts") is False and checks.get("keys") is False, "reference")
        if exists:
            before = state["config"].get("endpoint")
            after = config.get("endpoint")
            require(before == after or ("url" in (before or {}) and "url" in (after or {})), "conflict")
            require(not state.get("downSince"), "incident")
        if not exists:
            root.mkdir(mode=0o700)
        prior = read(data) if exists else None
        state = dict(key=key, config=config, active=[], missing=[], since={}, last=0, heartbeat=0,
                     queue=[], sent=state["sent"] if exists else 0, overflow=False,
                     history=state["history"] if exists else [], installedAt=int(time.time()))
        try:
            write(code, program)
            write(data, json.dumps(state).encode())
            replace_schedule(old, rest+line)
        except Exception:
            if exists:
                write(code, previous)
                write(data, prior)
            else:
                for path in root.iterdir():
                    path.unlink()
                root.rmdir()
            raise
        ours = [line]

    def save():
        write(data, json.dumps(state).encode())

    now = int(time.time())
    config = state["config"]
    if action == "tick":
        state["heartbeat"] = now
        if sample_due(config, state["last"], now):
            if "endpoint" in config:
                healthy, detail = reading(config["endpoint"])
                events = availability(state, healthy, now, detail)
            else:
                checks = security(collect("security", home), config)
                values = metrics(collect("metrics", home)) if config["limits"] else {}
                events = evaluate(state, checks, values, now)
            if events:
                state["history"] = (state["history"] + [dict(at=now, text=text) for _, text in events])[-50:]
                enqueue(state, events, now)
        save()
        deliver(state, save, now)
        return {}
    tested = {}
    if action == "test":
        for kind, route in config["routes"].items():
            test = dict(id=str(uuid.uuid4()), created=now, events=[])
            tested[kind] = notify(route, test)[0] == "sent"
    if action in ("retry", "discard"):
        item = next((i for i in state["queue"] if i["id"] == request["item"] and i["review"]), None)
        require(item is not None, "conflict")
        if action == "discard":
            state["queue"].remove(item)
        else:
            item.update(due=now, review=False, attempts=0, retryAt=now)
        save()
    return dict(installed=True, tested=tested, scheduled=bool(ours), heartbeat=state["heartbeat"], last=state["last"],
                webURL=config.get("endpoint", {}).get("url"), expected=config.get("endpoint", {}).get("expected"),
                webResult=state.get("result"),
                misses=state.get("misses", 0), downSince=state.get("downSince", 0), lastOK=state.get("lastOK", 0),
                failures=config["failures"], monitorLabel=next(iter(config["routes"].values()))["label"] if "endpoint" in config else None,
                age=now-(state["heartbeat"] or state["installedAt"]), interval=config["interval"],
                active=state["active"], missing=state["missing"], channels=list(config["routes"]),
                sent=state["sent"], overflow=state["overflow"], history=state["history"][-10:],
                pending=[dict(id=i["id"], kind=i["kind"], created=i["created"], review=i["review"],
                              text=", ".join(p[1] for p in i["events"])) for i in state["queue"][:12]],
                total=len(state["queue"]))


if __name__ == "__main__":
    try:
        if len(sys.argv) == 2:
            result = manage(dict(action="tick", key=sys.argv[1]))
        else:
            result = manage(REQUEST, SOURCE)
    except Problem as error:
        result = dict(error=str(error))
    except Exception:
        result = dict(error="storage")
    print(json.dumps(result))
