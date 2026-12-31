import subprocess, json, pathlib, tempfile, sys
from pathlib import Path
import os
runtime=os.environ['SHURONGO_STUDIO_RUNTIME']
with tempfile.TemporaryDirectory() as d:
    root=Path(d)
    tasks=json.loads(subprocess.check_output([runtime,'fixture',d]))
    def read(folder):
        return {str(p.relative_to(folder)):p.read_text() for p in folder.rglob('*') if p.suffix in ('.md','.py') and '.git' not in p.parts}
    for t in tasks:
        t['files']=read(root/t['id'])
        if t['id']=='receipt':t['after']='checkout'
    def test():
        inp=root/'in.json'
        inp.write_text(json.dumps(dict(base=read(root/'Parcel'),tasks=tasks)))
        return json.loads(subprocess.check_output([runtime,'integration',str(inp)]))
    a=test()
    assert all(t['ok'] for t in a['checks'].values()) and a['checks']['receipt']['wave']==2
    assert set(a['pair'])=={'shipping','export'} and not a['ok']
    print('PASS five individual checks, combined shipping and export conflict detected')
    tasks[4]['files']['tests/test_export.py']=tasks[4]['files']['tests/test_export.py'].replace(', 5000)',', 5450)')
    tasks[4]['after']='shipping'
    assert test()['ok']
    print('PASS after updated expectation and shipping dependency')
    tasks[1]['files']['src/shipping.py']='this = 9\n'
    tasks[1]['after']='shipping'
    assert 'Conflicts' in test()['checks']['retries']['log']
    print('PASS conflicting dependent blocked')
    import concurrent.futures,time
    report=root/'tasks.json'
    report.write_text(json.dumps([dict(folder=t['id'],changed=[]) for t in tasks]))
    def call(i,*args):
        return subprocess.run([str(root/tasks[i]['id']/'task-status'),*args],cwd=root/tasks[i]['id'],capture_output=True,timeout=5)
    with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
        results=list(pool.map(lambda i:call(i,'claim','src/common.py','src/task%d.py'%i),range(5)))
    assert sorted(x.returncode for x in results)==[0,2,2,2,2],results
    won=next(i for i,x in enumerate(results) if x.returncode==0)
    other=(won+1)%5
    def claims():return json.loads((root/'claims.json').read_text())
    assert not call(other,'release').returncode and len(claims())==2
    assert not call(won,'release').returncode and claims()=={}
    assert not call(other,'claim','src/common.py').returncode
    print("PASS five concurrent claims, one winner, no partial claims, release limited to owner")
    data=json.loads(report.read_text())
    data[won]['run']='00000000-0000-0000-0000-000000000001'
    report.write_text(json.dumps(data))
    result=call(won,'claim','src/common.py')
    assert result.returncode==0 and len(result.stdout.splitlines())==3
    print('PASS independent run sees only its own claims and tasks')
    import os
    os.utime(report,(time.time()-15,)*2)
    assert call(won,'claim','src/old.py').returncode!=0
    print("PASS stale report refused")
