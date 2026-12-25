param([string]$Log='evidence/stage6/final.txt')
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location "$PSScriptRoot/.."
if(Test-Path $Log){throw 'Use a new log path'}
if((kubectl config current-context) -ne 'minikube'){throw 'context'}
& {
 [datetime]::UtcNow.ToString('o')
 kubectl -n highload get hpa,deploy,pod,pvc
 kubectl -n highload get deploy go-service -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
 (kubectl -n highload get deploy go-service -o json | ConvertFrom-Json).spec.template.spec.containers[0].env | Where-Object name -in 'PPROF','TRIM_RESULTS_AT' | Select-Object name,value | Format-Table
 kubectl -n highload get cm go-service -o jsonpath='{.data.CACHE_TTL}{"\n"}'
 kubectl -n highload exec deploy/redis-master -- sh -ec 'export REDISCLI_AUTH="$(cat "$REDIS_PASSWORD_FILE")"; redis-cli ping; redis-cli info' | Select-String '^(PONG|used_memory:|used_memory_peak:|maxmemory|evicted_keys|rejected_connections|db0:|aof_enabled:|aof_last_write_status)' | ForEach-Object Line
 kubectl -n monitoring get pods
 foreach($route in '18080/readyz','18080/metrics','18080/debug/pprof/','13000/api/health','19090/-/ready','19093/-/ready'){
  $status=(Invoke-WebRequest "http://127.0.0.1:$route" -TimeoutSec 10 -SkipHttpErrorCheck).StatusCode
  "$route HTTP $status"
  if($route -like '*pprof*'){if($status -ne 404){throw 'Unexpected diagnostic route'}}elseif($status -ne 200){throw $route}
 }
 $url='http://127.0.0.1:18080/analyze'
 $id='final_'+[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
 $event=@{device_id=$id;timestamp=[datetime]::UtcNow.ToString('o');cpu=20;rps=500} | ConvertTo-Json
 $post=Invoke-WebRequest $url -Method Post -ContentType application/json -Body $event
 $get=Invoke-WebRequest "$($url)?device_id=$id"
 "POST $($post.StatusCode), GET $($get.StatusCode), X-Cache $($get.Headers['X-Cache']), same body $($get.Content -eq $post.Content)"
 if($get.Headers['X-Cache'] -notcontains 'HIT' -or $get.Content -ne $post.Content){throw 'invalid cache'}
 (Invoke-RestMethod 'http://127.0.0.1:19090/api/v1/targets').data.activeTargets | Where-Object {$_.labels.job -eq 'go-service'} | Select-Object scrapeUrl,health,lastError | Format-Table
} | Out-String -Width 180 | Tee-Object $Log
