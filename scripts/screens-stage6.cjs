const {chromium}=require('playwright')
const fs=require('node:fs'),path=require('node:path')
const [dir,number,mode,...files]=process.argv.slice(2)
const read=f=>fs.readFileSync(path.join(dir,f),'utf8')
;(async()=>{
 const b=await chromium.launch({channel:'chrome',headless:true,args:['--disable-gpu']})
 try{
 const page=await b.newPage({viewport:{width:1560,height:1060}})
 async function save(n,id){
 const file=n+'-'+id+'.png',dest=path.join('evidence/screenshots',file)
 if(fs.existsSync(dest))throw Error('Already exists '+file)
 await page.screenshot({path:path.join(dir,file),fullPage:mode!=='grafana'})
 fs.copyFileSync(path.join(dir,file),dest)
 console.log(new Date(),dest)
 }
 if(mode==='grafana'){
 const from=Date.parse(JSON.parse(read('before.json')).time)-50000
 const to=fs.existsSync(path.join(dir,'resolved.json'))?Date.parse(JSON.parse(read('resolved.json')).time):Date.now()
 for(const [i,name] of ['http','stream'].entries()){
 await page.goto('http://127.0.0.1:13000/d/go-'+name+'/view?from='+from+'&to='+to+'&theme=dark&kiosk',{waitUntil:'domcontentloaded',timeout:90000})
 await page.locator('canvas').first().waitFor({timeout:60000})
 await page.waitForTimeout(5000)
 await save(+number+i,name)
 }
 }else{
 await page.setContent('<style>body{background:#0d1929;color:#eff6ff;margin:42px;font:21px/1.36 Consolas,monospace}h3{color:#75e5c4;margin:0 0 15px}pre{white-space:pre-wrap;font:inherit}section{flex:1;min-width:0}main{display:flex;gap:32px}</style><main></main>')
 for(const file of files)await page.evaluate(([file,body])=>{
 const s=document.createElement('section')
 s.innerHTML='<h3></h3><pre></pre>'
 s.children[0].textContent=file;s.children[1].textContent=body
 document.querySelector('main').append(s)
 },[file,read(file)])
 await save(number,mode)
 }
 }finally{await b.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
