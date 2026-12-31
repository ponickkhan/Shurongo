"""Offline example workers. No model calls. Each adds a feature and a focused test."""
import sys, time
from pathlib import Path
index=int(sys.argv[1])
attempt=int(sys.argv[2])
name,expr,value=[
    ('tax','amount // 5',200),
    ('discount','min(amount, 200)',200),
    ('delivery','450 if amount < 6000 else 0',450),
    ('refund','max(0, amount - 150)',850),
    ('points','amount // 100',10)
][index]
if attempt==1 and index==4:
    expr='amount // 10'
time.sleep(0.55+0.24*index)
p=Path('src')/(name+'.py')
if attempt>1 and (p.read_text()!='def '+name+'(amount):\n    return amount // 10\n' or '100 != 10' not in sys.argv[3]):
    raise SystemExit('Expected the points failure and unchanged source')
with p.open('x' if attempt==1 else 'w') as file:
    file.write('def '+name+'(amount):\n    return '+expr+'\n')
if attempt==1:
    with (Path('tests')/('test_'+name+'.py')).open('x') as file:
        file.write(f'import unittest\nfrom src.{name} import {name}\n\nclass Test{index}(unittest.TestCase):\n    def test_order(self):\n        self.assertEqual({name}(1000), {value})\n')
