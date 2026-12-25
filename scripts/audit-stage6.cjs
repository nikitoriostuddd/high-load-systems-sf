// Recompute nearest ranks from raw Locust records, independent of Python.
const fs=require('node:fs'),assert=require('node:assert')
process.chdir('evidence/stage6')
const read=f=>fs.readFileSync(f,'utf8').trim()
const json=f=>JSON.parse(read(f))
const rows=f=>read(f).split(/\r?\n/).slice(1).map(l=>l.split(','))
const pct=(v,p)=>v[Math.ceil(v.length*p)-1]
const fmt=x=>x.toFixed(5)
const sort=v=>v.sort((a,b)=>a-b)
const post=['run,seconds,elapsed,success,errors,rps,mean,p50,p95,p99,max,lag95,ready_ok,ready_total,rps60,min_10s_rps,max_10s_rps']
const cache=['run,mode,total,local,mean_ms,p50_ms,p95_ms,p99_ms,gain_pct']
for(const name of fs.readdirSync('.').sort()){
 const d=name+'/'
 if(fs.existsSync(d+'summary.json')){
  const s=json(d+'summary.json'),a=rows(d+'requests.csv'),h=rows(d+'readiness.csv')
  const ok=a.filter(r=>r[3]==='200'),l=sort(ok.map(r=>+r[4]))
  const lag=sort(a.map(r=>1000*(r[1]-r[0]/s.rate)))
  assert.equal(a.length,s.rate*s.seconds)
  assert.equal(new Set(a.map(r=>r[0])).size,a.length)
  assert.equal(s.success,ok.length)
  assert.equal(s.p95_ms,pct(l,.95))
  assert.equal(s.locust_posts,a.length)
  assert.equal(s.locust_failures,a.length-ok.length)
  assert.equal(h.length,s.seconds)
  const ready=h.filter(r=>r[2]==='200').length
  const counts=Array(Math.ceil(s.elapsed)).fill(0)
  for(const r of ok)counts[Math.floor(r[2])]++
  const sum=v=>v.reduce((a,b)=>a+b,0)
  const bins=[]
  for(let i=0;i+10<=s.seconds;i+=10)bins.push(sum(counts.slice(i,i+10))/10)
  const r60=sum(counts.slice(0,60))/60
  assert.equal(s.first60_rps,r60)
  const codes={}
  for(const r of a)codes[r[3]]=(codes[r[3]]||0)+1
  console.log(name,codes,'RPS per 10 s',bins)
  post.push([name,s.seconds,fmt(s.elapsed),ok.length,a.length-ok.length,fmt(ok.length/s.elapsed),fmt(sum(l)/l.length),
    ...[.5,.95,.99,1].map(p=>fmt(pct(l,p))),fmt(pct(lag,.95)),ready,h.length,fmt(r60),Math.min(...bins),Math.max(...bins)].join(','))
 }
 if(name.startsWith('cache-') && fs.existsSync(d+'event.json')){
  let base
  for(const mode of ['BYPASS','HIT']){
   const files=fs.readdirSync(d).filter(f=>f.endsWith(mode+'.csv'))
   if(!files.length) continue
   const a=files.flatMap(f=>rows(d+f)),l=sort(a.map(r=>+r.at(-1)))
   assert(a.every(r=>r[3]==='200'&&r[4]===mode&&r.at(-2)==='1'))
   if(mode==='BYPASS')base=pct(l,.95)
   cache.push([name,mode,l.length,a.filter(r=>r[5]==='local').length,fmt(l.reduce((x,y)=>x+y)/l.length),
    ...[.5,.95,.99].map(p=>fmt(pct(l,p))),fmt(100*(1-pct(l,.95)/base))].join(','))
  }
 }
}
for(const [file,data] of [['post',post],['cache',cache]]){
 console.log(data.join('\n'))
 fs.writeFileSync(file+'.csv',data.join('\n')+'\n')
}
