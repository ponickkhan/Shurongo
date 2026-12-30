"""Disposable macOS integration checks. No saved hosts, credentials or user shell profiles."""
import json, os, select, socket, struct, subprocess, sys, tempfile, time
from pathlib import Path

binary = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix="st.",dir="/private/tmp") as home:
    path = home + "/server.sock"
    base = [str(binary),"--socket",path]
    env = {"HOME":home,"PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8","TMPDIR":home}
    Path(home,".zshrc").write_text("unsetopt zle\nPROMPT='sample> '\n")
    def cli(*args,ok=True):
        p = subprocess.run(base+list(args),env=env,cwd=home,capture_output=True,timeout=9)
        if ok: assert p.returncode == 0,(p.returncode,p.stderr)
        return p
    def query(*args): return json.loads(cli("--json",*args).stdout)
    def connect():
        s = socket.socket(socket.AF_UNIX)
        s.settimeout(3)
        s.connect(path)
        return s
    def put(s,kind,data):
        s.sendall(struct.pack(">BI",kind,len(data))+data)
    def read(s):
        def take(n):
            data = b""
            while len(data)<n:
                more=s.recv(n-len(data))
                assert more,"unexpected end of stream"
                data+=more
            return data
        kind,length=struct.unpack(">BI",take(5))
        data=take(length)
        return kind,json.loads(data) if kind==1 else data
    def stream(method,**params):
        s=connect()
        put(s,1,json.dumps({"jsonrpc":"2.0","method":method,"id":18,"params":params}).encode())
        _,msg=read(s)
        assert msg["id"]==18 and msg["result"]["client"]
        return s
    def until(check):
        deadline=time.monotonic()+5
        while time.monotonic()<deadline:
            if check(): return
            time.sleep(.06)
        raise AssertionError("timed out")
    def size(s,kind,w,h): put(s,kind,struct.pack(">HH",w,h))
    server=None
    try:
        os.chmod(home,0o755)
        assert cli("serve",ok=False).returncode != 0
        os.chmod(home,0o700)
        Path(path).write_text("untouched")
        assert cli("serve",ok=False).returncode != 0 and Path(path).read_text()=="untouched"
        os.unlink(path)
        server=subprocess.Popen(base+["serve"],env=env,cwd=home)
        until(lambda: os.path.exists(path) and os.stat(path).st_mode & 0o777 == 0o600)
        assert cli("serve",ok=False).returncode != 0
        with connect() as bad:
            bad.sendall(struct.pack(">BI",1,2**32-1))
            assert bad.recv(1)==b""
        assert "attach" in query("api","list")["text"] and "block" in query("api","describe","send")["text"]
        assert b"capture" in cli("llms.txt").stdout
        print("PASS private socket, duplicate server, unsafe path, oversized frame and API discovery",flush=True)
        with connect() as conn:
            put(conn,1,json.dumps({"jsonrpc":"2.0","method":"new","id":7,"params":{"studio":True,"directory":home}}).encode())
            studio=read(conn)[1]["result"]["blocks"][0]
        assert studio["studio"] is True
        studio_id=studio["id"]
        cli("send",studio_id,"print -r -- STUDIO''ALIVE\r")
        until(lambda:"STUDIOALIVE" in query("capture",studio_id)["text"])
        assert "sample>" not in query("capture",studio_id)["text"]
        with stream("attach",block=studio_id) as attached:
            kind,history=read(attached)
            assert kind==2 and b"STUDIOALIVE" in history
        cli("end",studio_id)
        until(lambda:not query("ls")["blocks"])
        print("PASS persistent Studio isolation, input and history on attach",flush=True)
        # Accept a harmless prefix without evaluating any inferred shell syntax.
        # A leading space must keep an entry out of the suggestion candidates.
        for settings,expected in [({}, "prior"), ({"recentHints":True}, "prior-result"),
                                  ({"recentHints":True,"hints":False}, "prior")]:
            with connect() as conn:
                params = dict(studio=True,directory=home,**settings)
                put(conn,1,json.dumps({"jsonrpc":"2.0","method":"new","id":8,"params":params}).encode())
                sid = read(conn)[1]["result"]["blocks"][0]["id"]
            cli("send",sid,"print -r -- prior-result\r print -r -- prior-hidden\r")
            until(lambda:"prior-hidden" in query("capture",sid)["text"].splitlines())
            cli("send",sid,"print -r -- prior\x1b[C\x01print -r -- accepted:\r")
            until(lambda:("accepted:print -r -- "+expected) in query("capture",sid)["text"].splitlines())
            cli("end",sid)
            until(lambda:not query("ls")["blocks"])
        assert not Path(home,".zsh_history").exists()
        print("PASS private session hints, master switch and leading-space exclusion",flush=True)
        # Opt in only for this block. Its local login profile must run while
        # keeping the native Studio renderer flag for reattachment.
        with connect() as conn:
            params = dict(studio=True,directory=home,personalProfile=True)
            put(conn,1,json.dumps({"jsonrpc":"2.0","method":"new","id":9,"params":params}).encode())
            personal=read(conn)[1]["result"]["blocks"][0]
        assert personal["studio"] is True
        until(lambda:"sample>" in query("capture",personal["id"])["text"])
        cli("end",personal["id"])
        until(lambda:not query("ls")["blocks"])
        print("PASS personal Studio loads the disposable login profile only on request",flush=True)
        events=stream("events")
        pane=query("new")["blocks"][0]
        key=pane["id"]
        assert key[14]=="7" and pane["session"][14]=="7" and pane["window"][14]=="7"
        assert read(events)[1]["event"]=="created"
        def send(line): cli("send",key,line+"\r")
        def text(): return query("capture",key)["text"]
        send("echo begin-$$-$SHURONGO_BLOCK-$SHURONGO_SERVER; sleep .2; echo complete-$$")
        until(lambda: "unix://"+path in text() and any(l.startswith("complete-") for l in text().splitlines()))
        pid=next(l.split("-")[1] for l in text().splitlines() if l.startswith("complete-"))
        a=stream("attach",block=key)
        kind,snapshot=read(a)
        assert kind==2 and ("begin-"+pid+"-"+key).encode() in snapshot
        a.close()
        send("echo detached-$$")
        until(lambda:"detached-"+pid in text())
        a=stream("attach",block=key)
        assert ("detached-"+pid).encode() in read(a)[1]
        b=stream("attach",block=key)
        read(b)
        size(a,6,94,29)
        put(a,4,b"echo first-$$\r")
        until(lambda:"first-"+pid in text())
        size(b,5,75,21)
        put(b,4,b"echo WRONG_WINDOW\r")
        put(a,4,b"stty size\r")
        until(lambda:"29 94" in text())
        assert "WRONG_WINDOW" not in text()
        size(b,6,85,25)
        put(b,4,b"stty size\r")
        until(lambda:"25 85" in text())
        a.close();b.close()
        print("PASS detached output, reattach same PID, two viewers and focused resize/input",flush=True)
        send(r"printf '\033]7501;working\007'")
        assert read(events)[1]["blocks"][0]["state"]=="working"
        send(r"printf '\033]7501;blo'; sleep .12; printf 'cked;permission\033'; sleep .12; printf '\\'")
        assert read(events)[1]["blocks"][0]["reason"]=="permission"
        send(r"printf '\033]7501;blocked;arbitrary\007\033]7577;touch BAD\007'; echo '<a&b>'")
        until(lambda:"<a&b>" in text())
        assert query("ls")["blocks"][0]["reason"]=="permission" and not Path(home,"BAD").exists()
        assert "&lt;a&amp;b&gt;" in query("capture",key,"--format=html")["text"]
        send(r"printf '\033]7501;done\007'")
        assert read(events)[1]["blocks"][0]["state"]=="done"
        print("PASS split OSC with BEL and ST, invalid input, inert resume metadata and escaped HTML",flush=True)
        Path(home,"store").mkdir()
        send("cd store; echo moved")
        until(lambda:query("ls")["blocks"][0]["directory"] == home+"/store")
        second=query("split",key,"down")["blocks"][0]
        assert second["window"]==pane["window"] and second["id"]!=key
        assert cli("split",key,ok=False).returncode!=0
        assert all(b["axis"]=="down" for b in query("ls")["blocks"])
        assert all(b["axis"]=="right" for b in query("layout",key,"right")["blocks"])
        assert len({b["window"] for b in query("layout",key,"separate")["blocks"]})==2
        events.close()
        print("PASS live shell directory, changing split orientation and separating windows",flush=True)
        result=cli("run","--wait","--","/bin/sh","-c","echo finished; exit 23",ok=False)
        assert result.returncode==23 and b"finished" in result.stdout,(result.returncode,result.stderr,result.stdout)
        send("unset HISTFILE; /usr/bin/yes testline | /usr/bin/head -n 135000; echo BURST-$$")
        until(lambda:"BURST-"+pid in text())
        assert query("capture",key)["truncated"]
        time.sleep(.25)  # Let the shell finish repainting its next prompt.
        with stream("attach",block=key) as idle:
            kind,history=read(idle)
            assert kind==2 and len(history)<=1024*1024 and ("BURST-"+pid).encode() in history
            assert not select.select([idle],[],[],.6)[0],"unexpected traffic on idle pane"
        print("PASS bounded replay after 135,000 lines, no idle frames",flush=True)
        for ident in (key,second["id"]): cli("end",ident)
        until(lambda:not query("ls")["blocks"])
        print("PASS split identity, run --wait exit code, explicit end and cleanup",flush=True)
    finally:
        if server and server.poll() is None:
            try:
                for pane in query("ls")["blocks"]: cli("end",pane["id"],ok=False)
            finally:
                server.terminate()
                server.wait(timeout=3)
