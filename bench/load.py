from locust import FastHttpUser
from locust.env import Environment
from gevent import sleep, spawn, joinall
from gevent.queue import Queue
from datetime import datetime, timezone
from time import monotonic, time_ns
from math import ceil
import csv, json, os, sys

rate, seconds = map(int, sys.argv[1:3])
target = os.getenv("TARGET", "http://host.docker.internal:8080")
run = str(time_ns())
env = Environment()
runner = env.create_local_runner()

class Client(FastHttpUser):
    host = target
    network_timeout = 4
    connection_timeout = 2
    max_retries = 0

clients = Queue()
for _ in range(96):
    clients.put(Client(env))
probe = Client(env)
assert probe.client.get("/readyz").status_code == 200
records, checks = [], []

def post(i, start, warm):
    client = clients.get()
    try:
        device = "load_" + run + "_" + str(i % 256)
        data = dict(device_id=device, timestamp=datetime.now(timezone.utc).isoformat(),
                    cpu=30 + i % 40, rps=500 + i % 31)
        before = monotonic()
        with client.client.post("/analyze", json=data, catch_response=True) as resp:
            status = resp.status_code
            if status == 200 and resp.json().get("device_id") != device:
                status = -1
                resp.failure("device mismatch")
        end = monotonic()
        if not warm:
            records.append((i, before-start, end-start, status, (end-before)*1000))
    except Exception as exc:
        print("request error", str(exc)[:120], flush=True)
        if not warm:
            records.append((i, monotonic()-start, monotonic()-start, -2, 0))
    finally:
        clients.put(client)

def health(start):
    for i in range(seconds):
        sleep(max(0,start+i-monotonic()))
        t=monotonic()
        try:
            status=probe.client.get("/readyz").status_code
        except Exception:
            status=0
        checks.append((i,t-start,status,1000*(monotonic()-t)))

def drive(duration, warm):
    start=monotonic()
    jobs=[] if warm else [spawn(health,start)]
    for i in range(rate*duration):
        due=start+i/rate
        if due>monotonic():
            sleep(due-monotonic())
        jobs.append(spawn(post,i,start,warm))
        if i%10==9:
            sleep(0.00001)
        if i and i%(rate*30)==0:
            print("elapsed %.2fs, responses %d" % (monotonic()-start,len(records)),flush=True)
        if i%1000==999:
            jobs=[j for j in jobs if not j.ready()]
    joinall(jobs,raise_error=True)
    sleep(max(0,start+duration-monotonic()))
    return monotonic()-start

print("Warmup 30s",flush=True)
drive(30,True)
env.stats.reset_all()
started=datetime.now(timezone.utc).isoformat()
print("Start",started,rate,seconds,flush=True)
elapsed=drive(seconds,False)
for filename, header, rows in [
    ("requests",["id","sent_s","done_s","status","latency_ms"],records),
    ("readiness",["second","sent_s","status","latency_ms"],checks)]:
    with open("/out/"+filename+".csv","w",newline="") as f:
        writer=csv.writer(f)
        writer.writerow(header)
        writer.writerows(rows)

def pct(xs,p):
    return xs[ceil(len(xs)*p)-1] if xs else None
ok=sorted(r[4] for r in records if r[3]==200)
stats=env.stats.get("/analyze","POST")
lag=sorted((r[1]-r[0]/rate)*1000 for r in records)
with open("/out/seconds.csv","w",newline="") as f:
    w=csv.writer(f)
    w.writerow(["second","sent","completed_ok"])
    from collections import Counter
    sent=Counter(int(r[1]) for r in records)
    done=Counter(int(r[2]) for r in records if r[3]==200)
    for i in range(ceil(elapsed)):
        w.writerow([i,sent[i],done[i]])
summary=dict(start_utc=started,target=target,devices=256,rate=rate,seconds=seconds,
    max_ms=max(ok,default=None),lag95_ms=pct(lag,.95),lag_max_ms=max(lag),
    first60_rps=sum(done[i] for i in range(60))/60 if seconds>=60 else None,
    elapsed=elapsed,attempts=len(records),success=len(ok),rps=len(ok)/elapsed,
    errors=len(records)-len(ok),mean_ms=sum(ok)/max(len(ok),1),
    p50_ms=pct(ok,.5),p95_ms=pct(ok,.95),p99_ms=pct(ok,.99),
    probes=len(checks),availability_pct=100*sum(c[2]==200 for c in checks)/seconds,
    locust_posts=stats.num_requests,locust_failures=stats.num_failures)
print(json.dumps(summary,indent=2),flush=True)
with open("/out/summary.json","w") as f:
    json.dump(summary,f,indent=2)
runner.quit()
assert len(records)==rate*seconds and len(checks)==seconds
