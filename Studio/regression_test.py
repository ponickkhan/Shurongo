"""A branch passes by weakening its own test. The original must still catch it."""
import json, os, pathlib, subprocess, sys, tempfile

original={'value.py':'value = 1\n', 'tests/test_value.py':'''import unittest
from value import value
class Test(unittest.TestCase):
    def test_value(self): self.assertEqual(value, 1)
'''}
edit={'value.py':'value = 2\n','tests/test_value.py':original['tests/test_value.py'].replace('value, 1','value, 2')}
with tempfile.TemporaryDirectory() as folder:
    payload=pathlib.Path(folder)/'payload.json'
    payload.write_text(json.dumps({'base':original,'tasks':[{'id':'changed-test','files':edit}]}))
    result=json.loads(subprocess.check_output([os.environ['SHURONGO_STUDIO_RUNTIME'],'integration',str(payload)]))
    assert result['checks']['changed-test']['ok'] and result['checks']['changed-test']['tests']==1
    assert not result['ok'] and not result['regression']['ok'] and '2 != 1' in result['regression']['log']
    print('PASS changed test passes, original fails, approval blocked by regression')
