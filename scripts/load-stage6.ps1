param([string]$Name,[int]$Rate,[int]$Seconds,[switch]$Profile,[switch]$Internal)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location "$PSScriptRoot/.."
if((kubectl config current-context) -ne 'minikube'){throw 'context'}
$d=(New-Item -ItemType Directory "evidence/stage6/$Name").FullName
$net=@()
$target='http://host.docker.internal:18080'
if($Internal){
 $net=@('--network','container:minikube')
 $target='http://'+(kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='{.spec.clusterIP}')
}
"pwsh -File scripts/load-stage6.ps1 $Name $Rate $Seconds $(if($Profile){'-Profile'}) $(if($Internal){'-Internal'})" > "$d/command.txt"
kubectl -n highload get deploy/go-service svc/go-service ingress/go-service hpa/go-service cm/go-service -o yaml > "$d/state.yaml"
kubectl get pod -A -o wide > "$d/pods.txt"
kubectl top nodes > "$d/node.txt"
foreach($u in '18080/readyz','13000/api/health','19090/-/ready','19093/-/ready'){
 "$u $((Invoke-WebRequest "http://127.0.0.1:$u").StatusCode)" | Tee-Object "$d/checks.txt" -Append
}
Invoke-WebRequest http://127.0.0.1:18080/metrics -OutFile "$d/before.prom"
@{time=[DateTimeOffset]::UtcNow} | ConvertTo-Json > "$d/before.json"
$j=Start-Job -ArgumentList $d -ScriptBlock {
 param($d)
 'utc,cpu_pct,current,desired,ready' > "$d/hpa.csv"
 $i=0
 while($true){
 $h=(kubectl --context=minikube -n highload get hpa go-service -o json | ConvertFrom-Json).status
 $n=kubectl --context=minikube -n highload get deploy go-service -o jsonpath='{.status.readyReplicas}'
 "$([DateTime]::UtcNow.ToString('o')),$($h.currentMetrics[0].resource.current.averageUtilization),$($h.currentReplicas),$($h.desiredReplicas),$n" >> "$d/hpa.csv"
 if($i++%3 -eq 0){
 [datetime]::UtcNow.ToString('o') >> "$d/redis.txt"
 kubectl --context=minikube -n highload exec deploy/redis-master -- sh -ec 'export REDISCLI_AUTH="$(cat "$REDIS_PASSWORD_FILE")"; redis-cli info' | Select-String '^(used_memory:|used_memory_peak:|used_memory_rss:|maxmemory|evicted_keys|rejected_connections|instantaneous_ops|db0:|total_error_replies|aof_last_write_status)' | ForEach-Object Line >> "$d/redis.txt"
 [datetime]::UtcNow.ToString('o') >> "$d/top.txt"
 kubectl --context=minikube -n highload top pod >> "$d/top.txt"
 }
 Start-Sleep 4
 }
}
if($Profile){
 $prof=Start-Job -ArgumentList $d -ScriptBlock {
  param($d)
  $ErrorActionPreference='Stop'
  $PSNativeCommandUseErrorActionPreference=$true
  $pod=kubectl --context=minikube -n highload get pods -l app=go-service -o jsonpath='{.items[0].metadata.name}'
  $pod > "$d/profile-pod.txt"
  $proc=Start-Process kubectl -WindowStyle Hidden -PassThru -ArgumentList "--context=minikube -n highload port-forward --address=127.0.0.1 pod/$pod 16060:6060"
  try {
   for($i=0;$i -lt 100;$i++){
    if((Test-Path "$d/locust.log") -and (Select-String '^Start ' "$d/locust.log")){break}
    Start-Sleep 1
   }
   $url='http://127.0.0.1:16060/debug/pprof'
   [datetime]::UtcNow.ToString('o')
   Invoke-WebRequest "$url/profile?seconds=55" -OutFile "$d/cpu.pprof" -TimeoutSec 90
   Invoke-WebRequest "$url/heap?gc=1" -OutFile "$d/heap.pprof"
   [datetime]::UtcNow.ToString('o')
  } finally {if(!$proc.HasExited){$proc.Kill()}}
 }
}
try {
 docker run --rm @net --mount "type=bind,source=$PWD\bench,target=/bench,readonly" --mount "type=bind,source=$d,target=/out" -e TARGET=$target --entrypoint python locustio/locust:2.37.14 /bench/load.py $Rate $Seconds 2>&1 | Tee-Object "$d/locust.log"
} finally {
 Remove-Job $j -Force
 if($Profile){
  Receive-Job $prof -Wait -AutoRemoveJob > "$d/profile.log"
  go tool pprof -top "$d/cpu.pprof" > "$d/cpu.txt"
  go tool pprof -top -alloc_space "$d/heap.pprof" > "$d/alloc.txt"
  go tool pprof -top -inuse_space "$d/heap.pprof" > "$d/heap.txt"
 }
 kubectl -n highload get events --field-selector reason=SuccessfulRescale --sort-by=.lastTimestamp -o json > "$d/events.json"
 kubectl -n highload get pod -o wide > "$d/after.txt"
 @{time=[DateTimeOffset]::UtcNow} | ConvertTo-Json > "$d/resolved.json"
 pwsh -File scripts/query-stage5.ps1 $d
 pwsh -File scripts/series-stage6.ps1 $d
}

