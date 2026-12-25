param([string]$Directory)
$ErrorActionPreference='Stop'
$start=[DateTimeOffset](Get-Content "$Directory/before.json" -Raw | ConvertFrom-Json).time
$end=if(Test-Path "$Directory/resolved.json"){[DateTimeOffset](Get-Content "$Directory/resolved.json" -Raw | ConvertFrom-Json).time}else{[DateTimeOffset]::UtcNow}
$from=$start.ToUnixTimeSeconds()-20
$to=$end.ToUnixTimeSeconds()
$rows=foreach($expr in 'stream_events_total{job="go-service"}','up{job="go-service"}','stream_requests_total{job="go-service",method="POST"}','sum by(pod)(rate(container_cpu_usage_seconds_total{namespace="highload",container="service"}[1m])) * 1000','kube_deployment_status_replicas_ready{deployment="go-service"}'){
 $url="http://127.0.0.1:19090/api/v1/query_range?start=$from&end=$to&step=5&query="+[uri]::EscapeDataString($expr)
 foreach($s in (Invoke-RestMethod $url).data.result){
 foreach($p in $s.values){
 [pscustomobject]@{unix=$p[0];query=$expr;pod=$s.metric.pod;code=$s.metric.code;value=$p[1]}
 }
 }
}
$rows | Export-Csv "$Directory/series.csv" -NoTypeInformation
$rows | Where-Object query -like 'stream_events*' | Group-Object pod | ForEach-Object {
 $first=if([long]$_.Group[0].unix -le $from+20){[long]$_.Group[0].value}else{0}
 [pscustomobject]@{pod=$_.Name;events_including_warmup=[long]$_.Group[-1].value-$first}
} | Export-Csv "$Directory/pods.csv" -NoTypeInformation
