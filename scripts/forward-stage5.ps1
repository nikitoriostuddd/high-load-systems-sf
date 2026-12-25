$ErrorActionPreference='Stop'
$env:Path="$env:LOCALAPPDATA\HighloadTools;$env:Path"
foreach ($spec in @(
    'ingress-nginx ingress-nginx-controller 18080 80 /readyz',
    'monitoring prometheus-server 19090 80 /-/ready',
    'monitoring prometheus-alertmanager 19093 9093 /-/ready',
    'monitoring grafana 13000 80 /api/health'
)){
    $ns,$svc,$port,$remote,$path=$spec.Split(' ')
    $url="http://127.0.0.1:$port"
    if([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port -notcontains [int]$port){
        $proc=Start-Process kubectl -WindowStyle Hidden -PassThru -ArgumentList "--context=minikube -n $ns port-forward --address=127.0.0.1 svc/$svc ${port}:$remote"
        "$svc PID $($proc.Id)"
        Start-Sleep 2
    }
    try { "$url $svc $((Invoke-WebRequest "$url$path" -TimeoutSec 6).StatusCode)" }
    catch { Write-Warning "$svc unavailable at $url. Check pods and repeat." }
}
