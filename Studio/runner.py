"""Launch only short-lived local Studio resources. Never mount a host directory."""
import runpy, json, os, re, secrets, subprocess, sys, time
from pathlib import Path

here=Path(__file__).resolve().parent
indexer=runpy.run_path(str(here/'indexer.py'))
web_entry=here/'studio-check.cjs' if here.name=='Resources' else here/'Web/check.cjs'
gate=here.parent/'MacOS'/'studio-gate' if here.name=='Resources' else here/'studio-gate'
docker=['/usr/local/bin/docker','--host','unix:///var/run/docker.sock']
image='python:3.12-slim'
environment=dict(PATH='/usr/bin:/bin:/usr/local/bin', HOME='/var/empty',DOCKER_CONFIG='/var/empty')
def command(args,timeout=12,check=True,**kwargs):
    return subprocess.run(args,cwd='/',env=environment,timeout=timeout,check=check,capture_output=True,**kwargs)
def attached(container,payload,timeout):
    """Drain output continually while keeping only the last 64 KiB on the Mac."""
    import tempfile, threading
    argv=docker+['start','-ai',container]
    with tempfile.TemporaryFile() as data:
        data.write(json.dumps(payload).encode())
        data.seek(0)
        with subprocess.Popen(argv,cwd='/',env=environment,stdin=data,stdout=subprocess.PIPE,stderr=subprocess.STDOUT) as proc:
            tail=bytearray()
            def drain():
                for chunk in iter(lambda:proc.stdout.read(16384),b''):
                    tail.extend(chunk)
                    del tail[:-65536]
            reader=threading.Thread(target=drain,daemon=True)
            reader.start()
            try:
                proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
                raise
            finally:
                reader.join()
            return subprocess.CompletedProcess(argv,proc.returncode,bytes(tail),b'')

def imageID(image=image):
    value=command(docker+['image','inspect','--format','{{.Id}}',image]).stdout.decode().strip()
    if not re.fullmatch('sha256:[a-f0-9]{64}',value):raise ValueError('Image unavailable')
    return value

test_runner=r'''
import json,os,pathlib,resource,sys,unittest
resource.setrlimit(resource.RLIMIT_CPU,(8,9))
for name,body in json.load(sys.stdin).items():
    path=pathlib.Path(name)
    if path.is_absolute() or '..' in path.parts: raise ValueError('invalid path')
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(body)
sys.path.insert(0,os.getcwd())
sys.path.append(os.path.abspath("src"))
suite=unittest.TestSuite()
# Collect package tests and standalone suites without importing code on the host.
seen=set()
def collect(group):
    for case in group:
        if isinstance(case,unittest.TestSuite):collect(case)
        elif case.id() not in seen:
            seen.add(case.id())
            suite.addTest(case)
for start in ["."] + [n for n in ("tests","test") if pathlib.Path(n).is_dir() and not pathlib.Path(n,"__init__.py").exists()]:
    for pattern in ("test*.py","*_test.py"):
        collect(unittest.TestLoader().discover(start,pattern=pattern))
result=unittest.TextTestRunner(verbosity=2).run(suite)
sys.exit(0 if result.testsRun and result.wasSuccessful() else 1)
'''
class Runner:
    def __init__(self,service=False,web=False):
        self.web=web
        self.service=service
        self.token=secrets.token_hex(32)
        self.image=imageID('shurongo-studio-web:1' if web else image)
    def __enter__(self):
        name="shurongo-check-"+self.token[:18]
        args=['create','--pull=never','--name',name,'--label','shurongo.studio.run='+self.token,
              '--network=none','--read-only','--cap-drop=ALL','--security-opt=no-new-privileges',
              '--memory=256m','--cpus=1','--pids-limit=48','--log-driver=none',
              '--tmpfs','/work:rw,noexec,nosuid,nodev,size=32m,mode=1777',
              '--user=65534:65534','--workdir=/work','-i']
        if self.web:args+=['--entrypoint=/usr/local/bin/node',self.image,'-e',web_entry.read_text()]
        else:args+=['--entrypoint=python',self.image,'-I','-B']
        if self.service:args+=['-m','http.server','8090','--bind','127.0.0.1']
        elif not self.web:args+=['-c',test_runner]
        self.id=command(docker+args).stdout.decode().strip()
        if not re.fullmatch('[0-9a-f]{64}',self.id):raise ValueError("Missing Docker ID")
        try:self.verify('prepare')
        except Exception:
            self.remove()
            raise
        return self
    def verify(self,phase,requested=None):
        raw=command([str(gate),self.id,self.image[7:],self.token,phase,requested or self.id])
        return json.loads(raw.stdout)
    def remove(self):
        command(docker+['rm','--force',self.id])
        if command(docker+['ps','-aq','--no-trunc','--filter','id='+self.id]).stdout.strip():raise ValueError('Cleanup incomplete')
    def __exit__(self,*_):self.remove()
    def probe(self):
        state=self.verify('ready')
        for _ in range(8):
            check=command(docker+['exec',self.id,'python','-I','-B','-c',
                'import http.client as h;c=h.HTTPConnection("127.0.0.1",8090,timeout=1);c.request("GET","/");print(c.getresponse().status)'],check=False)
            if check.stdout.strip()==b'200':return state['started']
            time.sleep(0.15)
        raise ValueError('Readiness check failed')
def recovery():
    started=time.monotonic()
    with Runner(True) as instance:
        blocked=command([str(gate),instance.id,instance.image[7:],instance.token,'prepare','0'*64],check=False)
        if blocked.returncode!=4:raise ValueError("Different target allowed")
        command(docker+['start',instance.id])
        before=instance.probe()
        command(docker+['restart','--time=1',instance.id])
        after=instance.probe()
        if before==after:raise ValueError("Start timestamp did not change")
    return dict(ready=True,elapsed=round(time.monotonic()-started,2),image=instance.image[7:19],container=instance.id[:12],before=before,after=after)

def run_python(src):
    started=time.monotonic()
    with Runner() as instance:
        # Only the tracked snapshot is streamed to the disposable process.
        result=attached(instance.id,src,22)
        state=instance.verify('complete')
        log=(result.stdout+result.stderr).decode(errors='replace')
        size=re.search(r'^Ran (\d+) tests? in ',log,re.M)
        return dict(ok=result.returncode==0 and state['exit']=='0' and size is not None,
            scope=dict(staticFiles=0,webTestFiles=0,pythonTests=int(size[1]) if size else 0),
            log=log[-8000:],tests=int(size[1]) if size else 0,elapsed=round(time.monotonic()-started,2),image=instance.image[7:19],container=instance.id[:12])

def is_test(name):
    f=Path(name)
    if set(f.parts[:-1]) & {'tests','test'}:return True
    if f.suffix=='.py':return f.name.startswith('test') or f.name.endswith('_test.py')
    return bool(re.search(r'(?:(?:^test|\.test|\.spec|_test)\.(?:[cm]?js|php)|Test\.php)$',f.name))

def web_test(name):
    f=Path(name)
    return f.suffix in {'.php','.js','.cjs','.mjs'} and is_test(name) and (
        is_test(f.name) or f.name.startswith(('test_', 'test-')) or 'test' in f.parts[:-1] and f.suffix!='.php')

def run_tests(src):
    started=time.monotonic()
    scope=dict(staticFiles=0,webTestFiles=0,pythonTests=0)
    def result(ok,log,count=0,instance=None):
        return dict(ok=ok,log=log[-8000:],tests=count,scope=scope,elapsed=round(time.monotonic()-started,2),
                    image=instance.image[7:19] if instance else None,container=instance.id[:12] if instance else None)
    web=indexer['web_files'](src)
    if not web:return run_python(src)
    try:
        entries=indexer['web_index'](web)
    except (OSError,subprocess.SubprocessError,ValueError):
        return result(False,'Web parser unavailable or timed out. Rebuild Studio and retry.')
    scope['staticFiles']=len(entries)
    errors=[p+' · '+err for p,row in entries.items() for err in row['errors']]
    log='\n'.join('%s · %s'%(kind,sum(row['kind']==kind for row in entries.values()))
                  for kind in sorted({r['kind'] for r in entries.values()}))
    if errors:return result(False,log+'\n'+'\n'.join(errors))
    count=len(entries)
    tests=sorted(p for p in web if web_test(p))
    instance=None
    if tests or any(p.lower().endswith(('.php','.phtml')) for p in web):
        try:
            with Runner(web=True) as instance:
                run=attached(instance.id,dict(source=src,tests=tests),22)
                state=instance.verify('complete')
                log+='\n'+run.stdout.decode(errors='replace')
                if run.returncode!=0 or state['exit']!='0':return result(False,log,count,instance)
                scope['webTestFiles']=len(tests)
                count+=len(tests)
        except (OSError,subprocess.SubprocessError,ValueError):
            return result(False,log+'\nWeb checks could not complete. Check Docker, the shurongo-studio-web:1 image and the time limit.')
    if not tests:log+='\nStatic web checks only. No standalone web tests found.'
    else:log+='\nWeb test files passed: '+str(len(tests))
    if any(p.endswith('.py') and is_test(p) for p in src):
        check=run_python(src)
        log+='\n'+check['log']
        scope['pythonTests']=check['scope']['pythonTests']
        return dict(check,scope=scope,log=log[-8000:],tests=count+check['tests'],elapsed=round(time.monotonic()-started,2))

    return result(True,log,count,instance)

if __name__=='__main__':
    if sys.argv[1]=='rehearse':print(json.dumps(recovery()))
    elif sys.argv[1]=='verify':
        check=run_tests({'tests/test_isolation.py':"""import unittest, pathlib, os
class Check(unittest.TestCase):
 def test_bounds(self):
    self.assertEqual(os.getuid(),65534)
    self.assertFalse(pathlib.Path('/var/run/docker.sock').exists())
    import errno,socket
    self.assertEqual(pathlib.Path('/proc/net/route').read_text().splitlines()[1:],[])
    with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sock:
        self.assertEqual(sock.connect_ex(('192.0.2.1', 12345)),errno.ENETUNREACH)
    self.assertFalse(pathlib.Path('/Users').exists())
    with self.assertRaises(OSError): pathlib.Path('/tmp/studio-check').write_text('test')
"""})
        print(check)
        assert check['ok']
        print(recovery())

if __name__=='__main__' and sys.argv[1]=='managed':
    payload=json.loads(Path(sys.argv[2]).read_text())
    if not payload.get('command'):print(json.dumps(run_tests(payload['files'])))
    else:
        # Only the disposable container receives the command. Never run it on the host.
        with Runner() as instance:
            body=json.dumps({'files':payload['files'],'cmd':payload['command']})
            script="""import sys,json,os,pathlib
r=json.load(sys.stdin)
for path,text in r['files'].items():
 p=pathlib.Path(path)
 if p.is_absolute() or '..' in p.parts:raise ValueError()
 p.parent.mkdir(exist_ok=True,parents=True)
 p.write_text(text)
os.execl('/bin/sh','sh','-c',r['cmd'])
"""
            # The container's entrypoint is fixed. Supply the payload as a one-shot test fixture.
            shim="import unittest,subprocess,sys\nclass Job(unittest.TestCase):\n def test_command(self):\n  p=subprocess.run([sys.executable,'-I','-c',"+repr(script)+"],input="+repr(body)+",text=True,timeout=10)\n  self.assertEqual(p.returncode,0)\n"
            result=attached(instance.id,{'tests/test_job.py':shim},20)
            state=instance.verify('complete')
            print(json.dumps(dict(ok=result.returncode==0 and state['exit']=='0',log=(result.stdout+result.stderr)[-6000:].decode(errors='replace'))))
