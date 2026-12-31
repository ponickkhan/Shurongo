import os, tempfile, pathlib, subprocess, runpy
from pathlib import Path
import json
def prepare(parent,src):
    item=json.loads(subprocess.check_output([os.environ['SHURONGO_STUDIO_RUNTIME'],'projects','import',parent,src]))
    if 'error' in item:raise ValueError(item['error'])
    return item
service={'prepare':prepare}
with tempfile.TemporaryDirectory() as t:
    folder=Path(t);src=folder/'Local with spaces';src.mkdir()
    copies=folder/'copies'
    def git(*args):
        return subprocess.check_output(['/usr/bin/git','-c','core.hooksPath=/dev/null','-c','user.name=Studio','-c','user.email=lab@example.invalid',*args],cwd=src,env=dict(PATH='/usr/bin:/bin',HOME=t,GIT_CONFIG_NOSYSTEM='1',GIT_CONFIG_GLOBAL='/dev/null'))
    def refused(value):
        before=list(copies.glob('*'))
        try:service['prepare'](copies,str(value))
        except ValueError: pass
        else:raise Exception("Expected refusal")
        assert list(copies.glob('*'))==before
    for url in ['http://github.com/org/repo','https://{}@github.com/org/repo'.format('user:example'),'https://github.com/org/repo?q=x','ssh://github.com/org/repo','https://example.com/org/repo','https://github.com/org/repo/../other']:
        refused(url)
    print('PASS URLs with credentials, redirects in the path, queries, other protocols and hosts refused')
    refused(src)
    git('init','-qb','work/current')
    refused(src)
    print('PASS non-repository and empty repository refused')
    (src/'hello.txt').write_text('base');git('add','hello.txt');git('commit','-qm','one')
    (src/'hello.txt').write_text('local edit')
    (src/'extra.txt').write_text('untracked')
    (src/'staged.txt').write_text('staged');git('add','staged.txt')
    old=git('status','--short')
    item=service['prepare'](copies,str(src))
    copy=copies/item['id']/item['initial']['id']
    assert (copy/'hello.txt').read_text()=='base' and not (copy/'extra.txt').exists() and not (copy/'staged.txt').exists()
    assert item['branch']=='work/current' and git('status','--short')==old
    assert not subprocess.check_output(['/usr/bin/git','remote'],cwd=copy)
    print('PASS dirty checkout imported from HEAD, untracked and staged content excluded, no remote')
    (src/'alias').symlink_to('hello.txt');git('add','alias');git('commit','-qm','two')
    refused(src)
    print('PASS link refused and failed import cleaned up')
