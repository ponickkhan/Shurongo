"""Run after building the parser and Gate. Runtime cases use offline, disposable containers."""
import unittest
import os
import json
import subprocess
import tempfile
from pathlib import Path
import sys
app=Path(__file__).resolve().parent.parent/'build/Shurongo Workspace Preview.app/Contents/Resources'
if os.getenv('STUDIO_TEST_APP'):
    app=Path(os.environ['STUDIO_TEST_APP']).resolve()/'Contents/Resources'
runtime=app.parent/'MacOS/studio-runtime'
def invoke(args,payload):
    with tempfile.TemporaryDirectory() as tmp:
        name=Path(tmp)/'request.json'
        name.write_text(json.dumps(payload))
        return json.loads(subprocess.check_output([runtime,*args,name]))
def index(job): return invoke(['indexer'],job)
def run_tests(source):return invoke(['runner','managed'],dict(files=source))
sample={
    'src/Order.php':r'<?php namespace Store; final class Order { public static function total(int $n):int {return $n*2;} }',
    'checkout.php':r"""<?php use Store\Order; require __DIR__ . '/src/Order.php'; function total($n) {return Order::total($n);}""",
    'checkout.test.php':"""<?php require 'checkout.php'; assert(total(4)===8);""",
    'index.html':'''<!doctype html><main id="cart"><link rel="stylesheet" href="./style.css">
    <script type="module" src="app.mjs"></script><script>const cart = 1</script></main>''',
    'style.css':'@import "base.css"; @media (min-width:400px) { .cart {color:red} }',
    'base.css':':root { --shade: blue; }',
    'app.mjs':'export { total } from "./price.mjs";',
    'price.mjs':'export const total = n => 2*n;',
    'price.test.mjs':'''import test from "node:test"; import assert from "node:assert/strict";
    import { total } from "./app.mjs"; test("total",()=>assert.equal(total(4),8))'''
}
class Web(unittest.TestCase):
    def test_map(self):
        data=index(dict(source=sample,goal='cart',paths=['index.html']))
        rows=data['entries']
        self.assertTrue(all(row['kind'].endswith(' AST') for row in rows.values()),rows)
        self.assertEqual(rows['checkout.php']['deps'],['src/Order.php'])
        self.assertEqual(rows['app.mjs']['deps'],['price.mjs'])
        self.assertEqual(rows['style.css']['deps'],['base.css'])
        self.assertEqual(rows['index.html']['deps'],['app.mjs','style.css'])
        self.assertIn('1 method total',rows['src/Order.php']['symbols'])
        self.assertIn('2 binding cart',rows['index.html']['symbols'])
        self.assertIn('1 selector .cart',rows['style.css']['symbols'])
        self.assertIn('1 binding total',rows['price.mjs']['symbols'])
        changed={**sample,'app.mjs':'const x=0'}
        self.assertEqual(index(dict(source=changed,goal='',previous=rows))['entries']['app.mjs']['deps'],[])
    def test_static_scope(self):
        result=run_tests({'index.html':'<p>Hi</p>', 'main.css':'p { color: blue }'})
        self.assertTrue(result['ok'], result)
        self.assertEqual(result['scope'],dict(staticFiles=2,webTestFiles=0,pythonTests=0))
        self.assertIn('Static web checks only',result['log'])
    def test_errors(self):
        for name,source in [('a.js','let b = ;'),('a.php','<?php function ( {'),('a.css','body { color: red'),('a.css','body {color: bogus}'),('a.html','<div><span></div>'),('a.html','<script>const x=</script>')]:
            with self.subTest(name=name,source=source):
                result=run_tests({name:source})
                self.assertFalse(result['ok'])
                self.assertIn(name,result['log'])
    @unittest.skipUnless(os.getenv('STUDIO_DOCKER_CHECKS'),'needs Docker')
    def test_runtime(self):
        result=run_tests(sample)
        self.assertTrue(result['ok'],result)
        self.assertEqual(result['scope'],dict(staticFiles=len(sample),webTestFiles=2,pythonTests=0))
        self.assertIn('Web test files passed: 2',result['log'])
        for p in ['price.mjs','src/Order.php']:
            bad={**sample,p:sample[p].replace('2','3')}
            res=run_tests(bad)
            self.assertFalse(res['ok'],res)
            self.assertIn('assert',res['log'].lower())
        mixed=run_tests({**sample,'test_bad.py':'import unittest\nclass T(unittest.TestCase):\n def test_no(self):self.fail("must fail")'})
        self.assertFalse(mixed['ok'])
        self.assertEqual(mixed['scope'],dict(staticFiles=len(sample),webTestFiles=2,pythonTests=1))
        self.assertIn('must fail',mixed['log'])
    @unittest.skipUnless(os.getenv('STUDIO_DOCKER_CHECKS'),'needs Docker')
    def test_combination(self):
        changes={**sample,'price.mjs':sample['price.mjs'].replace('2','3'),'price.test.mjs':sample['price.test.mjs'].replace('8','12')}
        with tempfile.TemporaryDirectory() as tmp:
            job=Path(tmp)/'input'
            job.write_text(json.dumps(dict(base=sample,tasks=[dict(id='task',files=changes,parents=[])])))
            output=json.loads(subprocess.check_output([runtime,'integration',str(job)]))
            self.assertTrue(output['checks']['task']['ok'],output)
            self.assertFalse(output['regression']['ok'])
            self.assertFalse(output['ok'])
if __name__=='__main__':unittest.main()
