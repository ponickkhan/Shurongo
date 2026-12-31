"""Review snapshots only. No writes to the source repo, its refs or the working copies."""
import concurrent.futures, json, os, pathlib, subprocess, sys, tempfile
from pathlib import Path
import runpy
runner=runpy.run_path(str(Path(__file__).with_name("runner.py")))
payload=json.loads(Path(sys.argv[1]).read_text())
base=payload['base']
tasks=payload['tasks']
ids={task['id'] for task in tasks}
assert len(ids)==len(tasks)
def put(d,data):
    for name,text in data.items():
        assert name and not Path(name).is_absolute() and not any(p.startswith('.') for p in name.split('/'))
        p=d/name
        p.parent.mkdir(parents=True,exist_ok=True)
        p.write_text(text)
def git(*args,check=True):
    return subprocess.run([os.environ.get('STUDIO_GIT','/usr/bin/git'),'-c','core.hooksPath=/dev/null','-c','user.name=Shurongo Studio','-c','user.email=studio@example.invalid',*args],cwd=repo,check=check,capture_output=True,text=True,env=env,timeout=15)
def commit(msg):
    git('add','-A','-f','--','.')
    git('commit','-qm',msg,'--allow-empty')
    return git('rev-parse','HEAD').stdout.strip()
def merge(a,b,title):
    m=git('merge-tree','--write-tree',a,b,check=False)
    if m.returncode:
        paths=git('merge-tree','--write-tree','--name-only','--no-messages',a,b,check=False).stdout.splitlines()[1:]
        if not paths: raise ValueError("git merge-tree failed")
        return None,paths
    return git('commit-tree',m.stdout.strip(),'-p',a,'-p',b,'-m',title).stdout.strip(),[]
def snapshot(rev):
    # Tests can execute code. The user explicitly starts this on a temporary copy.
    with tempfile.TemporaryDirectory(dir=work) as td:
        env2=dict(env,GIT_INDEX_FILE=td+'/.index')
        for cmd in [['read-tree',rev],['checkout-index','-a','--prefix='+td+'/']]:
            subprocess.run([os.environ.get('STUDIO_GIT','/usr/bin/git'),*cmd],cwd=repo,env=env2,check=True,timeout=10,capture_output=True)
        data={str(f.relative_to(td)):f.read_bytes().decode() for f in Path(td).rglob('*') if f.is_file() and f.name!='.index'}
        return data
def test(rev):
    data=snapshot(rev)
    key=json.dumps(data,sort_keys=True)
    if key not in cache:cache[key]=runner['run_tests'](data)
    return cache[key].copy()
cache={}
with tempfile.TemporaryDirectory() as work:
    repo=Path(work)/'check';repo.mkdir()
    env=dict(PATH='/usr/bin:/bin',HOME=work,LC_ALL='C',GIT_CONFIG_GLOBAL='/dev/null',GIT_CONFIG_NOSYSTEM='1',GIT_TERMINAL_PROMPT='0')
    git('init','-q','-b','main')
    put(repo,base);start=commit('Session base')
    assembled={};checks={};pending=tasks[:];order=[];wave=0
    dry=payload.get('assemble',False)
    def parents(t):
        return t.get('parents') if t.get('parents') is not None else ([t['after']] if t.get('after') else [])
    def revision(parent,files,title):
        git('checkout','-q','--detach',parent)
        for name in snapshot(parent).keys()-files.keys():(repo/name).unlink()
        put(repo,files)
        return commit(title)
    def combine(keys):
        rev=start
        for k in keys:
            rev,conflicts=merge(rev,assembled[k],k)
            if conflicts:return None,conflicts
        return rev,[]
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        while pending:
            ready=[t for t in pending if all(k in checks for k in parents(t))]
            if not ready:raise ValueError("Unknown or cyclic task dependency")
            wave+=1;futures={}
            for t in ready:
                k=t['id'];needs=parents(t);pending.remove(t)
                failed=[x for x in needs if not checks[x]['ok']]
                if failed:
                    checks[k]=dict(ok=False,log='Blocked by '+', '.join(failed),wave=wave);continue
                prev,conflicts=combine(needs)
                if not conflicts and 'inherited' in t:
                    if t['inherited']!=snapshot(prev):
                        checks[k]=dict(ok=False,log='Upstream changed. Rebuild this step.',wave=wave);continue
                    rev=revision(prev,t['files'],k)
                elif not conflicts:
                    rev=revision(start,t['files'],k)
                    if needs:rev,conflicts=merge(prev,rev,k)
                if conflicts:
                    checks[k]=dict(ok=False,log='Conflicts with parents in '+', '.join(conflicts),wave=wave);continue
                order.append(k);assembled[k]=rev
                if dry:checks[k]=dict(ok=True,log='',wave=wave)
                else:futures[k]=pool.submit(test,rev)
            for k,f in futures.items():checks[k]=dict(f.result(),wave=wave)
    if dry:
        failures=[item["log"] for item in checks.values() if not item["ok"]]
        if failures:print(json.dumps(dict(error=failures[0])));sys.exit()
        merged,conflicts=combine(order)
        print(json.dumps(dict(error='Overlapping edits in '+', '.join(conflicts)) if conflicts else dict(files=snapshot(merged))))
        sys.exit()
    result=dict(checks=checks,ok=False,log='',pair=[])
    if not all(x['ok'] for x in checks.values()):
        result['log']='Combined check paused. Resolve failed or blocked tasks first.'
    else:
        combined=start
        for k in order:
            combined,conflicts=merge(combined,assembled[k],k)
            if conflicts:
                result['log']='Merge conflict adding '+k+' in '+', '.join(conflicts)
                break
        else:
            result.update(test(combined))
            if not result['ok']:
                # Reproduce in a smaller combination when the full suite fails.
                for i,k in enumerate(order):
                    for j in order[:i]:
                        pair,conflicts=merge(assembled[j],assembled[k],j+' + '+k)
                        if pair and not test(pair)['ok']:
                            result['pair']=[j,k];break
                    if result['pair']:break
    def is_test(name):
        file=Path(name)
        return runner['is_test'](name)
    if result["ok"]:
        source={name:contents for name,contents in base.items() if is_test(name)}
        # Re-run the original regression suite even if the branch edits or removes tests.
        source.update({k:v for k,v in snapshot(combined).items() if not is_test(k)})
        old=runner['run_tests'](source)
        result["regression"]=old
        result["ok"]=old["ok"]
        if not old["ok"]:result["log"]="Original regression suite failed.\\n"+old["log"]
    print(json.dumps(result))
