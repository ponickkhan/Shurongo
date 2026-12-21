"""Disposable rules tests. Only ever contact the local Firestore emulator."""
import base64
import http.client
import json
from pathlib import Path
import sys
import time

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Tools'))
import firebase_dashboard as dashboard

project = 'demo-shurongo'
parent = f'projects/{project}/databases/(default)/documents'
now = int(time.time())
day = now//86400
port = int(sys.argv[1])


def jwt(uid, provider='anonymous',verified=False):
    # Emulator-only synthetic Firebase identities.
    def part(data):
        return base64.urlsafe_b64encode(json.dumps(data).encode()).decode().rstrip('=')
    return part({'alg':'none','typ':'JWT'})+'.'+part({
        'sub':uid, 'user_id':uid, 'iat':now, 'exp':now+3600, 'auth_time':now, 'aud':project,
        'iss':'https://securetoken.google.com/'+project,'email_verified':verified,
        'firebase':{'sign_in_provider':provider,'identities':{}}})+'.'


def call(path,auth,body=None,code=200,method=None):
    conn = http.client.HTTPConnection('127.0.0.1',port,timeout=15)
    headers = {'Content-Type':'application/json'}
    if auth:
        headers['Authorization']='Bearer '+auth
    try:
        conn.request(method or ('GET' if body is None else 'POST'),'/v1/'+parent+path,
                     json.dumps(body) if body is not None else None,headers)
        result=conn.getresponse()
        data=result.read()
        assert result.status==code,(path,result.status,code,data[:350])
        return json.loads(data) if data else None
    finally:
        conn.close()


def write(user,auth,joined,flags=(),code=200,extra=None):
    fields={field:{'integerValue':str(joined)} for field in ['joined',*flags]}
    fields.update(extra or {})
    doc={'name':parent+'/shurongoPilotV1/'+user,'fields':fields}
    return call(':commit',auth,{'writes':[{'update':doc}]},code)


alice=jwt('alice')
bob=jwt('bob')
normal=jwt('alice','password',True)
write('alice',None,day,code=403)
write('alice',normal,day,code=403)
write('alice',bob,day,code=403)
write('alice',alice,day+1,code=403)
write('alice',alice,day,['week7','day7'],403)
write('alice',alice,day-29,['week30'],403)
write('alice',alice,day,code=403,extra={'prompt':{'stringValue':'private'}})
write('alice',alice,day,['agentResult'],403)
write('alice',alice,day,['both'],403)
write('alice',alice,day,['connected','triedAgents'],403)
write('alice',alice,day-40,code=403,extra={'connected':{'integerValue':'1'}})
write('alice',alice,day-40)
write('alice',alice,day-40,['connected'])
write('alice',alice,day-40,code=403)
write('alice',alice,day-42,['connected'],403)
flags=['connected','triedAgents','both','agentResult','day7','week7','week30','day30']
write('alice',alice,day-40,flags)
write('alice',alice,day-40,flags)
write('bob',bob,day-8,['triedAgents','week7'])
write('recent',jwt('recent'),day)
print('PASS anonymous ownership, flags, duplicate writes, timing and stale updates')
for token in [None,normal,bob,alice]:
    call('/shurongoPilotV1/alice',token,code=403)
    call('/shurongoPilotV1',token,code=403)
    call(':runAggregationQuery',token,dashboard.count_request('joined',day),403)
call('/shurongoPilotV1/alice',alice,code=403,method='DELETE')
call('/shurongoBackups/alice',alice,code=403)
backup={'fields':{'encrypted':{'bytesValue':base64.b64encode(bytes(64)).decode()}}}
call('/shurongoBackups/alice',alice,backup,403,method='PATCH')
call('/shurongoBackups/alice',normal,backup,method='PATCH')
call('/shurongoBackups/alice',normal)
call('/shurongoBackups/alice',jwt('bob','password',True),code=403)
print('PASS private aggregation and backup isolation')
rows=dashboard.summarize(lambda body:call(':runAggregationQuery','owner',body),day)
assert [(n,d) for _,n,d in rows]==[(3,3),(1,3),(2,3),(1,3),(1,3),(1,2),(1,1),(1,1),(1,1)],rows
print('PASS dashboard totals and eligible denominators from the emulator')

if len(sys.argv) == 3:
    from usage import dashboard as render
    preview = render(rows,True,day).replace('50 simulated participants','3 simulated participants · Firestore emulator')
    Path(sys.argv[2]).write_text(preview,encoding='utf-8')
