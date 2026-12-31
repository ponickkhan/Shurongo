"""Exercise the real temporary Git assembly without a provider account."""
import json, tempfile, subprocess, unittest, sys
from pathlib import Path
from web_test import index,runtime
base={'a.py':'a = 1\n','b.py':'b = 2\n','x.py':'from a import a\n'}
a={**base,'a.py':'a = 3\n'}
b={**base,'b.py':'b = 4\n'}
ab={**a,'b.py':b['b.py']}
def item(key,files,parents=(),before=None):
    return dict(id=key,files=files,parents=parents,**({'inherited':before} if before else {}))
def combine(*tasks):
    with tempfile.TemporaryDirectory() as d:
        file=Path(d)/'test'
        file.write_text(json.dumps(dict(base=base,tasks=tasks,assemble=True)))
        return subprocess.run([runtime,'integration',str(file)],capture_output=True,text=True)
class Tests(unittest.TestCase):
    def test_diamond_and_shared_file(self):
        c={**ab,'a.py':'a = 6\n'}
        child={**c,'d.py':'from a import a\nfrom b import b'}
        r=combine(item('d',child,['c','a'],c),item('b',b),item('c',c,['a','b'],ab),item('a',a))
        self.assertEqual(json.loads(r.stdout)['files'],child)
    def test_stale(self):
        result=combine(item('a',a),item('c',ab,['a'],base))
        self.assertIn('Upstream changed',json.loads(result.stdout)['error'])
    def test_cycle(self):
        self.assertIn('cyclic',json.loads(combine(item('a',a,['b']),item('b',b,['a'])).stdout)['error'])
    def test_conflict(self):
        r=combine(item('a',a),item('other',{**a,'a.py':'a = 55'}))
        self.assertIn('a.py',json.loads(r.stdout)['error'])
    def test_index(self):
        source={**base,'test.py':'from x import x','project.ts':'export interface Sample {}','file.ts':'import {Sample} from "./project"','AGENTS.md':'rules'}
        info=index(dict(source=source,goal='sample',paths=['x.py']))
        self.assertEqual(info['entries']['x.py']['deps'],['a.py'])
        self.assertEqual(info['entries']['file.ts']['deps'],['project.ts'])
        self.assertEqual(set(info['context']),{'a.py','x.py','test.py'})
        self.assertEqual(info['rules'],{'AGENTS.md':'rules'})
        nxt=index(dict(previous=info['entries'],source={**source,'a.py':'def a(x):pass'},goal='a'))
        self.assertIn('def a(x)',nxt['entries']['a.py']['symbols'][0])
if __name__=='__main__':unittest.main()
