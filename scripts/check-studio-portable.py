"""Build-machine driver. Only the native bundle runs inside the restricted test."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

contents=(Path(sys.argv[1])/'Contents').resolve()
git=contents/'Helpers/git'
runtime=contents/'MacOS/studio-runtime'
assert not ({p.name for p in (contents/'Resources').glob('*.py')}-{'ServerWatch.py'})
restricted=['/usr/bin/sandbox-exec','-p',r'''(version 1)
(allow default)
(deny network*)
(deny process-exec (literal "/usr/bin/git") (literal "/usr/bin/python3")
  (literal "/usr/bin/xcrun") (literal "/usr/bin/xcode-select")
  (subpath "/Library/Developer") (subpath "/Applications/Xcode.app")
  (subpath "/opt/homebrew") (subpath "/usr/local"))
''']
with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp).resolve()
    env=dict(PATH='/bin',HOME=str(root),TMPDIR=str(root),SHURONGO_STUDIO_RUNTIME=str(runtime))
    def call(*args,cwd=root,body=None):
        return subprocess.check_output([*restricted,*args],cwd=cwd,env=env,input=body,timeout=30)
    assert call(git,'--version').startswith(b'git version 2.')
    assert Path(call(git,'--exec-path').decode().strip()).resolve()==git.parent
    for name in ['git','git-remote-https']:
        libs=subprocess.check_output(['otool','-L',git.parent/name],text=True).splitlines()[1:]
        libs=[x for x in libs if x.startswith('\t')]
        assert libs and all(lib.strip().startswith(('/usr/lib/','/System/Library/')) for lib in libs)
    rows=json.loads(call(runtime,'fixture',root/'sample'))
    assert len(rows)==5
    item=json.loads(call(runtime,'projects','import',root/'library',root/'sample/Parcel'))
    assert len(item['sha'])==40
    task=root/'library'/item['id']/item['initial']['id']
    req=root/'input.json'
    req.write_text(json.dumps(dict(action='status')))
    assert json.loads(call(runtime,'source_control',req,cwd=task))['head']==item['sha']
    code={'src/item.py':'class Item:\n    pass\n','main.py':'from src.item import Item\n','cart.mjs':'export function cart() {}'}
    req.write_text(json.dumps(dict(source=code,goal='Item')))
    data=json.loads(call(runtime,'indexer',req))
    assert data['entries']['main.py']['deps']==['src/item.py']
    assert '1 class Item:' in data['entries']['src/item.py']['symbols']
    assert data['entries']['cart.mjs']['kind']=='JavaScript AST'
    req.write_text(json.dumps(dict(files={'cart.mjs':code['cart.mjs']})))
    assert json.loads(call(runtime,'runner','managed',req))['ok']
    print('PASS offline Git, import, worktrees, Python and JS indexes, static checks without host tools')
    fake=root/'synthetic-client'
    session='115ff08c-6928-441b-9e36-8ecde627ffb2'
    for agent,start,end in [
        ('Codex',dict(type='thread.started',thread_id=session),dict(type='item.completed',item=dict(type='agent_message',text='Done'))),
        ('Claude Code',dict(type='system',subtype='init',session_id=session),dict(type='result',session_id=session,result='Done'))]:
        fake.write_text("#!/bin/sh\n/bin/cat >/dev/null\nprintf '%s\\n' '"+json.dumps(start)+"' '"+json.dumps(end)+"'\n")
        fake.chmod(0o700)
        def turn(thread):
            payload=json.dumps(dict(prompt='test',thread=thread)).encode()
            return json.loads(call(runtime,'provider','turn',fake,agent,body=payload).splitlines()[-1])
        assert turn('')==turn(session)==dict(reply='Done',thread=session)
        assert 'error' in turn('a'+session[1:])
    print('PASS both synthetic provider protocols, resume and mismatched thread refusal')
