"""Headless providers in a neutral directory. Studio applies typed proposals separately."""
import sys, os, subprocess, json, signal, uuid, tempfile, base64, re, time
from pathlib import Path

def safe(value):
    if not re.fullmatch(r'[A-Za-z0-9_.:/-]{1,120}',value) or value.startswith('-'): raise ValueError("Invalid selection")
    return value
def emit(**row):
    print(json.dumps(row),flush=True)
def claude(exe):
    return [exe,'-p','--tools','','--setting-sources','','--strict-mcp-config','--disable-slash-commands','--settings','{"disableAllHooks":true}','--permission-mode','dontAsk','--output-format','stream-json','--input-format','stream-json','--verbose']
def models(exe,isCodex):
    rows=[]
    if isCodex:
        source=json.loads((Path.home()/'.codex/models_cache.json').read_text())['models']
        for m in source:
            if m.get('visibility')!='list':continue
            rows.append(dict(id=safe(m['slug']),label=m['display_name'],levels=[safe(e['effort']) for e in m.get('supported_reasoning_levels',[])]))
    else:
        payload=b'{"type":"control_request","request_id":"models","request":{"subtype":"initialize"}}\n'
        raw=subprocess.run(claude(exe)+['--no-session-persistence'],input=payload,capture_output=True,timeout=22)
        for line in raw.stdout.splitlines():
            obj=json.loads(line)
            if obj.get('type')!='control_response':continue
            for m in obj['response'].get('response',{}).get('models',[]):
                rows.append(dict(id='' if m['value']=='default' else safe(m['value']),label='Default' if m['value']=='default' else m['displayName'],levels=[safe(x) for x in m.get('supportedEffortLevels',[])]))
    if not any(not x['id'] for x in rows):rows.insert(0,dict(id='',label='Default',levels=[]))
    print(json.dumps(rows))
def turn(exe,codex,r,tmp):
    prior=r.get('thread')
    if prior:prior=str(uuid.UUID(prior))
    opts=[]
    for name in ('model','effort'):
        if r.get(name):opts+=['--'+name,safe(r[name])]
    if codex:
        cmd=[exe,'exec','--json','--ignore-user-config','--skip-git-repo-check','--sandbox','read-only','--web-search','disabled','--disable','shell_tool','--disable','plugins','--no-subagents','-c','approval_policy="never"']+opts
        if prior:cmd.remove("--no-subagents");cmd+=["resume",prior]
        for n,img in enumerate(r.get('images',[])):
            url=tmp/('image-'+str(n)+('.png' if img['mime']=='image/png' else '.jpg'))
            url.write_bytes(base64.b64decode(img['data'],validate=True))
            cmd+=['--image',str(url)]
        cmd.append('-')
        body=r['prompt']
    else:
        cmd=claude(exe)+['--include-partial-messages']+opts
        if prior:cmd+=['--resume',prior]
        blocks=[dict(type='text',text=r['prompt'])]+[dict(type='image',source=dict(type='base64',media_type=i['mime'],data=i['data'])) for i in r.get('images',[])]
        body=json.dumps(dict(type='user',message=dict(role='user',content=blocks)))+'\n'
    proc=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True)
    def stop(*args):
        try:os.killpg(proc.pid,signal.SIGTERM)
        except ProcessLookupError:pass
        try:proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            try:os.killpg(proc.pid,signal.SIGKILL)
            except ProcessLookupError:pass
        raise SystemExit(124)
    signal.signal(signal.SIGTERM,stop);signal.alarm(0);signal.signal(signal.SIGALRM,stop);signal.alarm(560)
    import threading
    errors=[]
    def drain():
        for line in proc.stderr:
            if len(errors)<3:errors.append(line[:240])
    threading.Thread(target=drain,daemon=True).start()
    result='';thread=None;failed=False
    try:
        proc.stdin.write(body.encode());proc.stdin.close()
        for line in proc.stdout:
            try:d=json.loads(line)
            except ValueError:continue
            t=d.get('type')
            if t=='thread.started' or t=='system' and d.get('subtype')=='init':
                thread=str(uuid.UUID(d.get('thread_id') or d.get('session_id')))
                if prior and thread!=prior:raise ValueError('Unexpected session')
                emit(thread=thread)
            if t in ('thread.started','turn.started','system','assistant','turn.completed'):
                info=d.get('message',{}) if t=='assistant' else d
                if isinstance(info,dict):
                    for key,value in [('model',info.get('model')),('effort',info.get('reasoning_effort') or info.get('effort'))]:
                        if isinstance(value,str) and re.fullmatch(r'[A-Za-z0-9_.:/-]{1,120}',value):
                            emit(**{key:value})
            if t=='item.completed':
                item=d.get('item',{})
                if item.get('type')=='agent_message':
                    result=item.get('text','')
                    if not result.lstrip().startswith(('{','\x60')):emit(partial=result[:65536])
            if t=='stream_event':
                delta=d.get('event',{}).get('delta',{})
                if delta.get('type')=='text_delta' and len(result)<262144:
                    result+=delta.get('text','')
                    if not result.lstrip().startswith(('{','\x60')):emit(delta=delta.get('text',''))
            if t=='turn.failed':failed=True
            if t=='result':
                failed=bool(d.get('is_error'));result=d.get('result','')
                if d.get('session_id'):thread=str(uuid.UUID(d['session_id']))
        status=proc.wait()
        if failed or status or not thread or not result or (prior and thread!=prior):
            if os.environ.get('STUDIO_SYNTHETIC_DIAGNOSTICS')=='1': print(status,errors,result[:100],file=sys.stderr)
            emit(error='Provider did not finish this turn. Check sign-in, usage limits and the selected model. Start a new thread if the session expired.')
            return
        if len(result.encode())>524288:raise ValueError('Too large')
        emit(thread=thread,reply=result)
    finally:
        signal.alarm(0)
        if proc.poll() is None:stop()
if __name__=='__main__':
    action,exe,provider=sys.argv[1:]
    codex=provider=='Codex'
    with tempfile.TemporaryDirectory(prefix='studio-client-') as workspace:
        os.chdir(workspace)
        if action=='models':models(exe,codex)
        elif action=='turn':turn(exe,codex,json.load(sys.stdin),Path(workspace))
        else:raise ValueError()
