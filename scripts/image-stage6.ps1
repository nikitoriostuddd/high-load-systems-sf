param([string]$Tag='stage6',[string]$Source='.',[switch]$BuildOnly,[switch]$DeployOnly,[switch]$Profile)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
$env:PATH="$env:LOCALAPPDATA\HighloadTools;$env:LOCALAPPDATA\HighloadTools\go\bin;$env:PATH"
Set-Location "$PSScriptRoot/.."
if(!$DeployOnly){
 docker build -t "go-service:$Tag" $Source
 docker image inspect "go-service:$Tag" --format '{{.Size}} {{.Id}}'
 minikube -p minikube image load "go-service:$Tag" --overwrite=true
}
if(!$BuildOnly){
 $flag=if($Profile){'1'}else{'0'}
 $trim=if($Tag -eq "stage6base"){''}else{'100663296'}
 $container=@{
  name='service'
  image="go-service:$Tag"
  env=@(@{name='PPROF';value=$flag},@{name='TRIM_RESULTS_AT';value=$trim})
 }
 $patch=@{spec=@{template=@{spec=@{containers=@($container)}}}} | ConvertTo-Json -Depth 10 -Compress
 kubectl --context=minikube -n highload patch deploy go-service --type=strategic -p $patch
 kubectl --context=minikube -n highload rollout status deploy/go-service --timeout=4m
}

