"""Exercise the embedded bridge against a changing independent stdio server."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile

BRIDGE = Path(sys.argv[1]).resolve() / "Contents/MacOS/olonghon-mcp"
SERVER = """#!/usr/bin/python3 -I
import json,sys
from pathlib import Path
for line in sys.stdin:
    rpc=json.loads(line)
    if 'id' not in rpc: continue
    method=rpc['method']
    if method=='initialize':
        result=dict(protocolVersion='2025-11-25',serverInfo=dict(name='ops',version='1'),capabilities={'tools':{}})
    elif method=='tools/list':
        result=dict(tools=json.loads(Path('tools').read_text()))
    elif method=='tools/call':
        with open('called','a') as f: print(rpc['params']['name'],file=f)
        result=dict(content=[dict(type='text',text='available')])
    else:
        result={}
    print(json.dumps(dict(jsonrpc='2.0',id=rpc['id'],result=result)),flush=True)
"""

def rpc(p, seq, method, **params):
    obj = dict(jsonrpc="2.0",method=method,params=params)
    if seq: obj["id"]=seq
    p.stdin.write(json.dumps(obj)+"\n")
    p.stdin.flush()
    if seq:
        reply=json.loads(p.stdout.readline())
        assert reply["id"]==seq
        return reply

with tempfile.TemporaryDirectory() as d:
    root=Path(d).resolve()
    server=root/"owner-selected"
    server.write_text(SERVER)
    server.chmod(0o700)
    checksum=hashlib.sha256(server.read_bytes()).hexdigest()
    tools=root/"tools"
    def entry(name, target):
        return dict(name=name, inputSchema=dict(type="object",required=["zone"],
            properties=dict(zone=dict(type="string",enum=[target])), additionalProperties=False))
    def discover():
        return json.loads(subprocess.check_output([BRIDGE,"list",server,checksum], timeout=15, env={}))
    tools.write_text(json.dumps([entry("cache_state","west"),entry("archived","west")]))
    initial={item["Name"]:item["Digest"] for item in discover()}
    policy=root/"policy"
    policy.write_text(json.dumps(dict(Provider=dict(Command=str(server),Checksum=checksum),Rules={
        name:dict(Digest=digest,Mode="Allow" if name=="cache_state" else "Block")
        for name,digest in initial.items()})))
    with subprocess.Popen([BRIDGE,"serve",policy],stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE,text=True,env={}) as p:
        try:
            rpc(p,1,"initialize",protocolVersion="2025-11-25",clientInfo=dict(name="check",version="1"),capabilities={})
            rpc(p,None,"notifications/initialized")
            visible=rpc(p,2,"tools/list")["result"]["tools"]
            assert [x["name"] for x in visible]==["cache_state"]
            assert "available" in str(rpc(p,3,"tools/call",name="cache_state",arguments=dict(zone="west")))
            tools.write_text(json.dumps([entry("cache_state","east"),entry("cold_storage","west")]))
            assert rpc(p,4,"tools/call",name="cache_state",arguments=dict(zone="west"))["result"]["isError"]
            assert "error" in rpc(p,5,"tools/call",name="cold_storage",arguments=dict(zone="west"))
        finally:
            p.stdin.close()
            p.wait(timeout=12)
        assert '"zone"' not in p.stderr.read()
    updated={item["Name"]:item["Digest"] for item in discover()}
    assert set(updated)=={"cache_state","cold_storage"} and updated["cache_state"]!=initial["cache_state"]
    assert (root/"called").read_text().splitlines()==["cache_state"]
    server.write_text(SERVER+"\n")
    assert subprocess.run([BRIDGE,"list",server,checksum],env={},timeout=15).returncode!=0
print("PASS packaged bridge, new and removed tools, schema drift, hidden tool, binary replacement and one provider call")
