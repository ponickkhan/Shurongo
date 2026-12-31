from pathlib import Path
import sys,tempfile,os,subprocess,json
script=os.environ['SHURONGO_STUDIO_RUNTIME']
with tempfile.TemporaryDirectory() as tmp:
    d=Path(tmp)
    env=dict(PATH='/usr/bin:/bin',HOME=tmp,GIT_CONFIG_GLOBAL='/dev/null',GIT_CONFIG_NOSYSTEM='1',STUDIO_GIT='/usr/bin/git')
    src=d/'source';src.mkdir()
    def run(*argv,cwd=src):return subprocess.check_output(['git','-c','user.name=Studio','-c','user.email=studio@example.invalid',*argv],cwd=cwd,env=env)
    run('init','-qb','main')
    f='two.txt'
    base=''.join(str(x)+' line\n' for x in range(25))
    (src/f).write_text(base);(src/'tests').mkdir()
    (src/'tests/test_demo.py').write_text("import unittest\nclass T(unittest.TestCase):\n def test_one(self):self.assertEqual(1,1)\n")
    run('add','-A');run('commit','-qm','Base')
    t=d/'task';run('worktree','add','-q','-b','topic',str(t))
    def op(a,fail=False,**kw):
        req=d/'req';req.write_text(json.dumps(dict(action=a,**kw)))
        row=json.loads(subprocess.check_output([script,'source_control',str(req)],env=env,cwd=t))
        assert ('error' in row)==fail,(a,row.get('error','unexpected success'))
        return row
    assert op('headFile',path='two.txt')['headText']==base
    assert 'headText' not in op('headFile',path='missing.txt')
    for path in ('../two.txt', '.git', '/tmp/absolute', 'tests/../two.txt'):
        op('headFile',path=path,fail=True)
    print("PASS literal HEAD content, missing path and outside paths")
    (t/'new file.md').write_text('hi\n')
    entry=t/f;entry.write_text(base.replace('0 line','0 line').replace('1 line\n2 line','one\n2 line').replace('24 line','end'))
    assert op('status')['changes']=={'new file.md':'??',f:' M'}
    print("PASS modified vs untracked")
    def fileop(name,path=f,hunk=-1,staged=False):
        detail=op('diff',path=path,staged=staged)
        return op(name,path=path,staged=staged,hunk=hunk,stamp=detail['stamp'])
    old=op("diff",path=f);assert len(old['hunks'])==2
    entry.write_text(entry.read_text()+'more\n')
    op("discard",path=f,stamp=old['stamp'],fail=True)
    assert fileop("stage",hunk=0)['changes'][f]=='MM'
    assert fileop("unstage",hunk=0,staged=True)['changes'][f]==' M'
    fileop("discard",hunk=0)
    assert 'one' not in entry.read_text() and 'end' in entry.read_text()
    print("PASS stale diff, stage, unstage and discard section")
    fileop("stage");state=fileop("stage",'new file.md')
    assert state['changes']['new file.md']=='A '
    op("commit",tree='stale',value='changed',fail=True)
    passed=op('test');assert passed['passed'] and passed['tested']==state['tree']
    sha=op('commit',tree=passed['tested'],value='Update fixture')['head']
    assert sha==op('status')['history'][0][:40]
    print("PASS staged tests, stale tree refusal, commit and log")
    op('branch',value='other')
    entry.write_text('new contents\n');op('stash',value='test')
    op('apply',value='stash@{0}');assert entry.read_text()=='new contents\n'
    fileop('discard')
    op('switch',value='topic')
    op('rebase',value='other')
    run('init','--bare','-q',str(d/'remote'))
    run('remote','add','origin',str(d/'remote'),cwd=t)
    op('push',commit=sha,value='topic')
    assert run('rev-parse','topic',cwd=d/'remote').decode().strip()==sha
    print('PASS create and switch branches, stash, apply, rebase and push to disposable local remote')
    op('switch',value='other')
    entry.write_text('other\n');other=op('commit',tree=fileop('stage')['tree'],value='Edit one side')
    op('switch',value='topic');entry.write_text('topic\n')
    op('commit',tree=fileop('stage')['tree'],value='Edit other side')
    op('merge',value='other',fail=True)
    assert op('status')['changes'][f]=='UU'
    op('theirs',path=f);fileop('stage')
    op('continue')
    assert entry.read_text()=='other\n'
    op('switch',value='other')
    (t/'picked.md').write_text('ok')
    key=op('commit',tree=fileop('stage','picked.md')['tree'],value='Pick')['head']
    op('switch',value='topic');op('cherry-pick',value=key)
    assert (t/'picked.md').read_text()=='ok'
    print('PASS merge conflict, resolution and cherry-pick')
