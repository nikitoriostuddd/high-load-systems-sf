$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$env:Path="$HOME\AppData\Local\HighloadTools;$env:Path"
$ns = kubectl --context=minikube get namespace highload --ignore-not-found -o name
if($LASTEXITCODE){throw 'Cluster unavailable'}
if(!$ns){kubectl --context=minikube create namespace highload}
$existing=kubectl --context=minikube -n highload get secret stream-redis-auth --ignore-not-found -o name
if($LASTEXITCODE){throw 'Cannot check Redis secret'}
if(!$existing){
    $password=[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
    @{apiVersion='v1';kind='Secret';metadata=@{name='stream-redis-auth'};stringData=@{'redis-password'=$password}} | ConvertTo-Json | kubectl --context=minikube -n highload create -f -
    $password=$null
    if($LASTEXITCODE){throw 'Cannot create Redis secret'}
}
helm upgrade --install redis bitnami/redis --version 28.3.20 --kube-context minikube -n highload -f k8s/redis-values.yaml --wait --timeout 8m
if($LASTEXITCODE){throw 'Redis install failed'}
kubectl --context=minikube -n highload get deployment,svc,pvc
