"""Deterministic tests with isolated in-memory state, no network or crontab writes."""
from pathlib import Path
import importlib.util
import json
from unittest.mock import patch, Mock
import http.client

spec = importlib.util.spec_from_file_location("watch", Path(__file__).resolve().parents[1]/"Tools/ServerWatch.py")
watch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(watch)

config = dict(interval=60, failures=2, refs=dict(keys="absent", accounts="a"*64),
              limits=dict(cpu=85), minutes=1,
              routes={"Webhook": dict(kind="Webhook", endpoint="https://example.invalid/check",
                                      token="", label="", filters=["keys", "cpu"])})
watch.check_config(config)
state = dict(config=config, active=[], missing=[], since={}, last=0, queue=[], sent=0)
clean = ("S1 0 0 0 0 640 "+"a"*64+" absent").split()
risk = ("S1 2 0 0 0 640 "+"a"*64+" "+"b"*64).split()
events = watch.evaluate(state, watch.security(risk, config), dict(cpu=85), 100)
assert sorted(e[0] for e in events)==["failedSSH", "keys"]
assert not watch.evaluate(state, watch.security(risk, config), dict(cpu=85), 110)
assert watch.evaluate(state, watch.security([], config), {}, 170)[0][0]=="coverage"
assert not watch.evaluate(state, watch.security(risk, config), dict(cpu=90), 230)
assert watch.evaluate(state, watch.security(risk, config), dict(cpu=90), 290)[0][0]=="cpu"
assert "below" in watch.evaluate(state, watch.security(clean, config), dict(cpu=50), 350)[0][1]
assert not state["active"] and config["refs"]["keys"]=="absent"
print("PASS server watch baseline comparison, coverage gaps, duration, deduplication and recovery")

watch.enqueue(state, events, 400)
assert len(state["queue"])==1 and state["queue"][0]["events"]==[["keys","SSH key changes"]]
saves=[]
def save():
    saves.append(json.dumps(state))
with patch.object(watch.http.client, "HTTPSConnection") as create:
    client=create.return_value
    backoff=Mock(status=503)
    backoff.getheader.return_value="120"
    client.getresponse.side_effect=[backoff, http.client.RemoteDisconnected()]
    watch.deliver(state,save,400)
    assert json.loads(saves[0])["queue"][0]["review"]
    state=json.loads(saves[-1])
    watch.deliver(state,save,519)
    assert client.request.call_count==1
    watch.deliver(state,save,520)
    assert state["queue"][0]["review"]
    state=json.loads(saves[-1])
    watch.deliver(state,save,600)
    assert client.request.call_count==2
    a,b=client.request.call_args_list
    assert a==b and a.args[3]["Idempotency-Key"]
    client.getresponse.side_effect=None
    client.getresponse.return_value=Mock(status=302)
    assert watch.notify(config["routes"]["Webhook"],state["queue"][0])[0]=="review"
    assert client.request.call_count==3
print("PASS server delivery filters, crash recovery, retry timing, stable IDs, lost reply and redirect refusal")

with patch.object(watch, "schedule", return_value=b"concurrent edit\n"), patch.object(watch.subprocess,"run") as run:
    try:
        watch.replace_schedule(b"old\n",b"new\n")
        raise AssertionError()
    except watch.Problem as exc:
        assert str(exc)=="conflict" and not run.called
print("PASS server scheduler conflict leaves unrelated edits intact")

external = dict(endpoint=dict(host="billing.example.invalid", port=2222), interval=60, failures=2,
                routes={"Webhook":dict(kind="Webhook", endpoint="https://alerts.invalid/receive",
                                       label="Billing",token="",filters=["unreachable","available"])})
watch.check_config(external)
assert watch.sample_due(external, 130, 181)
assert not watch.sample_due(external, 130, 179)
assert not watch.sample_due(dict(external,interval=300), 130, 419)
assert watch.sample_due(dict(external,interval=300), 130, 420)
print("PASS observer checks stay on schedule after a delayed cron run")
sample=dict(last=0,config=external,queue=[],sent=0)
assert not watch.availability(sample,True,60)
assert not watch.availability(sample,False,120)
assert not watch.availability(sample,True,180)
assert not watch.availability(sample,False,240)
assert not watch.availability(sample,False,420)  # Missing ticks interrupt the streak.
failure=watch.availability(sample,False,480)
assert len(failure)==1 and failure[0][0]=="unreachable" and sample["downSince"]==420
watch.enqueue(sample,failure,480)
sample=json.loads(json.dumps(sample))
assert not watch.availability(sample,False,540)
recovery=watch.availability(sample,True,600)
assert len(recovery)==1 and recovery[0][0]=="available" and not sample["downSince"]
watch.enqueue(sample,recovery,600)
assert not watch.availability(sample,True,660)
print("PASS external reachability threshold, one-off failure, schedule gap, restart, one incident and recovery")
# An ambiguous response also blocks later messages on that route. Other
# destinations must still receive their own alerts in order.
held=json.loads(json.dumps(sample))
held["queue"][0]["review"]=True
other=dict(held["queue"][0],kind="ntfy",review=False,id="other")
held["queue"].append(other)
held["config"]["routes"]["ntfy"]=dict(held["config"]["routes"]["Webhook"],kind="ntfy")
with patch.object(watch,"notify",return_value=("sent",0)) as notify:
    watch.deliver(held,lambda:None,720)
    assert notify.call_count==1 and notify.call_args.args[1]["id"]=="other"
    assert len(held["queue"])==2 and held["queue"][0]["review"]
    held["queue"][0]["review"]=False
    watch.deliver(held,lambda:None,780)
    watch.deliver(held,lambda:None,840)
    assert [c.args[1]["events"][0][0] for c in notify.call_args_list[1:]]==["unreachable","available"]
print("PASS ambiguous outage waits for review, independent destinations continue")
sample["queue"][0]["due"]=780
with patch.object(watch,"notify",return_value=("sent",0)) as notify:
    watch.deliver(sample,lambda:None,720)
    assert not notify.called
    watch.deliver(sample,lambda:None,780)
    watch.deliver(sample,lambda:None,840)
    assert [c.args[1]["events"][0][0] for c in notify.call_args_list]==["unreachable","available"]
    assert not sample["queue"] and sample["sent"]==2
print("PASS external alert retries keep outage before recovery")
with patch.object(watch.socket,"getaddrinfo",return_value=[
        (watch.socket.AF_INET,watch.socket.SOCK_STREAM,6,"",("127.0.0.1",2222)),
        (watch.socket.AF_INET,watch.socket.SOCK_STREAM,6,"",("169.254.169.254",2222))]), \
        patch.object(watch.socket,"socket") as sock:
    assert not watch.probe(external["endpoint"]) and not sock.called
print("PASS external checks skip loopback and link-local targets")

web=dict(url="https://api.example.invalid/ready",expected=0)
web_config=dict(external,endpoint=web)
watch.check_config(web_config)
for bad in ["ftp://example.invalid","https://user@example.invalid","https://site.invalid:0",
            "https://site.invalid/?q","https://site.invalid/#part","http://site.invalid//other",
            "https://site.invalid/%GH","http://site.invalid/\n"]:
    try:
        watch.check_config(dict(external,endpoint=dict(web,url=bad)))
        raise AssertionError(bad)
    except watch.Problem:
        pass
for code in (-1,199,300,False,"200"):
    try:
        watch.check_config(dict(external,endpoint=dict(web,expected=code)))
        raise AssertionError(code)
    except watch.Problem:
        pass
address=(watch.socket.AF_INET,watch.socket.SOCK_STREAM,6,("192.0.2.10",443))
with patch.object(watch,"remote_addresses",return_value=[address]), patch.object(watch.socket,"socket"), \
        patch.object(watch,"web_status",return_value=302) as request:
    assert watch.reading(web)==(False,"HTTP 302") and request.call_count==1
    request.return_value=204
    assert watch.reading(web)==(True,"HTTP 204")
    assert watch.reading(dict(web,expected=200))==(False,"HTTP 204")
    assert watch.reading(dict(web,expected=204))==(True,"HTTP 204")
    request.return_value=503
    assert watch.reading(web)==(False,"HTTP 503")
    request.side_effect=watch.ssl.SSLCertVerificationError()
    assert watch.reading(web)==(False,"Certificate verification failed")
    request.side_effect=watch.socket.timeout()
    assert watch.reading(web)==(False,"Timed out")
print("PASS web URL restrictions, expected status, redirect refusal, certificate failure and timeout")

sample=dict(last=0,config=web_config,queue=[],sent=0)
assert not watch.availability(sample,False,60,"HTTP 503")
failure=watch.availability(sample,False,120,"HTTP 503")
assert failure[0][0]=="unreachable" and "HTTP 503" in failure[0][1]
watch.enqueue(sample,failure,120)
sample=json.loads(json.dumps(sample))
assert not watch.availability(sample,False,180,"HTTP 503")
recovery=watch.availability(sample,True,240,"HTTP 200")
assert recovery[0][0]=="available" and "HTTP 200" in recovery[0][1]
watch.enqueue(sample,recovery,240)
assert "api.example.invalid" not in json.dumps(sample["queue"]) and len(sample["queue"])==2
print("PASS web incident reason, deduplication across restart, recovery and URL privacy")

# Exercise the real HTTP request path and TLS setup without network access.
with patch.object(watch.ssl,"create_default_context") as context, \
        patch.object(watch.http.client,"HTTPConnection") as create:
    raw=Mock()
    client=create.return_value
    response=client.getresponse.return_value.__enter__.return_value
    response.status=204
    assert watch.web_status(raw,watch.web_address(web),443)==204
    context.return_value.wrap_socket.assert_called_once_with(raw,server_hostname="api.example.invalid")
    assert client.sock is context.return_value.wrap_socket.return_value
    assert client.request.call_args.args==("GET","/ready")
    assert set(client.request.call_args.kwargs["headers"])=={"User-Agent","Connection","Cache-Control"}
    assert not response.read.called and client.close.called
    plain=watch.web_address(dict(web,url="http://site.example.invalid"))
    assert watch.web_status(raw,plain,80)==204 and client.sock is raw
    assert client.request.call_args.args==("GET","/") and context.call_count==1
print("PASS HTTPS hostname binding, plain HTTP, GET paths and no response body reads")
