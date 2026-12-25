// Run from the repository root with Playwright and local Chrome.
const {chromium}=require('playwright')
const {spawn}=require('node:child_process')
const fs=require('node:fs')
const path=require('node:path')
const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms))
async function check(browser) {
  const page=async (route,match)=>{
    const tab=await browser.newPage({viewport:{width:1560,height:1060}})
    await tab.goto('http://127.0.0.1:'+route,{waitUntil:'domcontentloaded',timeout:90000})
    await tab.getByText(match).first().waitFor({timeout:60000})
    return tab
  }
  let dir=process.argv[2]
  async function shot(tab,file){
    await tab.screenshot({path:path.join(dir,file+'.png')})
    console.log(new Date(),file)
  }
  if(!dir){
    const alerts=await page('19090/alerts',/StreamAnomaliesHigh/)
    const manager=await page('19093/#/alerts',/Silences/i)
    const targets=await page('19090/targets',/go-service/)
    console.log('Ready for traffic')
    const child=spawn('pwsh',['-NoProfile','-File','scripts/verify-stage5.ps1'],{windowsHide:true})
    child.stdout.on('data',data=>{
      const line=data.toString()
      const name=line.match(/run-\d{8}-\d{6}/)
      if(name)dir=path.join('evidence','stage5',name[0])
      console.log(line.trim())
    })
    child.stderr.pipe(process.stderr)
    let ended=false
    const done=new Promise(resolve=>child.on('close',code=>{ended=true;resolve(code)}))
    while(!ended && !(dir && fs.existsSync(path.join(dir,'firing.json')) && JSON.parse(fs.readFileSync(path.join(dir,'firing.json'),'utf8')).alertmanager.length))await wait(400)
    if(ended)throw Error('Traffic failed')
    await Promise.all([alerts,manager,targets].map(tab=>tab.reload({waitUntil:'domcontentloaded'})))
    await manager.getByText(/StreamAnomaliesHigh/).first().waitFor()
    await alerts.getByText(/StreamAnomaliesHigh/).first().waitFor()
    await targets.getByText(/go-service/).first().waitFor()
    await wait(1200)
    await shot(manager,'24-manager')
    await shot(alerts,'23-alerts')
    await shot(targets,'22-targets')
    if(await done)throw Error('Check resolution')
    await manager.reload()
    await wait(2200)
    await shot(manager,'27-clear')
    for(const tab of [alerts,manager,targets])await tab.close()
  }
  const time=file=>Date.parse(JSON.parse(fs.readFileSync(path.join(dir,file+'.json'),'utf8')).time)
  const range='from='+(time('before')-60000)+'&to='+(time('resolved')+10000)
  for(const [name,match,file] of [['http',/Запросы к/,'25-http'],['stream',/Аномалии за минуту/,'26-stream']]){
    const tab=await page('13000/d/go-'+name+'/view?'+range+'&theme=dark&kiosk',match)
    await tab.locator('canvas').first().waitFor({timeout:60000})
    await wait(4500)
    await shot(tab,file)
    await tab.close()
  }
}
;(async()=>{
 const browser=await chromium.launch({channel:'chrome',headless:true,args:['--disable-gpu']})
 try{await check(browser)}finally{await browser.close()}
})().catch(err=>{console.error(err);process.exitCode=1})
