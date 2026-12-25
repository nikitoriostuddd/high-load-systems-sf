"""Locust HTTP comparison, two single-replica endpoints sharing one Redis."""
from locust import FastHttpUser
from locust.env import Environment
from gevent import sleep, spawn, joinall
from gevent.queue import Queue
from time import monotonic, time_ns
from math import ceil
import csv, json, os, sys
from collections import Counter

rate,seconds=map(int,sys.argv[1:3])
env=Environment()
runner=env.create_local_runner()
device='compare_'+str(time_ns())
path='/analyze?device_id='+device
class Client(FastHttpUser):
    host='http://127.0.0.1:8081'
    max_retries=0
probe=Client(env)
for i in range(51):
    data=dict(device_id=device,timestamp="2026-12-25T10:00:00Z",cpu=25,rps=500+(i%17)/17)
    r=probe.client.post('/analyze',json=data)
    assert r.status_code==200
expected=r.json()
assert expected['baseline_samples']==50
print(expected,flush=True)
with open('/out/event.json','w') as f: json.dump(expected,f)
def pct(v,p): return sorted(v)[ceil(p*len(v))-1]
for n,mode in enumerate(sys.argv[3:]):
    Client.host='http://127.0.0.1:'+('8081' if mode=='HIT' else '8082')
    pool=Queue()
    for _ in range(32): pool.put(Client(env))
    def get(i,start):
        client=pool.get()
        try:
            t=monotonic()
            r=client.client.get(path)
            end=monotonic()
            match=r.status_code==200 and r.json()==expected
            rows.append((i,t-start,end-start,r.status_code,r.headers.get('X-Cache'),r.headers.get('X-Cache-Layer','redis'),int(match),1000*(end-t)))
        finally: pool.put(client)
    for duration in [5,seconds]:
        rows=[]
        start=monotonic()
        jobs=[]
        for i in range(duration*rate):
            delay=start+i/rate-monotonic()
            if delay>0: sleep(delay)
            jobs.append(spawn(get,i,start))
            if i%50==49: sleep(.00001)
            if i%1000==999: jobs=[j for j in jobs if not j.successful()]
        joinall(jobs,raise_error=True)
        sleep(max(0,start+duration-monotonic()))
        elapsed=monotonic()-start
        assert len(rows)==rate*duration
    name='/out/'+str(n)+'-'+mode
    with open(name+'.csv','w',newline='') as f:
        w=csv.writer(f)
        w.writerow(['id','sent_s','done_s','status','cache','layer','match','latency_ms'])
        w.writerows(rows)
    lat=[r[-1] for r in rows if r[-2]]
    summary=dict(mode=mode,rate=rate,seconds=seconds,elapsed=elapsed,validated=len(lat),rps=len(lat)/elapsed,
        outcomes=Counter(r[4] for r in rows),layers=Counter(r[5] for r in rows),p50=pct(lat,.50),p95=pct(lat,.95),p99=pct(lat,.99),
        mean=sum(lat)/len(lat),maximum=max(lat),lag95=pct([1000*(r[1]-r[0]/rate) for r in rows],.95))
    print(json.dumps(summary),flush=True)
    with open(name+'.json','w') as f: json.dump(summary,f,indent=2)
    assert len(lat)==len(rows) and summary['outcomes'][mode]==len(rows)
runner.quit()
