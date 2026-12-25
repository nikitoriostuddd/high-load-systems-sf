param([switch]$SkipBuild)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location (Join-Path $PSScriptRoot '..')
$env:Path="$env:LOCALAPPDATA\HighloadTools;$env:LOCALAPPDATA\HighloadTools\go\bin;$env:Path"
if(!$SkipBuild){
    pwsh -File scripts/run-local.ps1 -Test
    docker build -t go-service:stage5 .
    docker image inspect go-service:stage5 --format '{{.Size}}'
    minikube -p minikube image load go-service:stage5 --overwrite=true
    $old=kubectl --context=minikube -n highload get deploy go-service -o jsonpath='{.spec.template.spec.containers[0].image}'
    if($old -eq 'go-service:stage5'){
        kubectl --context=minikube -n highload rollout restart deploy/go-service
    } else {
        kubectl --context=minikube -n highload set image deploy/go-service service=go-service:stage5
    }
    kubectl --context=minikube -n highload rollout status deploy/go-service --timeout=6m
}
helm upgrade --install prometheus prometheus-community/prometheus --version 31.3.1 --kube-context minikube -n monitoring --create-namespace -f k8s/monitoring/prometheus.yaml --hide-notes --wait --timeout 12m
kubectl --context=minikube -n monitoring create configmap stream-dashboards --from-file=k8s/monitoring/dashboards --dry-run=client -o yaml | kubectl --context=minikube apply -f -
helm upgrade --install grafana grafana/grafana --version 10.5.15 --kube-context minikube -n monitoring -f k8s/monitoring/grafana.yaml --hide-notes --wait --timeout 12m
pwsh -File scripts/forward-stage5.ps1
