param([switch]$SkipBuild)
$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$env:Path="$HOME\AppData\Local\HighloadTools;$env:Path"
$PSNativeCommandUseErrorActionPreference=$true
if(!$SkipBuild){
    docker build -t go-service:stage4 .
    $bytes=[long](docker image inspect go-service:stage4 --format '{{.Size}}')
    if($bytes -ge 300000000){throw "Image too large: $bytes"}
    minikube -p minikube image load go-service:stage4 --overwrite=true
    minikube -p minikube addons enable metrics-server
    minikube -p minikube addons enable ingress
    pwsh -NoProfile -File scripts/redis-stage4.ps1
}
kubectl --context=minikube -n highload rollout status deployment/redis-master --timeout=6m
kubectl --context=minikube apply -f k8s/service.yaml
if(!$SkipBuild){kubectl --context=minikube -n highload rollout restart deployment/go-service}
kubectl --context=minikube -n highload rollout status deployment/go-service --timeout=6m
kubectl --context=minikube apply -f k8s/hpa.yaml
kubectl --context=minikube -n ingress-nginx rollout status deployment/ingress-nginx-controller --timeout=6m
kubectl --context=minikube apply -f k8s/ingress.yaml
kubectl --context=minikube -n highload get deploy,pods,svc,ingress,hpa
