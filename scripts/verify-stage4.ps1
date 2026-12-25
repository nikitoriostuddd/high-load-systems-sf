param([int]$Port=18080)
$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$env:Path="$HOME\AppData\Local\HighloadTools;$env:Path"
$PSNativeCommandUseErrorActionPreference=$true
$out="$PWD\evidence\stage4"
New-Item -ItemType Directory -Force $out | Out-Null
& {
    'helm list -n highload'
    helm --kube-context minikube -n highload list
    'kubectl get pvc -n highload'
    kubectl --context=minikube -n highload get pvc -o 'custom-columns=NAME:.metadata.name,STATUS:.status.phase,CAPACITY:.status.capacity.storage,CLASS:.spec.storageClassName'
    'redis-cli PING / CONFIG GET maxmemory maxmemory-policy appendonly'
    kubectl --context=minikube -n highload exec deployment/redis-master -- sh -ec 'export REDISCLI_AUTH="$(cat "$REDIS_PASSWORD_FILE")"; redis-cli ping; redis-cli config get maxmemory maxmemory-policy appendonly'
} | Tee-Object "$out\redis.txt"
& {
    'kubectl get deployments,pods,svc -n highload'
    kubectl --context=minikube -n highload get deployment,pods,svc
    'kubectl get endpointslices -n highload'
    kubectl --context=minikube -n highload get endpointslices
} | Tee-Object "$out\workloads.txt"
& {
    'kubectl get ingressclass'
    kubectl --context=minikube get ingressclass
    'kubectl get deployment -n ingress-nginx'
    kubectl --context=minikube -n ingress-nginx get deployment
    'kubectl describe ingress go-service -n highload'
    kubectl --context=minikube -n highload describe ingress go-service
} | Tee-Object "$out\routing.txt"
$base="http://127.0.0.1:$Port"
& {
    $id="k8s_$(Get-Date -Format yyyyMMddHHmmssfff)"
    "NGINX via $base"
    $r=Invoke-WebRequest "$base/readyz" -TimeoutSec 10
    "GET /readyz  $($r.StatusCode)"
    for($i=1;$i -le 51;$i++){
        $body=@{device_id=$id;timestamp=[datetime]::UtcNow.ToString('o');cpu=30;rps=if($i -eq 51){850}else{500}}|ConvertTo-Json -Compress
        $r=Invoke-WebRequest "$base/analyze" -Method Post -ContentType application/json -Body $body -TimeoutSec 10
        $data=$r.Content|ConvertFrom-Json
        if($data.baseline_samples -ne ($i-1)){throw "Lost event $i"}
        if($i -in 1,50,51){"POST /analyze #$i  $($r.StatusCode)";$r.Content.Trim()}
    }
    if($data.anomaly -ne $true -or $data.forecast_rps -ne 500){throw 'Wrong prediction'}
    $read=Invoke-WebRequest "$base/analyze?device_id=$id" -TimeoutSec 10
    "GET /analyze?device_id=$id  $($read.StatusCode) X-Cache=$($read.Headers['X-Cache'])"
    if($read.Headers['X-Cache'][0] -ne 'HIT' -or $read.Content.Trim() -ne $r.Content.Trim()){throw 'Cache mismatch'}
    $metrics=Invoke-WebRequest "$base/metrics" -TimeoutSec 10
    "GET /metrics  $($metrics.StatusCode) (one replica)"
    if($metrics.Content -notmatch 'stream_events_total'){throw 'Missing metrics'}
    $metrics.Content -split "`n" | Where-Object {$_ -match '^stream_(events_total|anomalies_total|requests_total)'}
} | Tee-Object "$out\http.txt"
kubectl --context=minikube -n highload wait --for=condition=ScalingActive hpa/go-service --timeout=4m
& {
    'kubectl top pods -n highload'
    kubectl --context=minikube -n highload top pods
    'kubectl get hpa -n highload'
    kubectl --context=minikube -n highload get hpa
    'kubectl describe hpa go-service -n highload'
    kubectl --context=minikube -n highload describe hpa go-service | Select-String '^  resource cpu|^Min replicas|^Max replicas|^Deployment pods|^  ScalingActive|^  AbleToScale|^  ScalingLimited|^Conditions:' | ForEach-Object {$_.Line}
} | Tee-Object "$out\hpa.txt"
