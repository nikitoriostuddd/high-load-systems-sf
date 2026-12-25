"""Independent check of raw server and generator results, Python 3."""
import csv
import json
from math import ceil, isclose
from statistics import mean, pstdev
from pathlib import Path
from collections import defaultdict

root=Path(__file__).resolve().parents[1]/"evidence"/"stage3"
def rows(name):
    with (root/name).open(encoding="utf-8-sig",newline="") as f:
        yield from csv.DictReader(f)

history=defaultdict(list)
tp=fp=tn=fn=0
error=total=0
for row in rows("synthetic.csv"):
    h=history[row["series"]]
    y=float(row["rps"])
    assert int(row["index"])==len(h)
    if len(h)<50:
        assert not row["forecast"] and not row["detected"]
    else:
        avg=mean(h[-50:])
        sd=pstdev(h[-50:])
        assert isclose(avg,float(row["forecast"]),abs_tol=1e-8)
        assert isclose(sd,float(row["sigma"]),abs_tol=1e-8)
        detected=abs(y-avg)>2*sd
        assert detected==(row["detected"]=="true")
        label=row["label"]=="true"
        tp+=label and detected
        tn+=not label and not detected
        fp+=not label and detected
        fn+=label and not detected
        error+=abs(y-avg)
        total+=y
    h.append(y)
assert len(history)==3 and all(len(h)==5050 for h in history.values())
print("Independent check: 15000 predictions, 0 mismatches")
print(f"1-WAPE {100*(1-error/total):.4f}%   FPR {100*fp/(fp+tn):.4f}%   TP {tp}   FP {fp}   TN {tn}   FN {fn}")
info=json.loads((root/"summary.json").read_text())
n=info["seconds"]
rate=info["rate"]
seen=set()
minutes=defaultdict(list)
seconds=defaultdict(int)
ok=[]
for row in rows("requests.csv"):
    i=int(row["id"])
    assert i not in seen
    seen.add(i)
    sent=float(row["sent_s"])
    dt=float(row["latency_ms"])
    seconds[int(sent)]+=1
    if row["status"]=="200":
        assert isclose((float(row["done_s"])-sent)*1000,dt,abs_tol=1e-6)
        minutes[int(sent//60)].append(dt)
        ok.append(dt)
assert seen==set(range(n*rate))
assert len(ok)==info["success"] and info["locust_posts"]==len(seen)
assert info["errors"]==len(seen)-len(ok)
def pct(vals,p):
    return sorted(vals)[ceil(len(vals)*p)-1]
for p in (50,95,99):
    assert pct(ok,p/100)==info[f"p{p}_ms"]
probes=list(rows("readiness.csv"))
assert [int(r["second"]) for r in probes]==list(range(n))
healthy=sum(r["status"]=="200" for r in probes)
assert 100*healthy/n==info["availability_pct"]
print(f"Locust: {len(seen)} POST, {len(ok)} OK, {healthy}/{n} readiness probes OK")
print("Minute    HTTP 200    Mean ms    p95 ms    p99 ms    Max ms")
for i,vals in sorted(minutes.items()):
    print(f"{i+1:>6} {len(vals):>11} {mean(vals):>10.3f} {pct(vals,.95):>9.3f} {pct(vals,.99):>9.3f} {max(vals):>9.3f}")
print(f"Sent per second (min..max): {min(seconds[i] for i in range(n))}..{max(seconds.values())}")
print(f"Responses >=50 ms: {sum(v>=50 for v in ok)} / {len(ok)}")
