$ErrorActionPreference = 'Stop'
$tools = Join-Path $env:LOCALAPPDATA 'HighloadTools'
if (Test-Path $tools) {
    $env:Path = "$tools;$tools\go\bin;$env:Path"
}
$folder = Join-Path $PSScriptRoot '..\evidence\stage1'
New-Item -ItemType Directory -Force -Path $folder | Out-Null
$log = Join-Path $folder 'checks.txt'
Get-Date -Format o | Set-Content -Encoding utf8 $log
function Invoke-StageCheck([string]$program, [string[]]$arguments) {
    "> $program $arguments" | Tee-Object -FilePath $log -Append
    & $program @arguments | Tee-Object -FilePath $log -Append
    if ($LASTEXITCODE -ne 0) { throw "$program $arguments failed ($LASTEXITCODE)" }
}
Invoke-StageCheck git @('--version')
Invoke-StageCheck go @('version')
Invoke-StageCheck go @('test','hash/crc32')
Invoke-StageCheck docker @('version','--format','Client {{.Client.Version}} / Server {{.Server.Version}} {{.Server.Os}}')
Invoke-StageCheck docker @('run','--rm','locustio/locust:2.37.14','--version')
Invoke-StageCheck helm @('version','--short')
Invoke-StageCheck helm @('repo','list')
Invoke-StageCheck minikube @('version')
Invoke-StageCheck minikube @('status','-p','minikube')
Invoke-StageCheck kubectl @('config','current-context')
foreach ($command in @('version','get nodes -o wide','get pods -A','get --raw=/readyz','top nodes','top pods -n kube-system')) {
    Invoke-StageCheck kubectl (@('--context=minikube','--request-timeout=30s') + $command.Split(' '))
}
Invoke-StageCheck helm @('list','--kube-context','minikube','-A')
