"""Generate a private, point-in-time dashboard using only Firestore COUNT queries."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import urllib.request
import urllib.error
from usage import dashboard, today

ROOT = Path(__file__).resolve().parents[1]
COLLECTION = 'shurongoPilotV1'


class Direct(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def count_request(field, last_join, as_of=None):
    query = {'from':[{'collectionId':COLLECTION}], 'where':{'fieldFilter':{
        'field':{'fieldPath':field}, 'op':'LESS_THAN_OR_EQUAL', 'value':{'integerValue':str(last_join)}}}}
    body = {'structuredAggregationQuery':{'structuredQuery':query,
            'aggregations':[{'alias':'participants','count':{}}]}}
    if as_of:
        body['readTime'] = as_of
    return body


def fetch(project, token, body):
    path = 'https://firestore.googleapis.com/v1/projects/'+project+'/databases/(default)/documents:runAggregationQuery'
    request = urllib.request.Request(path, data=json.dumps(body).encode(),
        headers={'Content-Type':'application/json','Authorization':'Bearer '+token,
                 'X-Goog-User-Project':project})
    with urllib.request.build_opener(Direct()).open(request,timeout=20) as response:
        return json.load(response)


def summarize(call, now):
    def count(field, day, instant=None):
        answer = call(count_request(field, day, instant))
        results = [x for x in answer if 'result' in x]
        if len(results) != 1:
            raise ValueError('Incomplete aggregation')
        item = results[0]
        return int(item['result']['aggregateFields']['participants']['integerValue']),item['readTime']

    total, as_of = count('joined', now)
    # Same snapshot for every fraction, including when a new user joins mid-refresh.
    if not as_of:
        raise ValueError('No snapshot time')
    first = [('Connected via SSH','connected'),('Tried Agents','triedAgents'),
             ('Completed a tool request','agentResult'),('Connected and tried Agents','both')]
    retention = [('Day 7','day7',7),('Days 7–13','week7',13),('Day 30','day30',30),('Days 30–36','week30',36)]
    with ThreadPoolExecutor(max_workers=4) as pool:
        actions = [(name,pool.submit(count,field,now,as_of)) for name,field in first]
        visits = [(name,pool.submit(count,field,now-end-1,as_of),pool.submit(count,'joined',now-end-1,as_of))
                  for name,field,end in retention]
        rows = [('Opted in',total,total)]
        rows += [(name,n.result()[0],total) for name,n in actions]
        rows += [(name,n.result()[0],d.result()[0]) for name,n,d in visits]
    if any(not 0 <= n <= d <= total for _,n,d in rows):
        raise ValueError('Inconsistent pilot data')
    return rows


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project')
    args = parser.parse_args()
    project = args.project
    if not project:
        source = Path(os.getenv('SHURONGO_FIREBASE_PLIST', ROOT/'build/GoogleService-Info.plist'))
        installed = Path('/Applications/Shurongo.app/Contents/Info.plist')
        if source.is_file():
            info = plistlib.loads(source.read_bytes())
            if info.get('BUNDLE_ID') != 'local.shurongo.workspace':
                parser.error('Expected the Shurongo Apple client.')
            project = info.get('PROJECT_ID')
        elif not os.getenv('SHURONGO_FIREBASE_PLIST') and installed.is_file():
            info = plistlib.loads(installed.read_bytes())
            if info.get('CFBundleIdentifier') != 'local.shurongo.workspace':
                parser.error('Expected the installed Shurongo Apple client.')
            project = info.get('ShurongoProject')
    if not re.fullmatch('[a-z][a-z0-9-]{4,28}[a-z0-9]',project or ''):
        parser.error('Check the Firebase project ID.')
    try:
        token = subprocess.check_output(['gcloud','auth','print-access-token','--quiet'], text=True).strip()
        now = today()
        rows = summarize(lambda body: fetch(project,token,body), now)
    except (OSError,subprocess.CalledProcessError,ValueError,KeyError,TypeError):
        sys.exit('No dashboard generated. Check Google Cloud sign-in, project access and Firestore availability.')
    directory = ROOT/'build'/'private-dashboard'
    directory.mkdir(parents=True,exist_ok=True,mode=0o700)
    with tempfile.NamedTemporaryFile(mode='w',dir=directory,delete=False,encoding='utf-8') as out:
        out.write(dashboard(rows,False,now).replace('Opted-in reports','Firebase · '+project+' · private snapshot'))
    target = directory/'Pilot.html'
    os.replace(out.name,target)
    print(target)


if __name__ == '__main__':
    main()
