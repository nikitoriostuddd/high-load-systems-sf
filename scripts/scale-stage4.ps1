# Run after verify-stage4.ps1 with the NGINX port-forward active.
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location (Join-Path $PSScriptRoot '..')
$dir=Join-Path $PWD ("evidence/stage4/repeat-"+(Get-Date -Format yyyyMMdd-HHmmss))
New-Item -ItemType Directory -Path $dir | Out-Null
$initial=kubectl --context=minikube -n highload get hpa go-service -o json | ConvertFrom-Json
if($initial.status.currentReplicas -ne 2 -or $initial.status.desiredReplicas -ne 2){
    throw 'Wait for two baseline replicas before repeating.'
}
Invoke-WebRequest http://127.0.0.1:18080/readyz -TimeoutSec 5 | Out-Null
$watch=Start-Job -ArgumentList "$dir" -ScriptBlock {
    param($dest)
    & {
        'Time      CPU%   Target%   Current   Desired   Ready'
        for($i=0;$i -lt 17;$i++){
            $h=kubectl --context=minikube -n highload get hpa go-service -o json | ConvertFrom-Json
            $n=kubectl --context=minikube -n highload get deploy go-service -o jsonpath='{.status.readyReplicas}'
            "{0:HH:mm:ss} {1,5} {2,9} {3,9} {4,9} {5,7}" -f (Get-Date),$h.status.currentMetrics[0].resource.current.averageUtilization,$h.spec.metrics[0].resource.target.averageUtilization,$h.status.currentReplicas,$h.status.desiredReplicas,$n
            Start-Sleep 9
        }
        kubectl --context=minikube -n highload get events --field-selector reason=SuccessfulRescale --sort-by=.lastTimestamp
    } | Tee-Object "$dest\timeline.txt"
}
try {
    docker run --rm --name highload-hpa-check --mount "type=bind,source=$PWD\bench,target=/bench,readonly" --mount "type=bind,source=$dir,target=/out" -e TARGET=http://host.docker.internal:18080 --entrypoint python locustio/locust:2.37.14 /bench/load.py 500 90 2>&1 | Tee-Object "$dir\locust.log"
    Receive-Job $watch -Wait
} finally {
    Remove-Job $watch -Force
}
"Results: $dir"
